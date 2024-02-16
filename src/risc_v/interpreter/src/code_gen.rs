// SPDX-FileCopyrightText: 2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

mod inkwell;

use crate::{
    machine_state::registers::{XRegister, XValue},
    parser::instruction::{ITypeArgs, RTypeArgs},
};

pub trait BuilderXValue
where
    Self: From<XValue>,
{
    fn add(&self, rhs: &Self) -> Self;
}

pub trait Builder {
    type XValue: BuilderXValue;

    fn get_xreg(&mut self, reg: XRegister) -> Self::XValue;

    fn put_xreg(&mut self, reg: XRegister, val: &Self::XValue);

    fn get_pc(&mut self) -> Self::XValue;

    fn put_pc(&mut self, pc: Self::XValue);

    fn increment_pc(&mut self, offset: XValue);
}

fn build_add(context: &mut impl Builder, args: &RTypeArgs) {
    if args.rd.is_zero() {
        return;
    }

    let rs1 = context.get_xreg(args.rs1);
    let rs2 = context.get_xreg(args.rs2);

    let rd = rs1.add(&rs2);
    context.put_xreg(args.rd, &rd);

    context.increment_pc(4);
}

fn build_addi<C: Builder>(context: &mut C, args: &ITypeArgs) {
    if args.rd.is_zero() {
        return;
    }

    let rs1 = context.get_xreg(args.rs1);
    let rs2 = C::XValue::from(args.imm as u64);

    let rd = rs1.add(&rs2);
    context.put_xreg(args.rd, &rd);

    context.increment_pc(4);
}

fn build_sub<'ctx>(context: &mut impl Builder, args: &RTypeArgs) {
    if args.rd.is_zero() {
        return;
    }

    let rs1 = context.get_xreg(args.rs1);
    let rs2 = context.get_xreg(args.rs2);

    let rd = rs1.add(&rs2);
    context.put_xreg(args.rd, &rd);

    context.increment_pc(4);
}

#[cfg(test)]
mod tests {}
