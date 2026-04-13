// SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>
//
// SPDX-License-Identifier: MIT

//! Storage allocation tracking for Tezlink operations.
//!
//! This module tracks the number of new storage bytes allocated during a
//! single execution frame (one transfer or origination). It lives in
//! [`TcCtx`](crate::mir_ctx::TcCtx) and is flushed to
//! [`MichelsonJournal`](tezosx_journal::MichelsonJournal) at the end of
//! each frame via [`take`](TezlinkOperationStorage::take).
//!
//! Only positive deltas are counted: storage that shrinks (e.g. removing
//! big map entries) does not credit the operation, matching L1 semantics.

/// Tracks storage bytes allocated within a single execution frame.
#[derive(Debug, Default)]
pub struct TezlinkOperationStorage {
    /// Bytes of new storage allocated in this frame.
    bytes_allocated: u64,
}

impl TezlinkOperationStorage {
    pub fn new() -> Self {
        Self::default()
    }

    /// Record a storage update where the value at a given path changed
    /// size. Only positive deltas count (L1 does not credit freed
    /// storage).
    pub fn record_diff(&mut self, old_size: u64, new_size: u64) {
        self.bytes_allocated += new_size.saturating_sub(old_size);
    }

    /// Record a brand-new allocation (new big map entry, origination,
    /// big map type metadata, etc.).
    pub fn record_alloc(&mut self, size: u64) {
        self.bytes_allocated += size;
    }

    /// Return accumulated bytes and reset to 0, ready for the next
    /// frame. Mirrors
    /// [`TezlinkOperationGas::get_and_reset_milligas_consumed`](crate::gas::TezlinkOperationGas::get_and_reset_milligas_consumed).
    pub fn take(&mut self) -> u64 {
        std::mem::take(&mut self.bytes_allocated)
    }

    /// Read accumulated bytes without resetting.
    pub fn bytes_allocated(&self) -> u64 {
        self.bytes_allocated
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn new_starts_at_zero() {
        let tracker = TezlinkOperationStorage::new();
        assert_eq!(tracker.bytes_allocated(), 0);
    }

    #[test]
    fn record_diff_positive() {
        let mut tracker = TezlinkOperationStorage::new();
        tracker.record_diff(10, 30);
        assert_eq!(tracker.bytes_allocated(), 20);
    }

    #[test]
    fn record_diff_negative_is_zero() {
        let mut tracker = TezlinkOperationStorage::new();
        tracker.record_diff(30, 10);
        assert_eq!(tracker.bytes_allocated(), 0);
    }

    #[test]
    fn record_alloc_accumulates() {
        let mut tracker = TezlinkOperationStorage::new();
        tracker.record_alloc(100);
        tracker.record_alloc(50);
        assert_eq!(tracker.bytes_allocated(), 150);
    }

    #[test]
    fn take_returns_and_resets() {
        let mut tracker = TezlinkOperationStorage::new();
        tracker.record_alloc(42);
        assert_eq!(tracker.take(), 42);
        assert_eq!(tracker.bytes_allocated(), 0);
    }

    #[test]
    fn mixed_operations() {
        let mut tracker = TezlinkOperationStorage::new();
        tracker.record_alloc(100); // new big map entry
        tracker.record_diff(20, 35); // storage update +15
        tracker.record_diff(50, 30); // storage shrink (0)
        tracker.record_alloc(10); // another alloc
        assert_eq!(tracker.bytes_allocated(), 125);
    }
}
