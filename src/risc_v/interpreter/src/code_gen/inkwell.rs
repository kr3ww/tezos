// SPDX-FileCopyrightText: 2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

use inkwell::{builder::Builder, context::Context, values::IntValue};

pub struct InkwellBuilder<'ctx> {
    context: &'ctx Context,
    builder: Builder<'ctx>,
}

impl<'ctx> super::Builder for InkwellBuilder<'ctx> {
    type XValue = IntValue<'ctx>;

    fn x_const(&mut self, value: crate::machine_state::registers::XValue) -> Self::XValue {
        todo!()
    }

    fn x_add(&mut self, lhs: &Self::XValue, rhs: &Self::XValue) -> Self::XValue {
        todo!()
    }

    fn x_sub(&mut self, lhs: &Self::XValue, rhs: &Self::XValue) -> Self::XValue {
        todo!()
    }
    fn get_xreg(&mut self, reg: crate::machine_state::registers::XRegister) -> Self::XValue {
        todo!()
    }

    fn put_xreg(&mut self, reg: crate::machine_state::registers::XRegister, val: &Self::XValue) {
        todo!()
    }

    type Result = ();

    fn jump(self, pc: &Self::XValue) -> Self::Result {
        todo!()
    }

    fn finish(self, instruction_width: crate::machine_state::registers::XValue) -> Self::Result {
        todo!()
    }

    fn branch(
        self,
        lhs: &Self::XValue,
        comparison: super::CompareOp,
        rhs: &Self::XValue,
        true_offset: crate::machine_state::registers::XValue,
        false_offset: crate::machine_state::registers::XValue,
    ) -> Self::Result {
        todo!()
    }
}
