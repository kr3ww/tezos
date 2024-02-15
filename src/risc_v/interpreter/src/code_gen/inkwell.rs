// SPDX-FileCopyrightText: 2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

use crate::machine_state::registers::XValue;

pub struct InkwellXValue {}

impl From<XValue> for InkwellXValue {
    fn from(value: XValue) -> Self {
        todo!()
    }
}

impl super::BuilderXValue for InkwellXValue {
    fn add(&self, rhs: &Self) -> Self {
        todo!()
    }
}

pub struct InkwellContext {}

impl super::Builder for InkwellXValue {
    type XValue = InkwellXValue;

    fn get_xreg(&mut self, reg: crate::machine_state::registers::XRegister) -> Self::XValue {
        todo!()
    }

    fn put_xreg(&mut self, reg: crate::machine_state::registers::XRegister, val: &Self::XValue) {
        todo!()
    }

    fn get_pc(&mut self) -> Self::XValue {
        todo!()
    }

    fn put_pc(&mut self, pc: Self::XValue) {
        todo!()
    }

    fn increment_pc(&mut self, offset: XValue) {
        todo!()
    }
}
