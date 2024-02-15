// SPDX-FileCopyrightText: 2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

use crate::machine_state::registers::{XRegister, XValue};
use inkwell::{
    basic_block::BasicBlock,
    builder::Builder,
    context::Context,
    execution_engine::JitFunction,
    values::{IntValue, PointerValue},
    AddressSpace,
};
use std::collections::BTreeMap;

#[derive(Clone)]
pub struct InkwellXValue<'ctx> {
    ir_value: IntValue<'ctx>,
    value: Option<XValue>,
}

pub struct InkwellContext<'ctx> {
    program_counter: InkwellXValue<'ctx>,
    context: &'ctx Context,
    builder: Builder<'ctx>,
    int_registers_ptr: PointerValue<'ctx>,
    int_registers: BTreeMap<XRegister, InkwellXValue<'ctx>>,
}

impl<'ctx> InkwellContext<'ctx> {
    pub fn new(
        context: &'ctx Context,
        pc: XValue,
        block: BasicBlock,
        int_registers_ptr: PointerValue<'ctx>,
    ) -> Self {
        let builder = context.create_builder();
        builder.position_at_end(block);

        Self {
            program_counter: InkwellXValue {
                ir_value: context.i64_type().const_int(pc, false),
                value: Some(pc),
            },
            context,
            builder,
            int_registers_ptr,
            int_registers: BTreeMap::new(),
        }
    }

    pub fn const_int(&self, value: XValue) -> InkwellXValue<'ctx> {
        InkwellXValue {
            ir_value: self.context.i64_type().const_int(value, false),
            value: Some(value),
        }
    }

    fn read_int_register(&mut self, reg: XRegister) -> InkwellXValue<'ctx> {
        self.int_registers
            .entry(reg)
            .or_insert_with(|| {
                let ir_value = if reg.is_zero() {
                    self.context.i64_type().const_zero()
                } else {
                    let ptr = unsafe {
                        self.builder
                            .build_gep(
                                self.context.i64_type().ptr_type(AddressSpace::default()),
                                self.int_registers_ptr,
                                &[self.context.i64_type().const_int(reg as u64, false)],
                                "reg_src",
                            )
                            .unwrap()
                    };
                    let ir_value = self
                        .builder
                        .build_load(self.context.i64_type(), ptr, "reg")
                        .unwrap();
                    ir_value.into_int_value()
                };

                InkwellXValue {
                    ir_value,
                    value: None,
                }
            })
            .clone()
    }

    fn write_int_register(&mut self, reg: XRegister, value: InkwellXValue<'ctx>) {
        if reg.is_zero() {
            return;
        }

        self.int_registers.insert(reg, value);
    }

    fn int_add(
        &mut self,
        lhs: &InkwellXValue<'ctx>,
        rhs: &InkwellXValue<'ctx>,
    ) -> InkwellXValue<'ctx> {
        let value = lhs
            .value
            .as_ref()
            .zip(rhs.value.as_ref())
            .map(|(&l, &r)| l.wrapping_add(r));

        let ir_value = self
            .builder
            .build_int_add(lhs.ir_value, rhs.ir_value, "res")
            .unwrap();

        InkwellXValue { value, ir_value }
    }

    fn int_sub(
        &mut self,
        lhs: &InkwellXValue<'ctx>,
        rhs: &InkwellXValue<'ctx>,
    ) -> InkwellXValue<'ctx> {
        let value = lhs
            .value
            .as_ref()
            .zip(rhs.value.as_ref())
            .map(|(&l, &r)| l.wrapping_sub(r));

        let ir_value = self
            .builder
            .build_int_sub(lhs.ir_value, rhs.ir_value, "res")
            .unwrap();

        InkwellXValue { value, ir_value }
    }

    fn bump_pc(&mut self, offset: XValue) {
        self.program_counter = self.int_add(&self.program_counter.clone(), &self.const_int(offset));
    }

    pub fn li(&mut self, rd: XRegister, imm: XValue) {
        let val = self.const_int(imm);
        self.write_int_register(rd, val);
        self.bump_pc(4);
    }

    pub fn add(&mut self, rd: XRegister, rs1: XRegister, rs2: XRegister) {
        let lhs = self.read_int_register(rs1);
        let rhs = self.read_int_register(rs2);
        let val = self.int_add(&lhs, &rhs);
        self.write_int_register(rd, val);
        self.bump_pc(4);
    }

    pub fn sub(&mut self, rd: XRegister, rs1: XRegister, rs2: XRegister) {
        let lhs = self.read_int_register(rs1);
        let rhs = self.read_int_register(rs2);
        let val = self.int_sub(&lhs, &rhs);
        self.write_int_register(rd, val);
        self.bump_pc(4);
    }

    pub fn beq<R>(
        &mut self,
        rs1: XRegister,
        rs2: XRegister,
        off: XValue,
        k: impl FnOnce(&mut Self) -> R,
    ) -> R {
        let current_block = self.builder.get_insert_block().unwrap();
        let false_block = self
            .context
            .insert_basic_block_after(current_block, "false");
        let true_block = self.context.insert_basic_block_after(false_block, "true");

        let lhs = self.read_int_register(rs1);
        let rhs = self.read_int_register(rs2);
        let cmp = self
            .builder
            .build_int_compare(inkwell::IntPredicate::EQ, lhs.ir_value, rhs.ir_value, "beq")
            .unwrap();
        self.builder
            .build_conditional_branch(cmp, true_block, false_block)
            .unwrap();

        self.builder.position_at_end(false_block);

        let next_builder = self.context.create_builder();
        next_builder.position_at_end(true_block);

        let mut next_context = Self {
            program_counter: self.int_add(&self.program_counter.clone(), &self.const_int(off)),
            context: self.context,
            builder: next_builder,
            int_registers_ptr: self.int_registers_ptr,
            int_registers: self.int_registers.clone(),
        };

        let res = k(&mut next_context);

        self.bump_pc(4);

        res
    }

    pub fn return_pc(&mut self) {
        for (reg, value) in &self.int_registers {
            let ptr = unsafe {
                self.builder
                    .build_gep(
                        self.context.i64_type().ptr_type(AddressSpace::default()),
                        self.int_registers_ptr,
                        &[self.context.i64_type().const_int(*reg as u64, false)],
                        "reg_src",
                    )
                    .unwrap()
            };

            self.builder.build_store(ptr, value.ir_value).unwrap();
        }

        self.builder
            .build_return(Some(&self.program_counter.ir_value))
            .unwrap();
    }
}

unsafe extern "C" fn hello() -> i64 {
    1335
}

#[allow(dead_code)]
pub fn foo1() {
    let ctx = Context::create();
    let modul = ctx.create_module("foo");

    let fun = modul.add_function("bar", ctx.i64_type().fn_type(&[], false), None);
    let blk = ctx.append_basic_block(fun, "entry");

    let bld = ctx.create_builder();
    bld.position_at_end(blk);

    let ext_fn_type = ctx.i64_type().fn_type(&[], false);
    let ptr = ctx
        .i64_type()
        .const_int(hello as usize as u64, false)
        .const_to_pointer(ext_fn_type.ptr_type(AddressSpace::default()));
    let res = bld
        .build_indirect_call(ext_fn_type, ptr, &[], "ext")
        .unwrap()
        .try_as_basic_value()
        .left()
        .unwrap();
    bld.build_return(Some(&res)).unwrap();

    unsafe {
        let ee = modul
            .create_jit_execution_engine(inkwell::OptimizationLevel::Aggressive)
            .unwrap();
        let jfun: JitFunction<'_, unsafe extern "C" fn() -> i64> = ee.get_function("bar").unwrap();
        let r = jfun.call();

        eprintln!("> {r}");
    }
}

#[allow(dead_code)]
pub fn foo2() {
    let ctx = Context::create();
    let modul = ctx.create_module("foo");

    let reg_array_ty = ctx.i64_type().ptr_type(AddressSpace::default());
    let fun = modul.add_function(
        "bar",
        ctx.i64_type().fn_type(&[reg_array_ty.into()], false),
        None,
    );
    let blk = ctx.append_basic_block(fun, "entry");

    let int_registers_ptr = fun.get_first_param().unwrap().into_pointer_value();

    let mut ic = InkwellContext::new(&ctx, 0, blk, int_registers_ptr);

    ic.li(XRegister::x1, 1337);
    ic.sub(XRegister::x1, XRegister::x1, XRegister::x2);
    ic.li(XRegister::x2, 7331);
    ic.add(XRegister::x3, XRegister::x2, XRegister::x1);
    ic.li(XRegister::x4, 7331 + 1337);
    ic.beq(XRegister::x3, XRegister::x4, 8, |ic| {
        ic.return_pc();
    });
    ic.return_pc();

    modul.print_to_stderr();

    unsafe {
        let ee = modul
            .create_jit_execution_engine(inkwell::OptimizationLevel::Aggressive)
            .unwrap();

        let compiled: JitFunction<'_, unsafe extern "C" fn(*mut u64) -> i64> =
            ee.get_function("bar").unwrap();

        let mut regs = [1u64; 31];
        regs[1] = 0;
        let rpc = compiled.call(regs.as_mut_ptr());

        eprintln!("> pc = {rpc}");
        eprintln!("> regs = {regs:?}");
    }
}

#[allow(dead_code)]
pub fn foo3() {
    let ctx = Context::create();
    let modul = ctx.create_module("test");

    let f1 = modul.add_function("fun1", ctx.void_type().fn_type(&[], false), None);
    let b1 = ctx.append_basic_block(f1, "block");

    let f2 = modul.add_function("fun2", ctx.void_type().fn_type(&[], false), None);
    let b2 = ctx.append_basic_block(f2, "block");

    let bld = ctx.create_builder();
    bld.position_at_end(b1);
    bld.build_unconditional_branch(b2).unwrap();
    bld.build_return(None).unwrap();

    let bld = ctx.create_builder();
    bld.position_at_end(b2);
    bld.build_unconditional_branch(b1).unwrap();
    bld.build_return(None).unwrap();

    modul.print_to_stderr();

    unsafe {
        let ee = modul
            .create_jit_execution_engine(inkwell::OptimizationLevel::Aggressive)
            .unwrap();
        let compiled: JitFunction<'_, unsafe extern "C" fn()> = ee.get_function("fun1").unwrap();
        // compiled.call();
    }
}

#[cfg(test)]
mod tests {
    #[test]
    fn test_foo1() {
        super::foo1()
    }

    #[test]
    fn test_foo2() {
        super::foo2()
    }

    #[test]
    fn test_foo3() {
        super::foo3()
    }
}
