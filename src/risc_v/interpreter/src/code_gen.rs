// SPDX-FileCopyrightText: 2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

mod inkwell;

use crate::{
    machine_state::registers::{XRegister, XValue},
    parser::instruction::{ITypeArgs, RTypeArgs, SBTypeArgs},
};

pub trait BuilderXValue
where
    Self: From<XValue>,
{
    type Builder: Builder;

    fn add(&self, rhs: &Self) -> Self;
}

pub enum CompareOp {
    Equal,
    NotEqual,
    LowerThan,
    GreaterEqual,
    LowerThanUnsigned,
    GreaterEqualUnsigned,
}

pub trait Builder {
    type XValue: BuilderXValue<Builder = Self>;

    fn get_xreg(&mut self, reg: XRegister) -> Self::XValue;

    fn put_xreg(&mut self, reg: XRegister, val: &Self::XValue);

    type Result;

    fn jump(self, pc: &Self::XValue) -> Self::Result;

    fn finish(self, instruction_width: XValue) -> Self::Result;

    fn branch(
        self,
        comparison: CompareOp,
        lhs: &Self::XValue,
        rhs: &Self::XValue,
        true_offset: XValue,
        false_offset: XValue,
    ) -> Self::Result;
}

fn build_add<B: Builder>(mut context: B, args: &RTypeArgs) -> B::Result {
    if args.rd.is_zero() {
        return context.finish(4);
    }

    let rs1 = context.get_xreg(args.rs1);
    let rs2 = context.get_xreg(args.rs2);

    let rd = rs1.add(&rs2);
    context.put_xreg(args.rd, &rd);

    context.finish(4)
}

fn build_addi<B: Builder>(mut context: B, args: &ITypeArgs) -> B::Result {
    if args.rd.is_zero() {
        return context.finish(4);
    }

    let rs1 = context.get_xreg(args.rs1);
    let rs2 = B::XValue::from(args.imm as u64);

    let rd = rs1.add(&rs2);
    context.put_xreg(args.rd, &rd);

    context.finish(4)
}

fn build_sub<B: Builder>(mut context: B, args: &RTypeArgs) -> B::Result {
    if args.rd.is_zero() {
        return context.finish(4);
    }

    let rs1 = context.get_xreg(args.rs1);
    let rs2 = context.get_xreg(args.rs2);

    let rd = rs1.add(&rs2);
    context.put_xreg(args.rd, &rd);

    context.finish(4)
}

fn build_jalr<B: Builder>(mut context: B, args: &ITypeArgs) -> B::Result {
    let rs1 = context.get_xreg(args.rs1);
    let rs2 = B::XValue::from(args.imm as u64);

    let pc = rs1.add(&rs2);
    context.jump(&pc)
}

fn build_bne<B: Builder>(mut context: B, args: &SBTypeArgs) -> B::Result {
    let rs1 = context.get_xreg(args.rs1);
    let rs2 = context.get_xreg(args.rs2);

    context.branch(CompareOp::NotEqual, &rs1, &rs2, args.imm as u64, 4)
}

#[cfg(test)]
mod tests {}
