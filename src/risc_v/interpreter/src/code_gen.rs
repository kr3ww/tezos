// SPDX-FileCopyrightText: 2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

#[cfg(test)]
mod tests {
    use crate::{
        machine_state::registers::XRegister,
        parser::instruction::{Instr, RTypeArgs},
    };
    use inkwell::{builder::Builder, context::Context, values::IntValue};
    use std::collections::BTreeMap;

    #[test]
    fn test_inkwell() {
        let context = Context::create();
        let builder = context.create_builder();

        let module = context.create_module("foo");
        let main_func = module.add_function("main", context.void_type().fn_type(&[], false), None);
        let main_block = context.append_basic_block(main_func, "entry");

        builder.position_at_end(main_block);

        fn build_add<'ctx>(
            builder: &Builder<'ctx>,
            registers: &mut BTreeMap<XRegister, IntValue<'ctx>>,
            args: &RTypeArgs,
        ) {
            if args.rd.is_zero() {
                return;
            }

            let rs1 = *registers.get(&args.rs1).unwrap();
            let rs2 = *registers.get(&args.rs2).unwrap();

            let rd = builder.build_int_add(rs1, rs2, "rd").unwrap();
            registers.insert(args.rd, rd);
        }
    }
}
