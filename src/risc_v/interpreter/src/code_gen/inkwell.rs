// SPDX-FileCopyrightText: 2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

use super::Instr;
use crate::machine_state::{
    bus::Address,
    registers::{XRegister, XValue},
};
use inkwell::{context::Context, values::IntValue};
use std::collections::BTreeMap;

#[derive(Clone)]
pub struct InkwellXValue<'ctx> {
    ir_value: IntValue<'ctx>,
    value: Option<XValue>,
}

pub struct InkwellContext<'ctx> {
    program_counter: Address,
    context: &'ctx Context,
    int_registers: BTreeMap<XRegister, InkwellXValue<'ctx>>,
    uninit_int_registers: BTreeMap<XRegister, IntValue<'ctx>>,
}

impl<'ctx> InkwellContext<'ctx> {
    fn const_int(&self, value: XValue) -> InkwellXValue {
        InkwellXValue {
            ir_value: self.context.i64_type().const_int(value, false),
            value: Some(value),
        }
    }

    fn read_int_register(&mut self, reg: XRegister) -> InkwellXValue<'ctx> {
        self.int_registers
            .entry(reg)
            .or_insert_with(|| {
                let ir_value = self.context.i64_type().const_zero();
                self.uninit_int_registers.insert(reg, ir_value);
                InkwellXValue {
                    ir_value,
                    value: None,
                }
            })
            .clone()
    }

    fn write_int_register(&mut self, reg: XRegister, value: InkwellXValue<'ctx>) {
        self.int_registers.insert(reg, value);
    }

    fn init_int_register(&mut self, reg: XRegister, value: IntValue<'ctx>) -> bool {
        self.uninit_int_registers
            .remove(&reg)
            .map(|int_value| int_value.replace_all_uses_with(value))
            .is_some()
    }

    pub fn interp(&mut self, instr: Instr) {
        match instr {
            Instr::Branch {
                pred,
                lhs,
                rhs,
                offset,
            } => todo!(),

            Instr::Jump { link, dest } => todo!(),

            Instr::JumpRel { link, dest, offset } => todo!(),

            Instr::Add {
                lhs,
                rhs,
                res,
                next,
            } => todo!(),

            Instr::Sub {
                lhs,
                rhs,
                res,
                next,
            } => todo!(),
        }
    }
}
