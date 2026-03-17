// SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>
//
// SPDX-License-Identifier: MIT

use sha3::{Digest, Keccak256};

use crate::{EvmJournal, MichelsonJournal};

/// Compute a CRAC-ID from block level and transaction index.
///
/// ```text
/// CRAC-ID = keccak256("CRAC-v1" || block_level_u32_be || tx_index_u32_be)
/// ```
///
/// See [L2-1010](https://linear.app/tezos/issue/L2-1010/012-crac-id).
pub fn compute_crac_id(block_level: u32, tx_index: u32) -> [u8; 32] {
    let mut hasher = Keccak256::new();
    hasher.update(b"CRAC-v1");
    hasher.update(block_level.to_be_bytes());
    hasher.update(tx_index.to_be_bytes());
    hasher.finalize().into()
}

#[derive(Debug, Default, PartialEq, Eq)]
pub struct TezosXJournal {
    pub evm: EvmJournal,
    pub michelson: MichelsonJournal,
    /// Monotonically increasing counter for CRAC IDs within a block.
    /// Each top-level transaction gets its own sequence number.
    crac_seq: u32,
    /// Cached CRAC ID for the current top-level transaction.
    /// Multiple gateway calls within the same tx share this ID.
    /// Reset to `None` when a new `TezosXJournal` is created per tx.
    current_crac_id: Option<[u8; 32]>,
}

impl TezosXJournal {
    pub fn new() -> Self {
        Self::default()
    }

    /// Get or allocate a CRAC ID for the current top-level transaction.
    ///
    /// If a CRAC ID was already allocated (or set via [`set_crac_id`]),
    /// returns the existing one. Otherwise allocates a new ID using
    /// [`compute_crac_id`] with the current `crac_seq` and caches it.
    pub fn get_or_allocate_crac_id(&mut self, block_level: u32) -> [u8; 32] {
        if let Some(id) = self.current_crac_id {
            return id;
        }
        let id = compute_crac_id(block_level, self.crac_seq);
        self.crac_seq += 1;
        self.current_crac_id = Some(id);
        id
    }

    /// Set the CRAC ID explicitly for re-entrant calls.
    ///
    /// When a CRAC enters a runtime carrying an `X-Tezos-Crac-Id` header,
    /// calling this ensures that any outgoing gateway calls within the same
    /// execution share the propagated CRAC ID.
    pub fn set_crac_id(&mut self, id: [u8; 32]) {
        self.current_crac_id = Some(id);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn test_compute_crac_id_deterministic() {
        let id1 = compute_crac_id(100, 7);
        let id2 = compute_crac_id(100, 7);
        assert_eq!(id1, id2, "same inputs must produce same ID");
    }

    #[test]
    fn test_compute_crac_id_no_collisions() {
        // Different blocks, same index
        assert_ne!(compute_crac_id(1, 0), compute_crac_id(2, 0));
        // Same block, different indices
        assert_ne!(compute_crac_id(5, 0), compute_crac_id(5, 1));
    }

    #[test]
    fn test_compute_crac_id_is_32_bytes() {
        let id = compute_crac_id(0, 0);
        assert_eq!(id.len(), 32);
        // Not all zeros (keccak of non-empty input)
        assert_ne!(id, [0u8; 32]);
    }

    #[test]
    fn test_get_or_allocate_returns_same_id_within_tx() {
        let mut journal = TezosXJournal::new();
        let id1 = journal.get_or_allocate_crac_id(42);
        let id2 = journal.get_or_allocate_crac_id(42);
        assert_eq!(id1, id2, "multiple calls in same tx must return same ID");
    }

    #[test]
    fn test_get_or_allocate_uses_compute_crac_id() {
        let mut journal = TezosXJournal::new();
        let id = journal.get_or_allocate_crac_id(100);
        assert_eq!(id, compute_crac_id(100, 0));
    }

    #[test]
    fn test_set_crac_id_overrides() {
        let mut journal = TezosXJournal::new();
        let custom = [0xAB; 32];
        journal.set_crac_id(custom);
        let id = journal.get_or_allocate_crac_id(42);
        assert_eq!(id, custom, "set_crac_id should override allocation");
    }

    #[test]
    fn test_set_crac_id_propagates_to_subsequent_calls() {
        let mut journal = TezosXJournal::new();
        let custom = [0x42; 32];
        journal.set_crac_id(custom);
        assert_eq!(journal.get_or_allocate_crac_id(1), custom);
        assert_eq!(journal.get_or_allocate_crac_id(1), custom);
    }

    #[test]
    fn test_crac_seq_independent_of_evm_journal() {
        let mut journal = TezosXJournal::new();
        journal.evm = EvmJournal::default();
        let id = journal.get_or_allocate_crac_id(5);
        assert_eq!(id, compute_crac_id(5, 0));
    }
}
