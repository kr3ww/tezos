// SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>
//
// SPDX-License-Identifier: MIT

#[derive(Debug, Default, PartialEq, Eq)]
pub struct MichelsonJournal {
    pub depth_level: usize,
    /// Binary-encoded `AppliedOperation` receipts produced by incoming
    /// CRACs (EVM → Michelson).  These are collected during EVM tx
    /// execution and later drained into the Tezos block.
    pub pending_crac_receipts: Vec<Vec<u8>>,
}

impl MichelsonJournal {
    pub fn new() -> Self {
        Self::default()
    }
}
