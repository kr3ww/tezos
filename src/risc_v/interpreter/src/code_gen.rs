// SPDX-FileCopyrightText: 2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

mod inkwell;

use crate::machine_state::{
    bus::Address,
    registers::{XRegister, XValue},
};

#[derive(Clone, Copy, Debug)]
#[repr(u64)]
pub enum InstructionWidth {
    Compressed = 2,
    Uncompressed = 4,
}

impl InstructionWidth {
    fn to_width(self) -> XValue {
        self as XValue
    }
}

pub enum Source {
    Immediate(XValue),
    Register(XRegister),
}

pub enum Instruction {
    BranchEqual {
        width: InstructionWidth,
        lhs: Source,
        rhs: Source,
        target: Box<JumpTarget>,
    },

    JumpRelative {
        width: InstructionWidth,
        link: Option<XRegister>,
        offset: XValue,
    },

    JumpRegister {
        width: InstructionWidth,
        link: Option<XRegister>,
        base: XRegister,
        offset: XValue,
    },
}

pub enum JumpTarget {
    Blind { address: Address },
    Loaded { instructions: Vec<Instruction> },
}

#[cfg(test)]
mod tests {}
