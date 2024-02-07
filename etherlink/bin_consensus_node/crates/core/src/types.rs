// SPDX-FileCopyrightText: 2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

//! DSN core types.

use serde::{Deserialize, Serialize};

/// Transaction — raw bytes.
///
/// DSN is not aware of a particular transaction kind and fields.
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct Transaction(pub Vec<u8>);

/// Pre-block — a set of ordered transactions.
///
/// Pre-block is a candidate to become a L2 block,
/// however there is no bijection:
///     - Some transactions might be invalid and not make it to the block
///     - The entire pre-block might be discarded due to a fatal error
///
/// Pre-block is an abstraction over consensus-specific block "proposals".
/// It does not contain attestations (quorum certificates) and assumes
/// trusted communication only.
#[derive(Debug, Default, Clone, Serialize, Deserialize)]
pub struct PreBlock {
    pub header: PreBlockHeader,
    pub transactions: Vec<Transaction>,
}

/// Pre-block header contains ID and protocol-specific metadata.
#[derive(Debug, Default, Clone, Serialize, Deserialize)]
pub struct PreBlockHeader {
    /// Pre-block is identified by an incrementing integer counter.
    pub id: u64,
    pub metadata: PreBlockMetadata,
}

/// Pre-block metadata contains extra fields useful for debugging and
/// collecting statistics.
///
/// It should not be exposed to external clients.
#[derive(Debug, Default, Clone, Serialize, Deserialize)]
pub struct PreBlockMetadata {
    /// Authority index in the committee config
    pub author: u16,
}

impl Transaction {
    pub fn size(&self) -> usize {
        self.0.len()
    }
}
