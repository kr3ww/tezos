//
// SPDX-License-Identifier: MIT
// SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>
//

use std::convert::Infallible;
use std::{env, error::Error, fs, path::PathBuf};

use wasm_encoder::reencode::{utils, Reencode};
use wasm_encoder::{
    BlockType, CodeSection, ConstExpr, Function, GlobalSection, GlobalType, Instruction,
    Module, ValType,
};
use wasmparser::{
    CompositeInnerType, FunctionBody, GlobalSectionReader, Operator, Parser, Payload,
    TypeRef,
};

#[derive(Clone)]
enum RetType {
    Void,
    Ret(wasmparser::ValType),
    NotAFunction,
}

struct CallDepthGuard {
    /// Index of the injected `call_depth` global in the module's global index space.
    depth: u32,
    /// Number of functions instrumented (for reporting / self-check).
    instrumented: u32,
    max_call_depth: u32,
    /// Result types of every defined function, in code-section order. Used to
    /// give the per-function wrapper block the right result type.
    func_results: Vec<RetType>,
    /// Index (code-section order) of the function currently being rebuilt.
    current_func: usize,
}

impl CallDepthGuard {
    fn inject_prologue(&self, f: &mut Function) {
        f.instruction(&Instruction::GlobalGet(self.depth));
        f.instruction(&Instruction::I32Const(1));
        f.instruction(&Instruction::I32Add);
        f.instruction(&Instruction::GlobalSet(self.depth));
        f.instruction(&Instruction::GlobalGet(self.depth));
        f.instruction(&Instruction::I32Const(self.max_call_depth as i32));
        f.instruction(&Instruction::I32GeU);
        f.instruction(&Instruction::If(BlockType::Empty));
        f.instruction(&Instruction::Unreachable);
        f.instruction(&Instruction::End);
    }

    /// Increment the stack depth global counter, and check it remains within the targeted limit
    fn instrument_body(
        &mut self,
        wrapper_bt: BlockType,
        f: &mut Function,
        func: FunctionBody<'_>,
    ) -> Result<(), wasm_encoder::reencode::Error<Infallible>> {
        // Open the wrapper block that every exit funnels through.
        f.instruction(&Instruction::Block(wrapper_bt));

        let mut ctrl_depth: u32 = 0;
        let mut reader = func.get_operators_reader()?;
        while !reader.eof() {
            let op = reader.read()?;
            match op {
                Operator::Return => {
                    f.instruction(&Instruction::Br(ctrl_depth));
                }
                Operator::Block { .. } | Operator::Loop { .. } | Operator::If { .. } => {
                    let instr = self.instruction(op)?;
                    f.instruction(&instr);
                    ctrl_depth += 1;
                }
                Operator::End => {
                    f.instruction(&Instruction::End);
                    ctrl_depth = ctrl_depth.saturating_sub(1);
                }
                Operator::Throw { .. }
                | Operator::ThrowRef
                | Operator::Rethrow { .. }
                | Operator::Try { .. }
                | Operator::TryTable { .. }
                | Operator::Catch { .. }
                | Operator::CatchAll
                | Operator::Delegate { .. }
                | Operator::ReturnCall { .. }
                | Operator::ReturnCallIndirect { .. }
                | Operator::ReturnCallRef { .. } => {
                    panic!(
                        "unsupported opcode: exception-handling / tail-call \
                         operators cannot be depth-instrumented"
                    )
                }
                other => {
                    let instr = self.instruction(other)?;
                    f.instruction(&instr);
                }
            }
        }

        Ok(())
    }

    /// Decrement the stack depth global counter
    fn inject_epilogue(&self, f: &mut Function) {
        f.instruction(&Instruction::GlobalGet(self.depth));
        f.instruction(&Instruction::I32Const(1));
        f.instruction(&Instruction::I32Sub);
        f.instruction(&Instruction::GlobalSet(self.depth));
        f.instruction(&Instruction::End);
    }
}

impl Reencode for CallDepthGuard {
    type Error = Infallible;

    /// Copy the existing globals, then append our mutable `call_depth = 0`.
    fn parse_global_section(
        &mut self,
        globals: &mut GlobalSection,
        reader: GlobalSectionReader<'_>,
    ) -> Result<(), wasm_encoder::reencode::Error<Self::Error>> {
        utils::parse_global_section(self, globals, reader)?;
        globals.global(
            GlobalType {
                val_type: ValType::I32,
                mutable: true,
                shared: false,
            },
            &ConstExpr::i32_const(0),
        );
        Ok(())
    }

    fn parse_function_body(
        &mut self,
        code: &mut CodeSection,
        func: FunctionBody<'_>,
    ) -> Result<(), wasm_encoder::reencode::Error<Self::Error>> {
        let mut f = self.new_function_with_parsed_locals(&func)?;

        // Derive the wrapper block type from the result type of the function
        let wrapper_bt = match &self.func_results[self.current_func] {
            RetType::Void => BlockType::Empty,
            RetType::Ret(ty) => BlockType::Result(self.val_type(*ty)?),
            RetType::NotAFunction => {
                panic!("indexes mismatch, expected a function type",)
            }
        };

        self.current_func += 1;

        self.inject_prologue(&mut f);
        self.instrument_body(wrapper_bt, &mut f, func)?;
        self.inject_epilogue(&mut f);

        code.function(&f);

        self.instrumented += 1;

        Ok(())
    }
}

fn prepare_pass(bytes: &[u8]) -> Result<CallDepthGuard, Box<dyn Error>> {
    let mut has_global = false;
    let mut imported = 0u32;
    let mut defined = 0u32;
    // Result types of every declared type, indexed by type index (non-func
    // types occupy a slot they never reference).
    let mut type_results: Vec<RetType> = Vec::new();
    // Type index of each defined function, in code-section order.
    let mut func_type_idx: Vec<u32> = Vec::new();
    for payload in Parser::new(0).parse_all(bytes) {
        match payload? {
            Payload::ImportSection(reader) => {
                // One section entry (`Imports`) can expand to several `Import`s in the
                // compact encoding, hence the nested loop.
                for imports in reader {
                    for item in imports? {
                        let (_, import) = item?;
                        if matches!(import.ty, TypeRef::Global(_)) {
                            imported += 1;
                        }
                    }
                }
            }
            Payload::GlobalSection(reader) => {
                has_global = true;
                defined = reader.count();
            }
            Payload::TypeSection(reader) => {
                for rec_group in reader {
                    for sub_type in rec_group?.types() {
                        let result = match &sub_type.composite_type.inner {
                            CompositeInnerType::Func(ft) => match ft.results() {
                                [] => RetType::Void,
                                [ty] => RetType::Ret(*ty),
                                many => {
                                    return Err(format!(
                                        "function type has {} results; \
                                             multi-value returns are unsupported",
                                        many.len()
                                    )
                                    .into())
                                }
                            },
                            _ => RetType::NotAFunction,
                        };
                        type_results.push(result);
                    }
                }
            }
            Payload::FunctionSection(reader) => {
                for ty_idx in reader {
                    func_type_idx.push(ty_idx?);
                }
            }
            _ => {}
        }
    }

    // The Reencode `parse_global_section` hook only fires when a global section
    // exists; without one the injected `call_depth` global is never appended,
    // yet `depth` below still points at its index.
    assert!(
        has_global,
        "module has no global section; cannot inject the call_depth global"
    );

    let func_results = func_type_idx
        .iter()
        .map(|&ti| type_results[ti as usize].clone())
        .collect();

    Ok(CallDepthGuard {
        depth: imported + defined,
        instrumented: 0,
        max_call_depth: 2000,
        func_results,
        current_func: 0,
    })
}

pub fn main() -> Result<(), Box<dyn Error>> {
    let input = env::args().nth(1).expect("usage: instrument <PATH>");
    let bytes = fs::read(&input)?;

    let mut pass = prepare_pass(&bytes)?;
    let mut module = Module::new();
    pass.parse_core_module(&mut module, Parser::new(0), &bytes)?;
    let out_bytes = module.finish();

    // Prove the instrumented module is still well-formed.
    wasmparser::validate(&out_bytes)?;

    let mut out = PathBuf::from(&input);
    out.set_extension("instr.wasm");
    fs::write(&out, &out_bytes)?;
    println!(
        "wrote {} ({} bytes); instrumented {} functions",
        out.display(),
        out_bytes.len(),
        pass.instrumented,
    );
    Ok(())
}
