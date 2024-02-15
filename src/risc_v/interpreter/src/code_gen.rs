// SPDX-FileCopyrightText: 2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

use std::ops::Add;

use crate::{
    machine_state::registers::{XRegister, XValue},
    parser::instruction::{ITypeArgs, RTypeArgs},
};

pub trait ContextXValue
where
    for<'a> Self: Add<&'a Self, Output = Self>,
    Self: From<XValue>,
{
}

pub trait Context {
    type XValue: ContextXValue;

    fn get_xreg(&mut self, reg: XRegister) -> Self::XValue;

    fn put_xreg(&mut self, reg: XRegister, val: &Self::XValue);
}

fn build_add(context: &mut impl Context, args: &RTypeArgs) {
    if args.rd.is_zero() {
        return;
    }

    let rs1 = context.get_xreg(args.rs1);
    let rs2 = context.get_xreg(args.rs2);

    let rd = rs1.add(&rs2);
    context.put_xreg(args.rd, &rd);
}

fn build_addi<C: Context>(context: &mut C, args: &ITypeArgs) {
    if args.rd.is_zero() {
        return;
    }

    let rs1 = context.get_xreg(args.rs1);
    let rs2 = C::XValue::from(args.imm as u64);

    let rd = rs1.add(&rs2);
    context.put_xreg(args.rd, &rd);
}

fn build_sub<'ctx>(context: &mut impl Context, args: &RTypeArgs) {
    if args.rd.is_zero() {
        return;
    }

    let rs1 = context.get_xreg(args.rs1);
    let rs2 = context.get_xreg(args.rs2);

    let rd = rs1.add(&rs2);
    context.put_xreg(args.rd, &rd);
}

#[cfg(test)]
mod tests {}
