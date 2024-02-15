// SPDX-FileCopyrightText: 2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

mod inkwell;

use crate::machine_state::{
    bus::Address,
    registers::{XRegister, XValue},
};

pub enum Pred {
    Eq,
    Lt,
    Ge,
}

pub enum Instr {
    Branch {
        pred: Pred,
        lhs: XRegister,
        rhs: XRegister,
        offset: XValue,
    },

    Jump {
        link: XRegister,
        dest: Address,
    },

    JumpRel {
        link: XRegister,
        dest: XRegister,
        offset: Address,
    },

    Add {
        lhs: XRegister,
        rhs: XRegister,
        res: XRegister,
        next: Box<Self>,
    },

    Sub {
        lhs: XRegister,
        rhs: XRegister,
        res: XRegister,
        next: Box<Self>,
    },
}

#[cfg(test)]
mod tests {}
