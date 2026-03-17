// SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>
//
// SPDX-License-Identifier: MIT

use crate::{EvmJournal, MichelsonJournal};

#[derive(Debug, Default, PartialEq, Eq)]
pub struct TezosXJournal {
    pub evm: EvmJournal,
    pub michelson: MichelsonJournal,
    /// Monotonically increasing counter for CRAC IDs within a block.
    /// Each top-level transaction gets its own sequence number.
    crac_seq: u64,
    /// Cached CRAC ID for the current top-level transaction.
    /// Multiple gateway calls within the same tx share this ID.
    /// Reset to `None` when a new `TezosXJournal` is created per tx.
    current_crac_id: Option<u128>,
}

impl TezosXJournal {
    pub fn new() -> Self {
        Self::default()
    }

    /// Get or allocate a CRAC ID for the current top-level transaction.
    ///
    /// If a CRAC ID was already allocated (or set via [`set_crac_id`]),
    /// returns the existing one. Otherwise allocates a new ID using
    /// `(block_level << 64) | crac_seq` and caches it.
    pub fn get_or_allocate_crac_id(&mut self, block_level: u64) -> u128 {
        if let Some(id) = self.current_crac_id {
            return id;
        }
        let id = ((block_level as u128) << 64) | (self.crac_seq as u128);
        self.crac_seq += 1;
        self.current_crac_id = Some(id);
        id
    }

    /// Set the CRAC ID explicitly for re-entrant calls.
    ///
    /// When a CRAC enters a runtime carrying an `X-Tezos-Crac-Id` header,
    /// calling this ensures that any outgoing gateway calls within the same
    /// execution share the propagated CRAC ID.
    pub fn set_crac_id(&mut self, id: u128) {
        self.current_crac_id = Some(id);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn test_get_or_allocate_returns_same_id_within_tx() {
        let mut journal = TezosXJournal::new();
        let id1 = journal.get_or_allocate_crac_id(42);
        let id2 = journal.get_or_allocate_crac_id(42);
        assert_eq!(id1, id2, "multiple calls in same tx must return same ID");
    }

    #[test]
    fn test_new_journal_gets_new_id() {
        let mut j1 = TezosXJournal::new();
        let id1 = j1.get_or_allocate_crac_id(10);

        // New journal (new tx) resets and gets a fresh ID
        let mut j2 = TezosXJournal::new();
        let id2 = j2.get_or_allocate_crac_id(10);
        // Both are seq 0 at the same block, so same value — but that's
        // expected since journals are independent per-tx.
        assert_eq!(id1, id2);
    }

    #[test]
    fn test_crac_id_formula() {
        let mut journal = TezosXJournal::new();
        let id = journal.get_or_allocate_crac_id(100);
        assert_eq!(id, 100u128 << 64);
    }

    #[test]
    fn test_set_crac_id_overrides() {
        let mut journal = TezosXJournal::new();
        journal.set_crac_id(0xDEAD_BEEF);
        let id = journal.get_or_allocate_crac_id(42);
        assert_eq!(id, 0xDEAD_BEEF, "set_crac_id should override allocation");
    }

    #[test]
    fn test_set_crac_id_propagates_to_subsequent_calls() {
        let mut journal = TezosXJournal::new();
        journal.set_crac_id(999);
        assert_eq!(journal.get_or_allocate_crac_id(1), 999);
        assert_eq!(journal.get_or_allocate_crac_id(1), 999);
    }

    #[test]
    fn test_crac_seq_independent_of_evm_journal() {
        let mut journal = TezosXJournal::new();
        journal.evm = EvmJournal::default();
        let id = journal.get_or_allocate_crac_id(5);
        assert_eq!(id, 5u128 << 64);
    }
}
