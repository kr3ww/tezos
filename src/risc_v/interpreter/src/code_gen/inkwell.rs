// SPDX-FileCopyrightText: 2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

use crate::machine_state::registers::{XRegister, XValue};
use inkwell::{basic_block::BasicBlock, builder::Builder, context::Context, values::IntValue};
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
    int_registers: BTreeMap<XRegister, InkwellXValue<'ctx>>,
    uninit_int_registers: BTreeMap<XRegister, IntValue<'ctx>>,
}

impl<'ctx> InkwellContext<'ctx> {
    fn const_int(&self, value: XValue) -> InkwellXValue<'ctx> {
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
            int_registers: self.int_registers.clone(),
            uninit_int_registers: BTreeMap::new(),
        };

        let res = k(&mut next_context);

        self.uninit_int_registers
            .append(&mut next_context.uninit_int_registers);

        self.bump_pc(4);

        res
    }
}
