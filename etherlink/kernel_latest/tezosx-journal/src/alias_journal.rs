// SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>
//
// SPDX-License-Identifier: MIT

//! Typed journal for EVM-side alias materialisations.
//!
//! `EthereumRuntime::ensure_alias` writes the EIP-7702 delegation
//! `code_hash` and the `Origin::Alias` classification through direct
//! `host.store_write` calls — outside the REVM journal. Without a
//! kernel-level mechanism those writes survive any revert in the
//! surrounding EVM frame, so the alias outlives the CRAC that created
//! it.
//!
//! This module records every EVM-side alias materialisation as a typed
//! entry whose `undo` performs an entry-specific rollback (restore the
//! previous EVM `AccountInfo` bytes — or delete the path when none
//! existed — and delete the classification path). The REVM `JournalTr`
//! impl drives [`AliasJournal::push_external_checkpoint`] /
//! [`AliasJournal::commit_frame`] / [`AliasJournal::revert_frame`] at
//! every EVM frame boundary, so durable EVM-side alias state is tied to
//! the REVM frame lifecycle.
//!
//! The Tezos-side counterpart (KT1 alias creation in
//! `TezosRuntime::ensure_alias`) is handled separately through
//! [`MichelsonJournal::checkpoint`] over `/tez/tez_accounts`.
//!
//! Each variant carries the full durable paths it needs to operate on,
//! so this module has no compile-time dependency on the runtime crate's
//! internal path constants.
//!
//! [`MichelsonJournal::checkpoint`]: crate::MichelsonJournal::checkpoint

use tezos_smart_rollup_host::{
    path::OwnedPath, runtime::RuntimeError, storage::StorageV1,
};

/// One recorded EVM-side alias materialisation. Each variant carries
/// the durable paths and (where relevant) the bytes needed to undo the
/// writes performed by `EthereumRuntime::ensure_alias`.
#[derive(Debug, PartialEq, Eq)]
pub enum AliasMaterialisation {
    /// Branch 3: full materialisation — `set_info` wrote the EIP-7702
    /// delegation `code_hash` at `info_path`, the embedded
    /// `init_tezosx_alias` EVM transaction ran (its SSTOREs land in
    /// the REVM journal and are reverted by REVM's own
    /// `checkpoint_revert`), and `set_origin` wrote the
    /// `Origin::Alias` record at `classification_path`.
    ///
    /// `prev_info`:
    /// - `Some(bytes)` — the `info_path` held `bytes` before the
    ///   write; undo restores them via `store_write`.
    /// - `None` — the `info_path` was absent before the write; undo
    ///   deletes the path so the original state is recovered exactly
    ///   (a stale default-`AccountInfo` blob would otherwise persist
    ///   and look like a phantom account).
    ///
    /// Undo also deletes `classification_path` (a `set_origin` write
    /// only happens when `init_tezosx_alias` succeeds; on the
    /// init-failure path the delete is a no-op via
    /// [`ignore_path_not_found`]).
    EvmMaterialised {
        info_path: OwnedPath,
        prev_info: Option<Vec<u8>>,
        classification_path: OwnedPath,
    },

    /// Branch 2: the EIP-7702 delegation `code_hash` was already
    /// present from a legacy materialisation, and `ensure_alias`
    /// patched only the `Origin::Alias` classification. Undo deletes
    /// the classification path; `info` was not touched by this branch.
    EvmClassified { classification_path: OwnedPath },
}

impl AliasMaterialisation {
    /// Apply this entry's undo to the durable host.
    fn undo<Host: StorageV1>(self, host: &mut Host) -> Result<(), RuntimeError> {
        match self {
            Self::EvmMaterialised {
                info_path,
                prev_info,
                classification_path,
            } => {
                match prev_info {
                    Some(bytes) => host.store_write(&info_path, &bytes, 0)?,
                    None => ignore_path_not_found(host.store_delete(&info_path))?,
                }
                ignore_path_not_found(host.store_delete(&classification_path))
            }
            Self::EvmClassified {
                classification_path,
            } => ignore_path_not_found(host.store_delete(&classification_path)),
        }
    }
}

/// Treat `PathNotFound` as success. An entry's undo may target a path
/// that was never written (e.g. `EvmMaterialised` whose `set_origin`
/// failed before reaching the host): the undo of `set_origin` is a
/// no-op in that case.
fn ignore_path_not_found(result: Result<(), RuntimeError>) -> Result<(), RuntimeError> {
    match result {
        Ok(()) | Err(RuntimeError::PathNotFound) => Ok(()),
        Err(err) => Err(err),
    }
}

/// Frame-aware journal of EVM-side alias materialisations.
///
/// Entries pushed during an EVM call frame are dropped on
/// [`commit_frame`](Self::commit_frame) (and effectively persist to
/// the durable state already mutated) and undone in reverse order on
/// [`revert_frame`](Self::revert_frame). Nesting is handled by
/// [`push_external_checkpoint`](Self::push_external_checkpoint), which
/// stacks the entry-count watermark at frame entry — the same
/// per-frame bookkeeping pattern the [`MichelsonJournal`] uses.
///
/// [`MichelsonJournal`]: crate::MichelsonJournal
#[derive(Default, Debug, PartialEq, Eq)]
pub struct AliasJournal {
    /// Recorded materialisations awaiting commit (drop) or revert
    /// (undo). Insertion order: the entry at index N was pushed
    /// after the entry at index N-1.
    entries: Vec<AliasMaterialisation>,
    /// Per-EVM-frame watermark: the value of `entries.len()` when
    /// that frame was entered. `commit_frame`/`revert_frame` pops the
    /// topmost watermark.
    frame_watermarks: Vec<usize>,
}

impl AliasJournal {
    /// Record a materialisation. The entry will be undone if any
    /// ancestor EVM frame reverts before it has a chance to commit.
    pub fn record(&mut self, m: AliasMaterialisation) {
        self.entries.push(m);
    }

    /// Called by the kernel's `JournalTr::checkpoint` impl when REVM
    /// enters a new call frame.
    pub fn push_external_checkpoint(&mut self) {
        self.frame_watermarks.push(self.entries.len());
    }

    /// Called by the kernel's `JournalTr::checkpoint_commit` impl when
    /// REVM commits the topmost frame. Entries pushed during the
    /// frame are kept — they survive the commit and remain visible
    /// to ancestor frames for their own potential reverts.
    pub fn commit_frame(&mut self) {
        // Tolerate an empty stack: if `commit_frame` is called without
        // a matching `push_external_checkpoint` (e.g. construction-
        // time wiring not yet in place during tests), no entries
        // were partitioned for this frame, so there is nothing to
        // commit or drop.
        let _ = self.frame_watermarks.pop();
    }

    /// Called by the kernel's `JournalTr::checkpoint_revert` impl when
    /// REVM reverts the topmost frame. Entries pushed during the
    /// frame are drained and their `undo` is applied in reverse
    /// push order.
    pub fn revert_frame<Host>(&mut self, host: &mut Host) -> Result<(), RuntimeError>
    where
        Host: StorageV1,
    {
        let watermark = self.frame_watermarks.pop().unwrap_or(0);
        let to_undo: Vec<_> = self.entries.drain(watermark..).rev().collect();
        for entry in to_undo {
            entry.undo(host)?;
        }
        Ok(())
    }

    #[cfg(test)]
    pub(crate) fn entries(&self) -> &[AliasMaterialisation] {
        &self.entries
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use tezos_smart_rollup_mock::MockHost;

    fn p(s: &str) -> OwnedPath {
        OwnedPath::try_from(s.to_string()).unwrap()
    }

    fn write(host: &mut MockHost, path: &OwnedPath, bytes: &[u8]) {
        host.store_write(path, bytes, 0).unwrap();
    }

    fn read(host: &MockHost, path: &OwnedPath) -> Option<Vec<u8>> {
        match host.store_read_all(path) {
            Ok(b) => Some(b),
            Err(RuntimeError::PathNotFound) => None,
            Err(e) => panic!("unexpected read error: {e:?}"),
        }
    }

    // ── undo logic per variant ──────────────────────────────────────

    #[test]
    fn undo_evm_materialised_restores_info_and_deletes_origin() {
        let mut host = MockHost::default();
        let info_path = p("/evm/eth_accounts/0xdeadbeef/info");
        let classification_path = p("/evm/eth_accounts/0xdeadbeef/origin");
        let prev_info_bytes = b"PREV".to_vec();
        let new_info_bytes = b"NEW".to_vec();

        // Simulate the current state after ensure_alias wrote a new
        // info blob and an Origin::Alias record.
        write(&mut host, &info_path, &new_info_bytes);
        write(&mut host, &classification_path, b"\xaa");

        let entry = AliasMaterialisation::EvmMaterialised {
            info_path: info_path.clone(),
            prev_info: Some(prev_info_bytes.clone()),
            classification_path: classification_path.clone(),
        };
        entry.undo(&mut host).unwrap();

        assert_eq!(read(&host, &info_path), Some(prev_info_bytes));
        assert_eq!(read(&host, &classification_path), None);
    }

    #[test]
    fn undo_evm_materialised_tolerates_missing_classification() {
        let mut host = MockHost::default();
        let info_path = p("/evm/eth_accounts/0xdeadbeef/info");
        let classification_path = p("/evm/eth_accounts/0xdeadbeef/origin");
        let prev_info_bytes = b"PREV".to_vec();

        // The init transaction failed before set_origin was reached;
        // only the info path was mutated.
        write(&mut host, &info_path, b"NEW");

        let entry = AliasMaterialisation::EvmMaterialised {
            info_path: info_path.clone(),
            prev_info: Some(prev_info_bytes.clone()),
            classification_path,
        };
        entry.undo(&mut host).unwrap();

        // Info restored; the absent classification path delete was a
        // no-op (PathNotFound).
        assert_eq!(read(&host, &info_path), Some(prev_info_bytes));
    }

    #[test]
    fn undo_evm_materialised_deletes_info_when_previously_absent() {
        let mut host = MockHost::default();
        let info_path = p("/evm/eth_accounts/0xdeadbeef/info");
        let classification_path = p("/evm/eth_accounts/0xdeadbeef/origin");

        // The alias account is brand new: the gateway wrote a fresh
        // info blob and an Origin::Alias record. There was no prior
        // info blob to restore — undo must delete the path.
        write(&mut host, &info_path, b"NEW");
        write(&mut host, &classification_path, b"\xaa");

        let entry = AliasMaterialisation::EvmMaterialised {
            info_path: info_path.clone(),
            prev_info: None,
            classification_path: classification_path.clone(),
        };
        entry.undo(&mut host).unwrap();

        // Both paths gone — exactly the pre-write state.
        assert_eq!(read(&host, &info_path), None);
        assert_eq!(read(&host, &classification_path), None);
    }

    #[test]
    fn undo_evm_classified_deletes_only_classification() {
        let mut host = MockHost::default();
        let info_path = p("/evm/eth_accounts/0xdeadbeef/info");
        let classification_path = p("/evm/eth_accounts/0xdeadbeef/origin");
        write(&mut host, &info_path, b"INFO");
        write(&mut host, &classification_path, b"\xaa");

        let entry = AliasMaterialisation::EvmClassified {
            classification_path: classification_path.clone(),
        };
        entry.undo(&mut host).unwrap();

        // Info untouched; only classification removed.
        assert_eq!(read(&host, &info_path).as_deref(), Some(b"INFO".as_slice()));
        assert_eq!(read(&host, &classification_path), None);
    }

    // ── frame mechanism ─────────────────────────────────────────────

    #[test]
    fn commit_frame_keeps_entries() {
        let mut journal = AliasJournal::default();
        journal.push_external_checkpoint();
        journal.record(AliasMaterialisation::EvmClassified {
            classification_path: p("/a"),
        });
        journal.commit_frame();
        assert_eq!(journal.entries().len(), 1);
    }

    #[test]
    fn revert_frame_undoes_entries_pushed_in_the_frame() {
        let mut host = MockHost::default();
        let path_a = p("/x/origin");
        write(&mut host, &path_a, b"\xaa");

        let mut journal = AliasJournal::default();
        journal.push_external_checkpoint();
        journal.record(AliasMaterialisation::EvmClassified {
            classification_path: path_a.clone(),
        });
        journal.revert_frame(&mut host).unwrap();

        assert_eq!(journal.entries().len(), 0);
        assert_eq!(read(&host, &path_a), None);
    }

    #[test]
    fn nested_inner_revert_does_not_touch_outer_entries() {
        let mut host = MockHost::default();
        let outer = p("/outer/origin");
        let inner = p("/inner/origin");
        write(&mut host, &outer, b"\xaa");
        write(&mut host, &inner, b"\xbb");

        let mut journal = AliasJournal::default();
        // Outer frame
        journal.push_external_checkpoint();
        journal.record(AliasMaterialisation::EvmClassified {
            classification_path: outer.clone(),
        });
        // Inner frame
        journal.push_external_checkpoint();
        journal.record(AliasMaterialisation::EvmClassified {
            classification_path: inner.clone(),
        });
        // Inner reverts
        journal.revert_frame(&mut host).unwrap();

        // Outer entry still present; outer durable state still in place.
        assert_eq!(journal.entries().len(), 1);
        assert_eq!(read(&host, &outer).as_deref(), Some(b"\xaa".as_slice()));
        assert_eq!(read(&host, &inner), None);
    }

    #[test]
    fn nested_outer_revert_undoes_inner_committed_entries() {
        let mut host = MockHost::default();
        let outer = p("/outer/origin");
        let inner = p("/inner/origin");
        write(&mut host, &outer, b"\xaa");
        write(&mut host, &inner, b"\xbb");

        let mut journal = AliasJournal::default();
        // Outer frame
        journal.push_external_checkpoint();
        journal.record(AliasMaterialisation::EvmClassified {
            classification_path: outer.clone(),
        });
        // Inner frame commits (CRAC succeeded), its entries persist
        // for the parent's potential revert.
        journal.push_external_checkpoint();
        journal.record(AliasMaterialisation::EvmClassified {
            classification_path: inner.clone(),
        });
        journal.commit_frame();
        // Outer reverts.
        journal.revert_frame(&mut host).unwrap();

        // Both inner and outer state reverted.
        assert_eq!(journal.entries().len(), 0);
        assert_eq!(read(&host, &outer), None);
        assert_eq!(read(&host, &inner), None);
    }

    #[test]
    fn revert_order_is_reverse_of_push() {
        // Two entries on the same path: a write then a delete. The
        // undo order must be reverse-push so the delete is reversed
        // before the write, otherwise state diverges.
        //
        // We encode this as two EvmMaterialised entries targeting
        // distinct paths but verify reverse iteration by tracking
        // observable undo effects.
        let mut host = MockHost::default();
        let info = p("/x/info");
        let origin = p("/x/origin");

        // After two materialisations the durable state has new info
        // bytes and an origin record. We capture two snapshots: the
        // earlier one is the truly pre-state, the later one is the
        // intermediate state.
        write(&mut host, &info, b"FINAL");
        write(&mut host, &origin, b"\xaa");

        let mut journal = AliasJournal::default();
        journal.push_external_checkpoint();
        journal.record(AliasMaterialisation::EvmMaterialised {
            info_path: info.clone(),
            prev_info: Some(b"EARLIEST".to_vec()),
            classification_path: origin.clone(),
        });
        journal.record(AliasMaterialisation::EvmMaterialised {
            info_path: info.clone(),
            prev_info: Some(b"MIDDLE".to_vec()),
            classification_path: origin.clone(),
        });
        journal.revert_frame(&mut host).unwrap();

        // The second-pushed entry is undone first, restoring "MIDDLE".
        // Then the first-pushed entry undoes, restoring "EARLIEST".
        // Final state must be "EARLIEST".
        assert_eq!(read(&host, &info).as_deref(), Some(b"EARLIEST".as_slice()));
        assert_eq!(read(&host, &origin), None);
    }
}
