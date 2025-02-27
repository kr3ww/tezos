// SPDX-FileCopyrightText: 2025 Functori <contact@functori.com>
//
// SPDX-License-Identifier: MIT

use crate::configuration::EvmLimits;

// I think we'll move any read in the durable storag related to evm constant here
#[derive(Clone, Copy, Debug)]
pub enum ChainFamily {
    Evm(EvmLimits),
    Michelson,
}

impl std::fmt::Display for ChainFamily {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            Self::Evm(limits) => write!(f, "EVM - limits: {:?}", limits),
            Self::Michelson => write!(f, "Michelson"),
        }
    }
}
