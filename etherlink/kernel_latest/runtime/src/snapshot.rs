// SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>
// SPDX-FileCopyrightText: 2026 Functori <contact@functori.com>
//
// SPDX-License-Identifier: MIT

//! Stack of savepoints over a single keyspace `root`.
//!
//! Terms used throughout:
//! - `root`: the name of the keyspace being protected, e.g.
//!   `/tez/tez_accounts`.
//! - live: the handle on `root` where reads and writes happen. The snapshot
//!   owns it, and lends it out with [`Snapshot::live`] and
//!   [`Snapshot::live_mut`].
//! - backup: a copy of the live `root` taken at some point, stored in its
//!   own keyspace `/__savepoint/<index><root>`.
//! - savepoint: taking such a backup. Backups form a stack, oldest at index
//!   0. The height is the number of backups held, and the top is the most
//!   recent one, at index height - 1.
//!
//! `savepoint` copies the live `root` into a new backup on top of the
//! stack; code then mutates the live `root` in place. `release_to(height)`
//! drops the backups above the `height` oldest, keeping the live writes;
//! `rollback` moves the top backup back over the live `root` and pops it;
//! `restore_top` copies it back and keeps it for a later restore. `commit`
//! drops every backup, keeping the live writes.
//!
//! The stack is not saved in durable storage, so a snapshot cannot outlive a
//! reboot: commit it within one kernel run, e.g. at the end of each
//! transaction.
//!
//! There is no reboot recovery, by design: no caller keeps a savepoint open
//! across a reboot, so nothing records the open savepoints nor restores
//! them on the next run. Backups a reboot leaves behind are not cleaned up
//! either; the next `savepoint` at the same index overwrites them.

use tezos_smart_rollup_keyspace::{
    KeySpace, KeySpaceLoader, KeySpaceLoaderError, Name, NameError,
};

#[derive(Debug, PartialEq, Eq, thiserror::Error)]
pub enum SnapshotError {
    /// Underlying loader failure.
    #[error("snapshot keyspace loader error: {0}")]
    Loader(#[from] KeySpaceLoaderError),
    /// A backup keyspace name was not a valid `Name` (e.g. savepoints
    /// nested deep enough to exceed the name length limit).
    #[error("invalid snapshot keyspace name: {0}")]
    InvalidName(NameError),
    /// A rollback or a restore found no backup on the stack.
    #[error("no snapshot savepoint to restore")]
    NoSavepoint,
    /// A release asked to keep more backups than the stack holds.
    #[error("cannot release snapshot to height {height}: {len} backups held")]
    ReleaseAboveHeight { height: usize, len: usize },
}

const SAVEPOINT_PREFIX: &str = "/__savepoint";

/// Backup keyspace name for `root` at stack `index`.
fn frame_name(root: &Name, index: usize) -> Result<Name, SnapshotError> {
    format!("{SAVEPOINT_PREFIX}/{index}{root}")
        .parse()
        .map_err(SnapshotError::InvalidName)
}

/// The live handle of a single `root` and a stack of its backups.
///
/// Backups are named after `root` and their index in the stack only. Owning
/// the live handle makes the snapshot the only one of `root`, as the loader
/// lends a keyspace once: nested snapshots are of distinct roots, e.g. a
/// root and its mirror.
///
/// Commit the snapshot before reverting or promoting the mirror its backups
/// were loaded through: an empty backup cannot be told apart from a missing
/// one in storage (both are an absent path), so restoring a backup dropped
/// by [`crate::safe_storage::SafeStorage::revert`] clears the live `root`.
pub struct Snapshot<KS: KeySpace> {
    /// The keyspace backed up.
    live: KS,
    /// Backup stack, oldest first: `backups[i]` is named after index `i`.
    backups: Vec<KS>,
}

impl<KS: KeySpace> Snapshot<KS> {
    /// A snapshot of the keyspace `live` is a handle of, holding no backup.
    pub fn new(live: KS) -> Self {
        Self {
            live,
            backups: Vec::new(),
        }
    }

    /// The live `root`.
    pub fn live(&self) -> &KS {
        &self.live
    }

    /// The live `root`, for the writers.
    pub fn live_mut(&mut self) -> &mut KS {
        &mut self.live
    }

    /// Number of backups held.
    pub fn len(&self) -> usize {
        self.backups.len()
    }

    /// Whether no backup is held.
    pub fn is_empty(&self) -> bool {
        self.backups.is_empty()
    }

    /// Copy the live root into a new backup on top of the stack.
    /// Overwrites any stale backup of the same name.
    ///
    /// `loader` must be the loader the live root was loaded from. The backup
    /// is named after the full name of the live root, mirror prefixes
    /// included, and loaded through `loader`: a mirroring loader keeps it
    /// inside its mirror, while another loader would put it elsewhere, e.g.
    /// outside the `/tmp` that [`crate::safe_storage::SafeStorage::revert`]
    /// drops. Nothing checks it: both loaders yield the same keyspace type.
    /// Hence it is crate-private: other crates open savepoints with
    /// [`crate::runtime_keyspaces::RuntimeKeyspaces::tez_accounts_savepoint`],
    /// which passes the loader the keyspace was loaded from.
    ///
    /// Fails `Loader(AlreadyLoaded)` if another snapshot of `root` holds
    /// the backup keyspace.
    pub(crate) fn savepoint(
        &mut self,
        loader: &mut impl KeySpaceLoader<KeySpace = KS>,
    ) -> Result<(), SnapshotError> {
        let mut backup =
            loader.load_or_create(frame_name(self.live.name(), self.backups.len())?)?;
        backup.copy_from(&self.live);
        self.backups.push(backup);
        Ok(())
    }

    /// Drop the backups above the `height` oldest, keeping the live writes.
    /// No-op if exactly `height` backups are held.
    ///
    /// Fails `ReleaseAboveHeight` if fewer than `height` backups are held:
    /// the caller's savepoints and releases are unbalanced.
    pub fn release_to(&mut self, height: usize) -> Result<(), SnapshotError> {
        let len = self.backups.len();
        if height > len {
            return Err(SnapshotError::ReleaseAboveHeight { height, len });
        }
        self.drop_above(height);
        Ok(())
    }

    /// Clear and drop the backups above the `height` oldest.
    /// Requires `height <= self.backups.len()`.
    fn drop_above(&mut self, height: usize) {
        // Keep `backups[..height]`, the oldest ones; take the rest.
        let dropped = self.backups.split_off(height);
        // Wipe each dropped backup from durable storage. The live `root` is
        // never touched, so its writes are kept.
        for mut backup in dropped {
            backup.clear();
        }
    }

    /// Move the top backup back over the live root and pop it.
    /// Fails `NoSavepoint` on an empty stack.
    pub fn rollback(&mut self) -> Result<(), SnapshotError> {
        let mut backup = self.backups.pop().ok_or(SnapshotError::NoSavepoint)?;
        self.live.move_from(&mut backup);
        Ok(())
    }

    /// Copy the top backup back over the live root, keeping it on the
    /// stack. Fails `NoSavepoint` on an empty stack.
    pub fn restore_top(&mut self) -> Result<(), SnapshotError> {
        let backup = self.backups.last().ok_or(SnapshotError::NoSavepoint)?;
        self.live.copy_from(backup);
        Ok(())
    }

    /// Drop every backup still held. The live `root` keeps every write.
    ///
    /// Nothing does it implicitly: a snapshot dropped with backups (e.g.
    /// when a caller leaves early on an error) leaves them in storage. They
    /// are harmless, as the next `savepoint` at the same index overwrites
    /// them, but they occupy durable storage until then.
    pub fn commit(&mut self) {
        self.drop_above(0)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::runtime::MockKernelHost;
    use crate::safe_storage::SafeStorage;
    use tezos_smart_rollup_keyspace::Key;

    type MockKeySpace = <MockKernelHost as KeySpaceLoader>::KeySpace;

    const ROOT_A: &str = "/tez/tez_accounts";

    fn key(k: &[u8]) -> Key {
        Key::from_bytes(k).unwrap()
    }

    /// Load the live keyspace `name`, for the snapshot to own it, as
    /// `RuntimeKeyspaces` does.
    fn live(host: &mut MockKernelHost, name: &str) -> MockKeySpace {
        host.load_or_create(name.parse().unwrap()).unwrap()
    }

    fn set(ks: &mut MockKeySpace, k: &[u8], value: &[u8]) {
        ks.set(&key(k), value).unwrap();
    }

    fn get(ks: &MockKeySpace, k: &[u8]) -> Option<Vec<u8>> {
        ks.get(&key(k))
    }

    /// Read `k` inside the keyspace `name` (e.g. a backup the snapshot no
    /// longer holds). The handle is dropped within the call.
    fn read(host: &mut MockKernelHost, name: &str, k: &[u8]) -> Option<Vec<u8>> {
        let ks = host.load_or_create(name.parse().unwrap()).unwrap();
        ks.get(&key(k))
    }

    const BACKUP_0: &str = "/__savepoint/0/tez/tez_accounts";
    const BACKUP_1: &str = "/__savepoint/1/tez/tez_accounts";

    #[test]
    fn frame_name_keys_by_index() {
        let root: Name = ROOT_A.parse().unwrap();
        assert_eq!(frame_name(&root, 0).unwrap().as_ref(), BACKUP_0);
        assert_eq!(frame_name(&root, 1).unwrap().as_ref(), BACKUP_1);
    }

    #[test]
    fn frame_name_fits_under_nested_mirrors() {
        // The batch snapshot's root is the accounts of a mirror of the block
        // mirror, and its backups are loaded through that same mirror.
        let mut host = MockKernelHost::default();
        let mut block = SafeStorage {
            host: &mut host,
            world_states: vec![],
        };
        let mut batch = SafeStorage {
            host: &mut block,
            world_states: vec![],
        };
        let mut snapshot =
            Snapshot::new(batch.load_or_create(ROOT_A.parse().unwrap()).unwrap());
        assert_eq!(snapshot.live().name().as_ref(), "/tmp/tmp/tez/tez_accounts");
        // Far beyond any realistic nesting of cross-runtime calls.
        for _ in 0..1000 {
            snapshot.savepoint(&mut batch).unwrap();
        }
        assert_eq!(snapshot.len(), 1000);
        snapshot.commit();
    }

    #[test]
    fn savepoint_copies_live_root() {
        let mut host = MockKernelHost::default();
        let mut snapshot = Snapshot::new(live(&mut host, ROOT_A));
        set(snapshot.live_mut(), b"/balance", b"initial");

        snapshot.savepoint(&mut host).unwrap();
        set(snapshot.live_mut(), b"/balance", b"updated");

        assert_eq!(snapshot.len(), 1);
        assert_eq!(get(snapshot.live(), b"/balance"), Some(b"updated".to_vec()));
        assert_eq!(
            get(&snapshot.backups[0], b"/balance"),
            Some(b"initial".to_vec())
        );
    }

    #[test]
    fn release_to_keeps_live_writes_and_drops_backups() {
        let mut host = MockKernelHost::default();
        let mut snapshot = Snapshot::new(live(&mut host, ROOT_A));
        set(snapshot.live_mut(), b"/balance", b"v0");

        snapshot.savepoint(&mut host).unwrap();
        set(snapshot.live_mut(), b"/balance", b"v1");
        snapshot.savepoint(&mut host).unwrap();
        set(snapshot.live_mut(), b"/balance", b"v2");

        snapshot.release_to(1).unwrap();
        assert_eq!(snapshot.len(), 1);
        assert_eq!(get(snapshot.live(), b"/balance"), Some(b"v2".to_vec()));
        assert_eq!(get(&snapshot.backups[0], b"/balance"), Some(b"v0".to_vec()));
        drop(snapshot);
        assert_eq!(read(&mut host, BACKUP_1, b"/balance"), None);
    }

    #[test]
    fn release_to_above_len_fails() {
        let mut host = MockKernelHost::default();
        let mut snapshot = Snapshot::new(live(&mut host, ROOT_A));
        assert_eq!(
            snapshot.release_to(3),
            Err(SnapshotError::ReleaseAboveHeight { height: 3, len: 0 })
        );
        assert!(snapshot.is_empty());
        snapshot.savepoint(&mut host).unwrap();
        snapshot.release_to(1).unwrap();
        assert_eq!(
            snapshot.release_to(2),
            Err(SnapshotError::ReleaseAboveHeight { height: 2, len: 1 })
        );
        assert_eq!(snapshot.len(), 1);
    }

    #[test]
    fn rollback_restores_top_and_pops_it() {
        let mut host = MockKernelHost::default();
        let mut snapshot = Snapshot::new(live(&mut host, ROOT_A));
        set(snapshot.live_mut(), b"/balance", b"v0");

        snapshot.savepoint(&mut host).unwrap();
        set(snapshot.live_mut(), b"/balance", b"v1");
        snapshot.savepoint(&mut host).unwrap();
        set(snapshot.live_mut(), b"/balance", b"v2");
        set(snapshot.live_mut(), b"/new", b"value");

        snapshot.rollback().unwrap();
        assert_eq!(snapshot.len(), 1);
        assert_eq!(get(snapshot.live(), b"/balance"), Some(b"v1".to_vec()));
        assert_eq!(get(snapshot.live(), b"/new"), None);

        snapshot.rollback().unwrap();
        assert!(snapshot.is_empty());
        assert_eq!(get(snapshot.live(), b"/balance"), Some(b"v0".to_vec()));
        assert_eq!(read(&mut host, BACKUP_0, b"/balance"), None);
        assert_eq!(read(&mut host, BACKUP_1, b"/balance"), None);
    }

    #[test]
    fn rollback_clears_root_empty_at_savepoint() {
        let mut host = MockKernelHost::default();
        let mut snapshot = Snapshot::new(live(&mut host, ROOT_A));

        snapshot.savepoint(&mut host).unwrap();
        set(snapshot.live_mut(), b"/balance", b"value");
        snapshot.rollback().unwrap();

        assert_eq!(get(snapshot.live(), b"/balance"), None);
    }

    #[test]
    fn rollback_and_restore_on_empty_stack_fail() {
        let mut host = MockKernelHost::default();
        let mut snapshot = Snapshot::new(live(&mut host, ROOT_A));
        set(snapshot.live_mut(), b"/balance", b"value");

        assert_eq!(snapshot.rollback(), Err(SnapshotError::NoSavepoint));
        assert_eq!(snapshot.restore_top(), Err(SnapshotError::NoSavepoint));
        assert_eq!(get(snapshot.live(), b"/balance"), Some(b"value".to_vec()));
    }

    #[test]
    fn restore_top_keeps_backup_for_a_later_restore() {
        let mut host = MockKernelHost::default();
        let mut snapshot = Snapshot::new(live(&mut host, ROOT_A));
        set(snapshot.live_mut(), b"/balance", b"v0");

        snapshot.savepoint(&mut host).unwrap();
        set(snapshot.live_mut(), b"/balance", b"v1");
        snapshot.restore_top().unwrap();
        assert_eq!(snapshot.len(), 1);
        assert_eq!(get(snapshot.live(), b"/balance"), Some(b"v0".to_vec()));

        set(snapshot.live_mut(), b"/balance", b"v2");
        snapshot.rollback().unwrap();
        assert_eq!(get(snapshot.live(), b"/balance"), Some(b"v0".to_vec()));
    }

    #[test]
    fn savepoint_after_release_overwrites_stale_backup() {
        let mut host = MockKernelHost::default();
        let mut snapshot = Snapshot::new(live(&mut host, ROOT_A));
        set(snapshot.live_mut(), b"/balance", b"v0");

        snapshot.savepoint(&mut host).unwrap();
        snapshot.release_to(0).unwrap();
        set(snapshot.live_mut(), b"/balance", b"v1");
        snapshot.savepoint(&mut host).unwrap();
        set(snapshot.live_mut(), b"/balance", b"v2");
        snapshot.rollback().unwrap();

        assert_eq!(get(snapshot.live(), b"/balance"), Some(b"v1".to_vec()));
    }

    #[test]
    fn commit_keeps_live_writes_and_drops_backups() {
        let mut host = MockKernelHost::default();
        let mut snapshot = Snapshot::new(live(&mut host, ROOT_A));
        set(snapshot.live_mut(), b"/balance", b"v0");

        snapshot.savepoint(&mut host).unwrap();
        snapshot.savepoint(&mut host).unwrap();
        set(snapshot.live_mut(), b"/balance", b"v1");
        snapshot.commit();

        assert_eq!(get(snapshot.live(), b"/balance"), Some(b"v1".to_vec()));
        assert_eq!(read(&mut host, BACKUP_0, b"/balance"), None);
        assert_eq!(read(&mut host, BACKUP_1, b"/balance"), None);
    }
}
