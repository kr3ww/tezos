// SPDX-FileCopyrightText: 2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

use crate::{
    machine_state::registers::XRegister,
    parser::instruction::{ITypeArgs, RTypeArgs},
};
use inkwell::{
    builder::Builder,
    context::Context,
    types::IntType,
    values::{IntValue, PointerValue},
};
use std::collections::{BTreeMap, BTreeSet};

struct Registers<'ctx> {
    global_registers: BTreeMap<XRegister, PointerValue<'ctx>>,
    read_registers: BTreeMap<XRegister, IntValue<'ctx>>,
    written_registers: BTreeSet<XRegister>,
    reg_type: IntType<'ctx>,
}

impl<'ctx> Registers<'ctx> {
    fn new(
        context: &'ctx Context,
        global_registers: BTreeMap<XRegister, PointerValue<'ctx>>,
    ) -> Self {
        let reg_type = context.i64_type();
        Self {
            global_registers,
            read_registers: BTreeMap::new(),
            written_registers: BTreeSet::new(),
            reg_type,
        }
    }

    fn get(&mut self, builder: &Builder<'ctx>, reg: XRegister) -> IntValue<'ctx> {
        if let Some(value) = self.read_registers.get(&reg) {
            return *value;
        }

        let value = builder
            .build_load(
                self.reg_type,
                *self.global_registers.get(&reg).unwrap(),
                "load",
            )
            .unwrap()
            .into_int_value();

        self.read_registers.insert(reg, value);

        value
    }

    fn put(&mut self, reg: XRegister, val: IntValue<'ctx>) {
        self.read_registers.insert(reg, val);
        self.written_registers.insert(reg);
    }

    fn commit(&self, builder: &Builder<'ctx>) {
        for reg in self.written_registers.iter() {
            builder
                .build_store(
                    *self.global_registers.get(reg).unwrap(),
                    *self.read_registers.get(reg).unwrap(),
                )
                .unwrap();
        }
    }
}

fn build_add<'ctx>(builder: &Builder<'ctx>, registers: &mut Registers<'ctx>, args: &RTypeArgs) {
    if args.rd.is_zero() {
        return;
    }

    let rs1 = registers.get(builder, args.rs1);
    let rs2 = registers.get(builder, args.rs2);

    let rd = builder.build_int_add(rs1, rs2, "rd").unwrap();
    registers.put(args.rd, rd);
}

fn build_addi<'ctx>(
    context: &'ctx Context,
    builder: &Builder<'ctx>,
    registers: &mut Registers<'ctx>,
    args: &ITypeArgs,
) {
    if args.rd.is_zero() {
        return;
    }

    let rs1 = registers.get(builder, args.rs1);
    let rs2 = context.i64_type().const_int(args.imm as u64, false);

    let rd = builder.build_int_add(rs1, rs2, "rd").unwrap();
    registers.put(args.rd, rd);
}

fn build_sub<'ctx>(builder: &Builder<'ctx>, registers: &mut Registers<'ctx>, args: &RTypeArgs) {
    if args.rd.is_zero() {
        return;
    }

    let rs1 = registers.get(builder, args.rs1);
    let rs2 = registers.get(builder, args.rs2);

    let rd = builder.build_int_sub(rs1, rs2, "rd").unwrap();
    registers.put(args.rd, rd);
}

#[cfg(test)]
mod tests {
    use super::{build_add, build_addi, build_sub, Registers};
    use crate::{
        machine_state::registers::{self, XRegister::*},
        parser::instruction::{ITypeArgs, RTypeArgs},
    };
    use inkwell::{
        context::Context,
        execution_engine::{ExecutionEngine, JitFunction},
        values::BasicValue,
        AddressSpace,
    };
    use std::collections::BTreeMap;

    #[test]
    fn test_inkwell() {
        let context = Context::create();

        let module = context.create_module("foo");

        let mut global_registers = BTreeMap::new();
        let zero = context.i64_type().const_int(0, false);
        for reg in 0..32 {
            let global = module.add_global(context.i64_type(), None, format!("x{reg}").as_str());
            global.set_initializer(&zero.as_basic_value_enum());
            let pointer = global.as_pointer_value();
            global_registers.insert(registers::parse_register(reg), pointer);
        }

        let main_func = module.add_function("main", context.i64_type().fn_type(&[], false), None);
        let main_block = context.append_basic_block(main_func, "entry");

        {
            let builder = context.create_builder();
            builder.position_at_end(main_block);

            let mut regs = Registers::new(&context, global_registers.clone());

            build_addi(
                &context,
                &builder,
                &mut regs,
                &ITypeArgs {
                    rd: x1,
                    rs1: x0,
                    imm: 100,
                },
            );

            build_addi(
                &context,
                &builder,
                &mut regs,
                &ITypeArgs {
                    rd: x2,
                    rs1: x0,
                    imm: 50,
                },
            );

            build_sub(
                &builder,
                &mut regs,
                &RTypeArgs {
                    rd: x3,
                    rs1: x1,
                    rs2: x2,
                },
            );

            build_add(
                &builder,
                &mut regs,
                &RTypeArgs {
                    rd: x4,
                    rs1: x2,
                    rs2: x3,
                },
            );

            regs.commit(&builder);

            builder
                .build_return(Some(&context.i64_type().const_int(1337, false)))
                .unwrap();
        }

        let reg_getters = {
            let mut getters = BTreeMap::new();

            for (reg, val) in global_registers.iter() {
                let name = format!("get_{reg:?}");
                let fun = module.add_function(
                    name.as_str(),
                    context.i64_type().fn_type(&[], false),
                    None,
                );
                let blk = context.append_basic_block(fun, "entry");

                let bld = context.create_builder();
                bld.position_at_end(blk);

                let val = bld
                    .build_load(
                        context.i64_type().ptr_type(AddressSpace::default()),
                        *val,
                        "val",
                    )
                    .unwrap();
                bld.build_return(Some(&val)).unwrap();

                getters.insert(*reg, move |ee: &ExecutionEngine| unsafe {
                    let fun: JitFunction<'_, unsafe extern "C" fn() -> i64> =
                        ee.get_function(name.as_str()).unwrap();
                    fun.call()
                });
            }

            getters
        };

        let ee = module
            .create_jit_execution_engine(inkwell::OptimizationLevel::Default)
            .unwrap();

        unsafe {
            let fun: JitFunction<'_, unsafe extern "C" fn() -> i64> =
                ee.get_function("main").unwrap();
            let result = fun.call();

            eprintln!("> result = {result}");

            for (reg, fun) in reg_getters {
                eprintln!("> reg({reg:?}) = {}", fun(&ee));
            }
        }
    }
}
