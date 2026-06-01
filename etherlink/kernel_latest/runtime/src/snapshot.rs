// SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>
//
// SPDX-License-Identifier: MIT

//! KeySpace-native transactional snapshots.
//!
//! This is the [`KeySpace`]-based replacement for the `/tmp`-redirection
//! scheme implemented by [`crate::safe_storage::SafeStorage`]. Instead of
//! redirecting every durable-storage access into `/tmp` and promoting the
//! working copy back on success, block execution writes **directly** to the
//! live safe-root subtrees, and a sibling backup keyspace under `/tmp` holds
//! the pre-block snapshot used to roll back on failure:
//!
//! - [`Snapshot::start`]  — copy each live safe root into its `/tmp` backup.
//! - [`Snapshot::commit`] — discard the backups (the mutated live roots are
//!   the committed state).
//! - [`Snapshot::revert`] — restore each live root from its backup.
//!
//! Across reboots a block-in-progress is resumed via [`Snapshot::resume`],
//! which re-attaches to the backups left in place by the previous reboot
//! without taking a fresh snapshot. The live roots already carry the partial
//! work accumulated by previous reboots, so they must not be re-snapshotted.
//!
//! Empty subtrees need no special handling: [`KeySpace::copy_from`] /
//! [`KeySpace::move_from`] treat a missing source as "clear the destination",
//! which is exactly the desired behaviour for a safe root that does not yet
//! exist in storage (e.g. at genesis).

use tezos_smart_rollup_host::path::Path;
use tezos_smart_rollup_keyspace::{KeySpace, KeySpaceLoader, KeySpaceLoaderError, Name};

/// Build a keyspace [`Name`] from a durable-storage path.
///
/// Safe-root paths (e.g. `/evm/world_state`) are valid UTF-8 irmin paths, and
/// therefore valid keyspace names. This is the bridge used while consumers
/// still address storage by [`Path`] rather than by [`Key`](tezos_smart_rollup_keyspace::Key).
pub fn name_from_path(path: &impl Path) -> Name {
    core::str::from_utf8(path.as_bytes())
        .expect("a safe-root path is valid UTF-8")
        .parse()
        .expect("a safe-root path is a valid keyspace name")
}

/// Prefix under which working backups of the safe roots are stored.
///
/// A safe root `/<root>` is backed up to `/tmp/<root>`; the `/tmp` subtree is
/// scratch space that never participates in the committed state hash.
const BACKUP_PREFIX: &str = "/tmp";

/// Build the backup [`Name`] for a safe root.
///
/// `root` is a validated [`Name`] starting with `/` (e.g. `/evm/world_state`),
/// so prefixing it with `/tmp` yields another valid name (`/tmp/evm/world_state`).
fn backup_name(root: &Name) -> Name {
    format!("{BACKUP_PREFIX}{root}")
        .parse()
        .expect("a `/tmp`-prefixed safe-root name is a valid keyspace name")
}

/// A single safe root and its pre-block backup.
struct RootSnapshot<L: KeySpaceLoader> {
    /// The live safe-root keyspace (e.g. `/evm/world_state`), mutated in place
    /// by block execution.
    live: L::KeySpace,
    /// The pre-block backup (e.g. `/tmp/evm/world_state`) used to roll back.
    backup: L::KeySpace,
}

/// A transactional snapshot of a set of safe roots, providing atomic
/// commit / revert semantics for a block.
pub struct Snapshot<L: KeySpaceLoader> {
    roots: Vec<RootSnapshot<L>>,
}

impl<L: KeySpaceLoader> Snapshot<L> {
    /// Take a fresh snapshot of every safe `root`, copying each live root into
    /// its `/tmp` backup. Use this when starting a brand-new block.
    ///
    /// Any stale backup left behind by an interrupted run is overwritten: the
    /// copy replaces the backup wholesale (and clears it when the live root is
    /// empty).
    pub fn start(loader: &mut L, roots: &[Name]) -> Result<Self, KeySpaceLoaderError> {
        let mut snapshots = Vec::with_capacity(roots.len());
        for root in roots {
            let live = loader.load_or_create(root.clone())?;
            let mut backup = loader.load_or_create(backup_name(root))?;
            backup.copy_from(&live);
            snapshots.push(RootSnapshot { live, backup });
        }
        Ok(Self { roots: snapshots })
    }

    /// Re-attach to the backups of an in-progress block left in place by a
    /// previous reboot, **without** taking a new snapshot. The live roots
    /// already hold the partial work of the block being resumed.
    pub fn resume(loader: &mut L, roots: &[Name]) -> Result<Self, KeySpaceLoaderError> {
        let mut snapshots = Vec::with_capacity(roots.len());
        for root in roots {
            let live = loader.load_or_create(root.clone())?;
            let backup = loader.load_or_create(backup_name(root))?;
            snapshots.push(RootSnapshot { live, backup });
        }
        Ok(Self { roots: snapshots })
    }

    /// Commit the block: discard every backup. The live roots, mutated in
    /// place during execution, are the committed state.
    pub fn commit(mut self) {
        for root in &mut self.roots {
            root.backup.clear();
        }
    }

    /// Revert the block: restore every live root from its backup, discarding
    /// all mutations made during execution.
    pub fn revert(mut self) {
        for root in &mut self.roots {
            root.live.move_from(&mut root.backup);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::runtime::MockKernelHost;
    use tezos_smart_rollup_host::path::RefPath;
    use tezos_smart_rollup_host::storage::StorageV1;

    const ROOT_A: RefPath = RefPath::assert_from(b"/evm/world_state");
    const ROOT_B: RefPath = RefPath::assert_from(b"/tez/tez_accounts");

    fn roots() -> Vec<Name> {
        vec![
            "/evm/world_state".parse().unwrap(),
            "/tez/tez_accounts".parse().unwrap(),
        ]
    }

    fn write(host: &mut MockKernelHost, path: &RefPath, suffix: &[u8], value: &[u8]) {
        let full =
            tezos_smart_rollup_host::path::concat(path, &RefPath::assert_from(suffix))
                .unwrap();
        host.store_write_all(&full, value).unwrap();
    }

    fn read(host: &MockKernelHost, path: &RefPath, suffix: &[u8]) -> Option<Vec<u8>> {
        let full =
            tezos_smart_rollup_host::path::concat(path, &RefPath::assert_from(suffix))
                .unwrap();
        host.store_read_all(&full).ok()
    }

    #[test]
    fn backup_name_prefixes_tmp() {
        let root: Name = "/evm/world_state".parse().unwrap();
        assert_eq!(backup_name(&root).as_ref(), "/tmp/evm/world_state");
    }

    #[test]
    fn commit_keeps_live_writes() {
        let mut host = MockKernelHost::default();
        write(&mut host, &ROOT_A, b"/balance", b"initial");

        let snapshot = Snapshot::start(&mut host, &roots()).unwrap();

        // Mutate the live root directly, as block execution would.
        write(&mut host, &ROOT_A, b"/balance", b"updated");
        write(&mut host, &ROOT_A, b"/new", b"value");

        snapshot.commit();

        assert_eq!(read(&host, &ROOT_A, b"/balance"), Some(b"updated".to_vec()));
        assert_eq!(read(&host, &ROOT_A, b"/new"), Some(b"value".to_vec()));
        // Backup discarded.
        let backup = RefPath::assert_from(b"/tmp/evm/world_state");
        assert_eq!(read(&host, &backup, b"/balance"), None);
    }

    #[test]
    fn revert_restores_pre_block_state() {
        let mut host = MockKernelHost::default();
        write(&mut host, &ROOT_A, b"/balance", b"initial");
        write(&mut host, &ROOT_B, b"/account", b"alice");

        let snapshot = Snapshot::start(&mut host, &roots()).unwrap();

        // Mutate both live roots.
        write(&mut host, &ROOT_A, b"/balance", b"updated");
        write(&mut host, &ROOT_A, b"/new", b"value");
        write(&mut host, &ROOT_B, b"/account", b"bob");

        snapshot.revert();

        // Everything restored to the pre-block snapshot.
        assert_eq!(read(&host, &ROOT_A, b"/balance"), Some(b"initial".to_vec()));
        assert_eq!(read(&host, &ROOT_A, b"/new"), None);
        assert_eq!(read(&host, &ROOT_B, b"/account"), Some(b"alice".to_vec()));
    }

    #[test]
    fn revert_clears_root_that_started_empty() {
        let mut host = MockKernelHost::default();
        // ROOT_A starts empty (no writes before the snapshot).
        let snapshot = Snapshot::start(&mut host, &roots()).unwrap();

        write(&mut host, &ROOT_A, b"/created", b"during-block");

        snapshot.revert();

        // A root that did not exist before the block must be empty again.
        assert_eq!(read(&host, &ROOT_A, b"/created"), None);
    }

    #[test]
    fn resume_then_revert_uses_existing_backup() {
        let mut host = MockKernelHost::default();
        write(&mut host, &ROOT_A, b"/balance", b"initial");

        // First reboot: take a snapshot and accumulate partial work, then
        // drop the snapshot without committing (simulating a reboot).
        {
            let snapshot = Snapshot::start(&mut host, &roots()).unwrap();
            write(&mut host, &ROOT_A, b"/balance", b"partial");
            drop(snapshot);
        }

        // The backup from the first reboot must still hold the original value.
        let backup = RefPath::assert_from(b"/tmp/evm/world_state");
        assert_eq!(read(&host, &backup, b"/balance"), Some(b"initial".to_vec()));

        // Second reboot: resume (no fresh snapshot), do more work, then fail.
        {
            let snapshot = Snapshot::resume(&mut host, &roots()).unwrap();
            write(&mut host, &ROOT_A, b"/balance", b"more-partial");
            snapshot.revert();
        }

        // Revert must restore the original pre-block state, not the partial
        // work from either reboot.
        assert_eq!(read(&host, &ROOT_A, b"/balance"), Some(b"initial".to_vec()));
    }

    #[test]
    fn resume_then_commit_keeps_accumulated_work() {
        let mut host = MockKernelHost::default();
        write(&mut host, &ROOT_A, b"/balance", b"initial");

        {
            let snapshot = Snapshot::start(&mut host, &roots()).unwrap();
            write(&mut host, &ROOT_A, b"/balance", b"reboot1");
            drop(snapshot);
        }
        {
            let snapshot = Snapshot::resume(&mut host, &roots()).unwrap();
            write(&mut host, &ROOT_A, b"/balance", b"reboot2");
            snapshot.commit();
        }

        assert_eq!(read(&host, &ROOT_A, b"/balance"), Some(b"reboot2".to_vec()));
    }

    #[test]
    fn start_overwrites_stale_backup() {
        let mut host = MockKernelHost::default();
        // Pre-seed a stale backup from a hypothetical crashed run.
        let backup = RefPath::assert_from(b"/tmp/evm/world_state");
        write(&mut host, &backup, b"/stale", b"garbage");
        write(&mut host, &ROOT_A, b"/balance", b"initial");

        let snapshot = Snapshot::start(&mut host, &roots()).unwrap();
        // The stale backup entry must be gone after re-snapshotting.
        assert_eq!(read(&host, &backup, b"/stale"), None);
        assert_eq!(read(&host, &backup, b"/balance"), Some(b"initial".to_vec()));

        write(&mut host, &ROOT_A, b"/balance", b"updated");
        snapshot.revert();
        assert_eq!(read(&host, &ROOT_A, b"/balance"), Some(b"initial".to_vec()));
    }
}
