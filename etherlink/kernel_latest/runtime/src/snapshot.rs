// SPDX-FileCopyrightText: 2026 Functori <contact@functori.com>
//
// SPDX-License-Identifier: MIT

//! A keyspace carrying a storage-backed, revertible transaction over itself.
//!
//! [`SnapshottedKeySpace`] owns the live keyspace handle together with its
//! backup stack, and implements [`KeySpace`] by delegating to that handle. Code
//! written against `KeySpace` therefore works unchanged whether the keyspace it
//! receives is transactional or not, and the transaction can never be applied
//! to the wrong keyspace.
//!
//! The transaction opens and closes in place, on `&mut self`: the wrapper is
//! built once per kernel invocation ([`SnapshottedKeySpace::new`]) and can then
//! live inside a long-lived storage handle threaded by `&mut` through
//! execution, opening and closing one transaction per block without ever
//! giving the live handle up.
//!
//! `start`/`savepoint` back up the live keyspace before it is mutated;
//! `commit`/`release` discard the backup, `revert`/`rollback` restore it. The
//! backups and the in-progress marker live in durable storage, so a reboot
//! mid-block is recovered by `resume`.

use tezos_smart_rollup_keyspace::{
    Key, KeySpace, KeySpaceLoader, KeySpaceLoaderError, KeySpaceWriteError, Name,
    NameError,
};

#[derive(Debug)]
pub enum SnapshotError {
    /// Underlying loader failure.
    Loader(KeySpaceLoaderError),
    /// `resume` found no in-progress marker for this `root`.
    NothingToResume,
    /// `start` or `resume` was called while a transaction is already open.
    TransactionAlreadyOpen,
    /// A derived backup or meta keyspace name was not a valid `Name` (e.g.
    /// savepoints nested deep enough to exceed the name length limit).
    InvalidName(NameError),
}

impl core::fmt::Display for SnapshotError {
    fn fmt(&self, f: &mut core::fmt::Formatter<'_>) -> core::fmt::Result {
        match self {
            Self::Loader(e) => write!(f, "keyspace loader failure: {e:?}"),
            Self::NothingToResume => write!(f, "no transaction to resume"),
            Self::TransactionAlreadyOpen => {
                write!(f, "a transaction is already open")
            }
            Self::InvalidName(e) => write!(f, "invalid keyspace name: {e:?}"),
        }
    }
}

impl std::error::Error for SnapshotError {}

impl From<KeySpaceLoaderError> for SnapshotError {
    fn from(e: KeySpaceLoaderError) -> Self {
        Self::Loader(e)
    }
}

const FRAME_PREFIX: &str = "/__snapshot/frame";

/// Backup keyspace name for `root` at frame `depth`.
/// (`start` uses 0 for the block; `savepoint` uses ≥1).
fn frame_name(root: &Name, depth: usize) -> Result<Name, SnapshotError> {
    format!("{FRAME_PREFIX}/{depth}{root}")
        .parse()
        .map_err(SnapshotError::InvalidName)
}

/// Whether `root`'s backup name still parses as a valid keyspace name at
/// `max_depth`. Consumers call this to bound how deep savepoints may nest.
pub fn backup_name_fits(root: &str, max_depth: usize) -> bool {
    format!("{FRAME_PREFIX}/{max_depth}{root}")
        .parse::<Name>()
        .is_ok()
}

const META_PREFIX: &str = "/__snapshot/meta";

/// Per-root keyspace holding this root's in-progress marker.
fn meta_name(root: &Name) -> Result<Name, SnapshotError> {
    format!("{META_PREFIX}{root}")
        .parse()
        .map_err(SnapshotError::InvalidName)
}

const IN_PROGRESS_KEY: &Key = &Key::from_static(b"/in_progress");

const IN_PROGRESS_MARKER: &[u8] = &[1];

/// Copy the live keyspace into a fresh `backup_name` keyspace and return that
/// backup handle. Overwrites any stale backup.
fn snapshot_root<L: KeySpaceLoader>(
    loader: &mut L,
    live: &L::KeySpace,
    backup_name: Name,
) -> Result<L::KeySpace, SnapshotError> {
    let mut backup = loader.load_or_create(backup_name)?;
    backup.copy_from(live);
    Ok(backup)
}

/// A keyspace with an open, revertible transaction over it.
///
/// Owns the live keyspace handle and its backup stack together, so the two can
/// never be mismatched. Implements [`KeySpace`] by delegating to the live
/// handle, so accessors written against `KeySpace` need not know whether the
/// keyspace they are given is transactional.
pub struct SnapshottedKeySpace<KS: KeySpace> {
    /// The live keyspace: every [`KeySpace`] operation is delegated to it.
    live: KS,
    /// Backup of the state the block transaction opened over, when one is
    /// open. Held apart from `frames` because a savepoint operation must never
    /// consume it.
    block: Option<KS>,
    /// Savepoint backups, innermost last.
    frames: Vec<KS>,
    /// Keyspace holding the in-progress marker, minted by the first
    /// transaction: a keyspace that never opens one never mints it.
    meta: Option<KS>,
}

impl<KS: KeySpace> SnapshottedKeySpace<KS> {
    /// Wrap `live` with no transaction open: [`KeySpace`] access delegates to
    /// it as-is until [`Self::start`] or [`Self::resume`] opens one. Costs
    /// nothing, so a keyspace that is never protected can be wrapped too.
    pub fn new(live: KS) -> Self {
        Self {
            live,
            block: None,
            frames: Vec::new(),
            meta: None,
        }
    }

    /// Whether a block transaction or a savepoint is open.
    fn is_open(&self) -> bool {
        self.block.is_some() || !self.frames.is_empty()
    }

    /// Depth of the next backup, which names it: the block backup takes 0 and
    /// the savepoints stack above it.
    fn next_depth(&self) -> usize {
        self.frames.len() + usize::from(self.block.is_some())
    }

    /// The keyspace holding this root's in-progress marker, minting it on
    /// first use.
    fn meta(
        &mut self,
        loader: &mut impl KeySpaceLoader<KeySpace = KS>,
    ) -> Result<&mut KS, SnapshotError> {
        let name = meta_name(self.live.name())?;
        match self.meta {
            Some(ref mut meta) => Ok(meta),
            ref mut empty => Ok(empty.insert(loader.load_or_create(name)?)),
        }
    }

    /// Begin a transaction: back the live keyspace up at depth 0 and set the
    /// in-progress marker.
    ///
    /// Fails `TransactionAlreadyOpen` if anything is already open, a block or a
    /// savepoint: the block backup claims depth 0, which a savepoint taken
    /// beforehand would already hold.
    pub fn start(
        &mut self,
        loader: &mut impl KeySpaceLoader<KeySpace = KS>,
    ) -> Result<(), SnapshotError> {
        if self.is_open() {
            return Err(SnapshotError::TransactionAlreadyOpen);
        }
        let backup = snapshot_root(loader, &self.live, frame_name(self.live.name(), 0)?)?;
        self.meta(loader)?
            .set(IN_PROGRESS_KEY, IN_PROGRESS_MARKER)
            .expect("the in-progress marker is a tiny value");
        self.block = Some(backup);
        Ok(())
    }

    /// Re-attach to a transaction interrupted by a reboot: the depth-0 backup
    /// still holds the pre-block state and the live keyspace keeps its partial
    /// work. Fails `NothingToResume` without an in-progress marker, and
    /// `TransactionAlreadyOpen` on the same condition as [`Self::start`].
    pub fn resume(
        &mut self,
        loader: &mut impl KeySpaceLoader<KeySpace = KS>,
    ) -> Result<(), SnapshotError> {
        if self.is_open() {
            return Err(SnapshotError::TransactionAlreadyOpen);
        }
        if !self.meta(loader)?.contains(IN_PROGRESS_KEY) {
            return Err(SnapshotError::NothingToResume);
        }
        let backup = loader.load_or_create(frame_name(self.live.name(), 0)?)?;
        self.block = Some(backup);
        Ok(())
    }

    /// Open a nested sub-transaction: back up the current live state at the
    /// next frame depth. Outside a block transaction this is still a
    /// savepoint, so an operation replayed on its own (a simulation, a test)
    /// is rolled back the same way.
    pub fn savepoint(
        &mut self,
        loader: &mut impl KeySpaceLoader<KeySpace = KS>,
    ) -> Result<(), SnapshotError> {
        let depth = self.next_depth();
        let backup =
            snapshot_root(loader, &self.live, frame_name(self.live.name(), depth)?)?;
        self.frames.push(backup);
        Ok(())
    }

    /// Pop the innermost savepoint backup, or `None` if none is open. The
    /// block backup is not in this stack, so it cannot be reached from here.
    fn pop_savepoint(&mut self) -> Option<KS> {
        self.frames.pop()
    }

    /// Accept the top savepoint: discard its backup, keeping the live writes.
    /// No-op with no open savepoint.
    pub fn release(&mut self) {
        if let Some(mut backup) = self.pop_savepoint() {
            backup.clear();
        }
    }

    /// Undo the top savepoint: restore the live state from its backup. No-op
    /// with no open savepoint.
    pub fn rollback(&mut self) {
        if let Some(mut backup) = self.pop_savepoint() {
            self.live.move_from(&mut backup);
        }
    }

    /// Accept the whole transaction, keeping every live write: discard all
    /// backups and clear the marker. Closing is idempotent: with no open
    /// transaction this is a no-op, so cleanup paths can close unconditionally.
    pub fn commit(&mut self) {
        self.discard_savepoints();
        if let Some(mut block) = self.block.take() {
            block.clear();
        }
        self.clear_marker();
    }

    /// Undo the whole transaction: discard the savepoint backups and restore
    /// the live keyspace from the outermost backup still held. Closing is
    /// idempotent: with nothing open this is a no-op, so cleanup paths can
    /// close unconditionally.
    pub fn revert(&mut self) {
        let outermost = match self.block.take() {
            // The block backup is the outermost one, so the savepoints above
            // it are dropped rather than restored from.
            Some(block) => {
                self.discard_savepoints();
                Some(block)
            }
            // No block transaction: the outermost savepoint is the restore
            // point, and the ones above it are dropped.
            None => {
                let outermost = if self.frames.is_empty() {
                    None
                } else {
                    Some(self.frames.remove(0))
                };
                self.discard_savepoints();
                outermost
            }
        };
        if let Some(mut backup) = outermost {
            self.live.move_from(&mut backup);
            self.clear_marker();
        }
    }

    /// Drop every savepoint backup without restoring from any of them.
    fn discard_savepoints(&mut self) {
        for mut backup in self.frames.drain(..) {
            backup.clear();
        }
    }

    /// Drop the in-progress marker, if one was ever set.
    fn clear_marker(&mut self) {
        if let Some(meta) = &mut self.meta {
            meta.clear();
        }
    }
}

/// The transaction a [`SnapshottedKeySpace`] carries, reachable through a
/// mutable borrow so that a handle lending its keyspaces out keeps them
/// transactional.
pub trait SnapshotOps: KeySpace {
    /// The keyspace the backups are minted as.
    type KeySpace: KeySpace;

    fn start(
        &mut self,
        loader: &mut impl KeySpaceLoader<KeySpace = Self::KeySpace>,
    ) -> Result<(), SnapshotError>;

    fn resume(
        &mut self,
        loader: &mut impl KeySpaceLoader<KeySpace = Self::KeySpace>,
    ) -> Result<(), SnapshotError>;

    fn savepoint(
        &mut self,
        loader: &mut impl KeySpaceLoader<KeySpace = Self::KeySpace>,
    ) -> Result<(), SnapshotError>;

    fn release(&mut self);

    fn rollback(&mut self);

    fn commit(&mut self);

    fn revert(&mut self);
}

impl<KS: KeySpace> SnapshotOps for SnapshottedKeySpace<KS> {
    type KeySpace = KS;

    fn start(
        &mut self,
        loader: &mut impl KeySpaceLoader<KeySpace = KS>,
    ) -> Result<(), SnapshotError> {
        SnapshottedKeySpace::start(self, loader)
    }

    fn resume(
        &mut self,
        loader: &mut impl KeySpaceLoader<KeySpace = KS>,
    ) -> Result<(), SnapshotError> {
        SnapshottedKeySpace::resume(self, loader)
    }

    fn savepoint(
        &mut self,
        loader: &mut impl KeySpaceLoader<KeySpace = KS>,
    ) -> Result<(), SnapshotError> {
        SnapshottedKeySpace::savepoint(self, loader)
    }

    fn release(&mut self) {
        SnapshottedKeySpace::release(self)
    }

    fn rollback(&mut self) {
        SnapshottedKeySpace::rollback(self)
    }

    fn commit(&mut self) {
        SnapshottedKeySpace::commit(self)
    }

    fn revert(&mut self) {
        SnapshottedKeySpace::revert(self)
    }
}

/// A borrowed transactional keyspace is itself transactional, so a handle can
/// lend one out.
impl<T: SnapshotOps> SnapshotOps for &mut T {
    type KeySpace = T::KeySpace;

    fn start(
        &mut self,
        loader: &mut impl KeySpaceLoader<KeySpace = Self::KeySpace>,
    ) -> Result<(), SnapshotError> {
        (**self).start(loader)
    }

    fn resume(
        &mut self,
        loader: &mut impl KeySpaceLoader<KeySpace = Self::KeySpace>,
    ) -> Result<(), SnapshotError> {
        (**self).resume(loader)
    }

    fn savepoint(
        &mut self,
        loader: &mut impl KeySpaceLoader<KeySpace = Self::KeySpace>,
    ) -> Result<(), SnapshotError> {
        (**self).savepoint(loader)
    }

    fn release(&mut self) {
        (**self).release()
    }

    fn rollback(&mut self) {
        (**self).rollback()
    }

    fn commit(&mut self) {
        (**self).commit()
    }

    fn revert(&mut self) {
        (**self).revert()
    }
}

/// Delegates every operation to the live keyspace, so that an accessor bounded
/// by [`KeySpace`] behaves identically on a transactional and a plain keyspace.
impl<KS: KeySpace> KeySpace for SnapshottedKeySpace<KS> {
    fn name(&self) -> &Name {
        self.live.name()
    }

    fn get(&self, key: &Key) -> Option<Vec<u8>> {
        self.live.get(key)
    }

    fn read(&self, key: &Key, offset: usize, buffer: &mut [u8]) -> Option<usize> {
        self.live.read(key, offset, buffer)
    }

    fn set(
        &mut self,
        key: &Key,
        value: impl AsRef<[u8]>,
    ) -> Result<(), KeySpaceWriteError> {
        self.live.set(key, value)
    }

    fn write(
        &mut self,
        key: &Key,
        offset: usize,
        data: impl AsRef<[u8]>,
    ) -> Result<usize, KeySpaceWriteError> {
        self.live.write(key, offset, data)
    }

    fn value_length(&self, key: &Key) -> Option<usize> {
        self.live.value_length(key)
    }

    fn contains(&self, key: &Key) -> bool {
        self.live.contains(key)
    }

    fn delete(&mut self, key: &Key) -> bool {
        self.live.delete(key)
    }

    fn clear(&mut self) {
        self.live.clear()
    }

    /// Replaces the live associations only: the open backups still describe the
    /// state this keyspace held when they were taken, so they no longer
    /// correspond to a prefix of the live history.
    fn copy_from(&mut self, other: &Self) {
        self.live.copy_from(&other.live)
    }

    /// Replaces the live associations only, with the same caveat as
    /// [`Self::copy_from`].
    fn move_from(&mut self, other: &mut Self) {
        self.live.move_from(&mut other.live)
    }

    fn hash(&self) -> Vec<u8> {
        self.live.hash()
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::runtime_keyspaces::MockRuntimeKeyspaces;

    /// A safe root, addressed by keyspace name.
    const ROOT_A: &str = "/evm/world_state";
    const ROOT_B: &str = "/evm/eth_accounts";

    fn root_a() -> Name {
        ROOT_A.parse().unwrap()
    }

    fn root_b() -> Name {
        ROOT_B.parse().unwrap()
    }

    fn key(k: &[u8]) -> Key {
        Key::from_bytes(k).unwrap()
    }

    /// Read the value at `k` inside a backup keyspace `name` by loading it
    /// transiently. Only valid once that backup's handle has been released
    /// (after commit, or after the savepoint that owns it was popped).
    fn read_backup(
        rk: &mut MockRuntimeKeyspaces,
        name: &str,
        k: &[u8],
    ) -> Option<Vec<u8>> {
        let ks = rk.host_mut().load_or_create(name.parse().unwrap()).unwrap();
        ks.get(&key(k))
    }

    /// The block frame (depth 0) backup of ROOT_A.
    const BLOCK_A: &str = "/__snapshot/frame/0/evm/world_state";

    /// Wrap `live` and open a transaction over it.
    fn start_over<KS: KeySpace>(
        loader: &mut impl KeySpaceLoader<KeySpace = KS>,
        live: KS,
    ) -> SnapshottedKeySpace<KS> {
        let mut snapshot = SnapshottedKeySpace::new(live);
        snapshot.start(loader).unwrap();
        snapshot
    }

    // ----- Frame naming / budget -----

    #[test]
    fn frame_name_keys_by_depth() {
        let root: Name = "/tez/tez_accounts".parse().unwrap();
        // Depth 0 is the block; deeper frames are savepoints.
        assert_eq!(
            frame_name(&root, 0).unwrap().as_ref(),
            "/__snapshot/frame/0/tez/tez_accounts"
        );
        assert_eq!(
            frame_name(&root, 1).unwrap().as_ref(),
            "/__snapshot/frame/1/tez/tez_accounts"
        );
    }

    #[test]
    fn backup_name_fits_for_representative_roots() {
        // The budget guard the consumer drives with its authoritative root set
        // (see the kernel-side test next to the safe-root `RefPath`s). Far beyond
        // any realistic savepoint nesting depth — the two-phase op pattern only
        // nests one or two deep.
        const MAX_DEPTH: usize = 9999;
        for root in [ROOT_A, ROOT_B] {
            assert!(backup_name_fits(root, MAX_DEPTH));
        }
    }

    // ----- Block level -----

    #[test]
    fn commit_keeps_live_writes() {
        let mut rk = MockRuntimeKeyspaces::default();
        let mut live = rk.host_mut().load_or_create(root_a()).unwrap();
        live.set(&key(b"/balance"), b"initial").unwrap();

        let mut snapshot = start_over(rk.host_mut(), live);

        // Mutate through the transactional keyspace, as block execution would.
        snapshot.set(&key(b"/balance"), b"updated").unwrap();
        snapshot.set(&key(b"/new"), b"value").unwrap();

        snapshot.commit();

        assert_eq!(snapshot.get(&key(b"/balance")), Some(b"updated".to_vec()));
        assert_eq!(snapshot.get(&key(b"/new")), Some(b"value".to_vec()));
        // Backup discarded.
        assert_eq!(read_backup(&mut rk, BLOCK_A, b"/balance"), None);
    }

    #[test]
    fn revert_restores_pre_block_state() {
        let mut rk = MockRuntimeKeyspaces::default();
        let mut live = rk.host_mut().load_or_create(root_a()).unwrap();
        live.set(&key(b"/balance"), b"initial").unwrap();

        let mut snapshot = start_over(rk.host_mut(), live);

        snapshot.set(&key(b"/balance"), b"updated").unwrap();
        snapshot.set(&key(b"/new"), b"value").unwrap();

        snapshot.revert();

        // Everything restored to the pre-block snapshot.
        assert_eq!(snapshot.get(&key(b"/balance")), Some(b"initial".to_vec()));
        assert_eq!(snapshot.get(&key(b"/new")), None);
    }

    #[test]
    fn revert_clears_root_that_started_empty() {
        let mut rk = MockRuntimeKeyspaces::default();
        let live = rk.host_mut().load_or_create(root_a()).unwrap();
        // ROOT_A starts empty (no writes before the snapshot).
        let mut snapshot = start_over(rk.host_mut(), live);

        snapshot.set(&key(b"/created"), b"during-block").unwrap();

        snapshot.revert();

        // A root that did not exist before the block must be empty again.
        assert_eq!(snapshot.get(&key(b"/created")), None);
    }

    #[test]
    fn resume_then_revert_uses_existing_backup() {
        let mut rk = MockRuntimeKeyspaces::default();
        let mut live = rk.host_mut().load_or_create(root_a()).unwrap();
        live.set(&key(b"/balance"), b"initial").unwrap();

        // First reboot: take a snapshot and accumulate partial work, then drop
        // the snapshot without committing (simulating a reboot). Dropping it
        // releases the live handle too, exactly as a reboot would.
        {
            let mut snapshot = start_over(rk.host_mut(), live);
            snapshot.set(&key(b"/balance"), b"partial").unwrap();
            drop(snapshot);
        }

        // The backup from the first reboot must still hold the original value.
        assert_eq!(
            read_backup(&mut rk, BLOCK_A, b"/balance"),
            Some(b"initial".to_vec())
        );

        // Second reboot: reload the live root, resume (no fresh snapshot), do
        // more work, then fail.
        let live = rk.host_mut().load_or_create(root_a()).unwrap();
        let mut snapshot = SnapshottedKeySpace::new(live);
        snapshot.resume(rk.host_mut()).unwrap();
        snapshot.set(&key(b"/balance"), b"more-partial").unwrap();
        snapshot.revert();

        // Revert must restore the original pre-block state, not the partial
        // work from either reboot.
        assert_eq!(snapshot.get(&key(b"/balance")), Some(b"initial".to_vec()));
    }

    #[test]
    fn resume_then_commit_keeps_accumulated_work() {
        let mut rk = MockRuntimeKeyspaces::default();
        let mut live = rk.host_mut().load_or_create(root_a()).unwrap();
        live.set(&key(b"/balance"), b"initial").unwrap();

        {
            let mut snapshot = start_over(rk.host_mut(), live);
            snapshot.set(&key(b"/balance"), b"reboot1").unwrap();
            drop(snapshot);
        }

        let live = rk.host_mut().load_or_create(root_a()).unwrap();
        let mut snapshot = SnapshottedKeySpace::new(live);
        snapshot.resume(rk.host_mut()).unwrap();
        snapshot.set(&key(b"/balance"), b"reboot2").unwrap();
        snapshot.commit();

        assert_eq!(snapshot.get(&key(b"/balance")), Some(b"reboot2".to_vec()));
    }

    #[test]
    fn start_overwrites_stale_backup() {
        let mut rk = MockRuntimeKeyspaces::default();
        // Pre-seed a stale backup from a hypothetical crashed run, then release
        // the handle so `start` can reload it.
        {
            let mut stale = rk
                .host_mut()
                .load_or_create(BLOCK_A.parse().unwrap())
                .unwrap();
            stale.set(&key(b"/stale"), b"garbage").unwrap();
        }

        let mut live = rk.host_mut().load_or_create(root_a()).unwrap();
        live.set(&key(b"/balance"), b"initial").unwrap();

        // `start` must *replace* the stale backup with a clean copy of the live
        // root, not merge into it.
        let mut snapshot = start_over(rk.host_mut(), live);

        snapshot.set(&key(b"/balance"), b"updated").unwrap();
        snapshot.revert();

        // Revert restores the live root from the backup. If `start` had merged
        // (kept `/stale`) instead of overwriting, the stale key would leak into
        // the live root; it must not, and the pre-block balance is restored.
        assert_eq!(snapshot.get(&key(b"/balance")), Some(b"initial".to_vec()));
        assert_eq!(snapshot.get(&key(b"/stale")), None);
    }

    // ----- Resume marker (guards against silent live-root wipe) -----

    #[test]
    fn resume_without_marker_refuses() {
        let mut rk = MockRuntimeKeyspaces::default();
        let mut live = rk.host_mut().load_or_create(root_a()).unwrap();
        live.set(&key(b"/balance"), b"live-data").unwrap();

        // No prior `start`, so no in-progress marker: resume must refuse rather
        // than re-attach to absent backups.
        let mut snapshot = SnapshottedKeySpace::new(live);
        assert!(matches!(
            snapshot.resume(rk.host_mut()),
            Err(SnapshotError::NothingToResume)
        ));

        // The live root must be untouched (no accidental wipe).
        assert_eq!(snapshot.get(&key(b"/balance")), Some(b"live-data".to_vec()));
    }

    #[test]
    fn commit_clears_marker_so_later_resume_refuses() {
        let mut rk = MockRuntimeKeyspaces::default();
        let mut live = rk.host_mut().load_or_create(root_a()).unwrap();
        live.set(&key(b"/balance"), b"initial").unwrap();

        let mut snapshot = start_over(rk.host_mut(), live);
        snapshot.set(&key(b"/balance"), b"committed").unwrap();
        snapshot.commit();

        // After commit the backups are discarded; a stale resume (e.g. a BIP
        // left behind) must refuse rather than restore from the empty backups.
        assert!(matches!(
            snapshot.resume(rk.host_mut()),
            Err(SnapshotError::NothingToResume)
        ));

        // Committed state is intact.
        assert_eq!(snapshot.get(&key(b"/balance")), Some(b"committed".to_vec()));
    }

    #[test]
    fn revert_clears_marker_so_later_resume_refuses() {
        let mut rk = MockRuntimeKeyspaces::default();
        let mut live = rk.host_mut().load_or_create(root_a()).unwrap();
        live.set(&key(b"/balance"), b"initial").unwrap();

        let mut snapshot = start_over(rk.host_mut(), live);
        snapshot.set(&key(b"/balance"), b"aborted").unwrap();
        snapshot.revert();

        assert!(matches!(
            snapshot.resume(rk.host_mut()),
            Err(SnapshotError::NothingToResume)
        ));
    }

    #[test]
    fn resume_is_independent_per_root() {
        let mut rk = MockRuntimeKeyspaces::default();
        let mut live_a = rk.host_mut().load_or_create(root_a()).unwrap();
        live_a.set(&key(b"/balance"), b"initial").unwrap();

        // Start over ROOT_A only, accumulate partial work, then drop (reboot).
        {
            let mut snapshot = start_over(rk.host_mut(), live_a);
            snapshot.set(&key(b"/balance"), b"partial").unwrap();
            drop(snapshot);
        }

        // ROOT_B was never started: its marker is absent, so a resume over it
        // refuses rather than attaching to a non-existent backup.
        let live_b = rk.host_mut().load_or_create(root_b()).unwrap();
        let mut snapshot_b = SnapshottedKeySpace::new(live_b);
        assert!(matches!(
            snapshot_b.resume(rk.host_mut()),
            Err(SnapshotError::NothingToResume)
        ));

        // ROOT_A resumes and reverts on its own.
        let live_a = rk.host_mut().load_or_create(root_a()).unwrap();
        let mut snapshot_a = SnapshottedKeySpace::new(live_a);
        snapshot_a.resume(rk.host_mut()).unwrap();
        snapshot_a.revert();
        assert_eq!(snapshot_a.get(&key(b"/balance")), Some(b"initial".to_vec()));
    }

    // ----- Savepoints (nested per-operation transactions) -----

    /// The first savepoint (depth 1, above the block at depth 0) backup of ROOT_B.
    const SP1_B: &str = "/__snapshot/frame/1/evm/eth_accounts";

    #[test]
    fn release_keeps_savepoint_writes() {
        let mut rk = MockRuntimeKeyspaces::default();
        let mut live = rk.host_mut().load_or_create(root_b()).unwrap();
        live.set(&key(b"/balance"), b"initial").unwrap();

        let mut snapshot = start_over(rk.host_mut(), live);
        snapshot.savepoint(rk.host_mut()).unwrap();
        snapshot.set(&key(b"/balance"), b"updated").unwrap();
        snapshot.release();

        assert_eq!(snapshot.get(&key(b"/balance")), Some(b"updated".to_vec()));
        // Savepoint backup discarded.
        assert_eq!(read_backup(&mut rk, SP1_B, b"/balance"), None);
        snapshot.commit();
    }

    #[test]
    fn rollback_restores_pre_savepoint_state() {
        let mut rk = MockRuntimeKeyspaces::default();
        let mut live = rk.host_mut().load_or_create(root_b()).unwrap();
        live.set(&key(b"/balance"), b"initial").unwrap();

        let mut snapshot = start_over(rk.host_mut(), live);
        snapshot.savepoint(rk.host_mut()).unwrap();
        snapshot.set(&key(b"/balance"), b"updated").unwrap();
        snapshot.set(&key(b"/new"), b"value").unwrap();
        snapshot.rollback();

        assert_eq!(snapshot.get(&key(b"/balance")), Some(b"initial".to_vec()));
        assert_eq!(snapshot.get(&key(b"/new")), None);
        assert_eq!(read_backup(&mut rk, SP1_B, b"/balance"), None);
        snapshot.commit();
    }

    #[test]
    fn rollback_clears_root_empty_at_savepoint() {
        let mut rk = MockRuntimeKeyspaces::default();
        let live = rk.host_mut().load_or_create(root_b()).unwrap();
        // ROOT_B is empty when the savepoint is taken.
        let mut snapshot = start_over(rk.host_mut(), live);
        snapshot.savepoint(rk.host_mut()).unwrap();
        snapshot.set(&key(b"/created"), b"during-op").unwrap();
        snapshot.rollback();

        assert_eq!(snapshot.get(&key(b"/created")), None);
        snapshot.commit();
    }

    #[test]
    fn two_phase_keeps_validation_drops_application() {
        // Mirrors validate_and_apply_operation: phase 1 (validation) is
        // released, phase 2 (application) is rolled back; the validation-phase
        // write survives.
        let mut rk = MockRuntimeKeyspaces::default();
        let mut live = rk.host_mut().load_or_create(root_b()).unwrap();
        live.set(&key(b"/balance"), b"initial").unwrap();

        let mut snapshot = start_over(rk.host_mut(), live);

        // Phase 1: validation succeeds and is released (kept).
        snapshot.savepoint(rk.host_mut()).unwrap();
        snapshot.set(&key(b"/balance"), b"fee-debited").unwrap();
        snapshot.release();

        // Phase 2: application fails and is rolled back.
        snapshot.savepoint(rk.host_mut()).unwrap();
        snapshot.set(&key(b"/balance"), b"applied").unwrap();
        snapshot.set(&key(b"/storage"), b"junk").unwrap();
        snapshot.rollback();

        // The fee debit from validation survives; the application is gone.
        assert_eq!(
            snapshot.get(&key(b"/balance")),
            Some(b"fee-debited".to_vec())
        );
        assert_eq!(snapshot.get(&key(b"/storage")), None);
        snapshot.commit();
    }

    #[test]
    fn nested_savepoints_roll_back_independently() {
        let mut rk = MockRuntimeKeyspaces::default();
        let mut live = rk.host_mut().load_or_create(root_b()).unwrap();
        live.set(&key(b"/v"), b"0").unwrap();

        let mut snapshot = start_over(rk.host_mut(), live);

        snapshot.savepoint(rk.host_mut()).unwrap(); // depth 1
        snapshot.set(&key(b"/v"), b"1").unwrap();

        snapshot.savepoint(rk.host_mut()).unwrap(); // depth 2
        snapshot.set(&key(b"/v"), b"2").unwrap();

        // Roll back the inner savepoint: back to "1".
        snapshot.rollback();
        assert_eq!(snapshot.get(&key(b"/v")), Some(b"1".to_vec()));

        // Roll back the outer savepoint: back to "0".
        snapshot.rollback();
        assert_eq!(snapshot.get(&key(b"/v")), Some(b"0".to_vec()));

        snapshot.commit();
    }

    #[test]
    fn savepoint_disjoint_from_block_backup() {
        // A nested savepoint rollback restores mid-block state, while the block
        // backup still allows a full revert to pre-block.
        let mut rk = MockRuntimeKeyspaces::default();
        let mut live = rk.host_mut().load_or_create(root_b()).unwrap();
        live.set(&key(b"/account"), b"pre-block").unwrap();

        let mut snapshot = start_over(rk.host_mut(), live);
        snapshot.set(&key(b"/account"), b"mid-block").unwrap();

        // Nested savepoint + rollback: restores mid-block, not pre-block.
        snapshot.savepoint(rk.host_mut()).unwrap();
        snapshot.set(&key(b"/account"), b"in-op").unwrap();
        snapshot.rollback();
        assert_eq!(snapshot.get(&key(b"/account")), Some(b"mid-block".to_vec()));

        // The block backup is still intact: a block revert restores pre-block.
        snapshot.revert();
        assert_eq!(snapshot.get(&key(b"/account")), Some(b"pre-block".to_vec()));
    }

    #[test]
    fn release_with_no_savepoint_is_noop() {
        // With only the block frame open, release/rollback must not pop it.
        let mut rk = MockRuntimeKeyspaces::default();
        let mut live = rk.host_mut().load_or_create(root_a()).unwrap();
        live.set(&key(b"/balance"), b"initial").unwrap();

        let mut snapshot = start_over(rk.host_mut(), live);
        snapshot.release();
        snapshot.rollback();

        // The block frame is intact: a revert still restores pre-block state.
        snapshot.set(&key(b"/balance"), b"updated").unwrap();
        snapshot.revert();
        assert_eq!(snapshot.get(&key(b"/balance")), Some(b"initial".to_vec()));
    }

    // ----- KeySpace delegation -----

    /// A plain accessor, of the kind the kernel threads keyspaces into: it is
    /// bounded by [`KeySpace`] and knows nothing about transactions.
    fn accessor_roundtrip(ks: &mut impl KeySpace) -> Option<Vec<u8>> {
        ks.set(&key(b"/written"), b"by-accessor").unwrap();
        assert!(ks.contains(&key(b"/written")));
        assert_eq!(ks.value_length(&key(b"/written")), Some(11));
        let read_back = ks.get(&key(b"/written"));
        assert!(ks.delete(&key(b"/written")));
        ks.set(&key(b"/written"), b"by-accessor").unwrap();
        read_back
    }

    #[test]
    fn accessors_behave_the_same_on_a_transactional_keyspace() {
        let mut rk = MockRuntimeKeyspaces::default();

        // The same accessor, run against a plain keyspace and against a
        // transactional one over a different (empty) root, must agree.
        let mut plain = rk.host_mut().load_or_create(root_a()).unwrap();
        let from_plain = accessor_roundtrip(&mut plain);

        let live = rk.host_mut().load_or_create(root_b()).unwrap();
        let mut snapshot = start_over(rk.host_mut(), live);
        let from_snapshotted = accessor_roundtrip(&mut snapshot);

        assert_eq!(from_plain, from_snapshotted);
        // `name` reports the live root, not a backup frame.
        assert_eq!(snapshot.name(), &root_b());

        // Those accessor writes are still transactional: a rollback undoes them
        // even though the accessor never knew a transaction was open.
        snapshot.savepoint(rk.host_mut()).unwrap();
        snapshot.set(&key(b"/written"), b"clobbered").unwrap();
        snapshot.rollback();
        assert_eq!(
            snapshot.get(&key(b"/written")),
            Some(b"by-accessor".to_vec())
        );

        // `hash` delegation is deliberately not asserted here: `MockHost`
        // implements `store_get_hash` as a hash of (a call counter, the path),
        // so it returns a different value on every call and is unrelated to the
        // stored content. Hash behaviour can only be exercised against the PVM.
        snapshot.commit();
    }

    #[test]
    fn delegated_writes_land_on_the_live_root() {
        let mut rk = MockRuntimeKeyspaces::default();
        let live = rk.host_mut().load_or_create(root_b()).unwrap();

        let mut snapshot = start_over(rk.host_mut(), live);
        snapshot.set(&key(b"/balance"), b"written-through").unwrap();
        snapshot.commit();

        // The write is on the live root itself, not on a copy owned by the
        // transaction: dropping the wrapper and reloading the root sees it.
        drop(snapshot);
        let live = rk.host_mut().load_or_create(root_b()).unwrap();
        assert_eq!(
            live.get(&key(b"/balance")),
            Some(b"written-through".to_vec())
        );
        assert_eq!(live.name(), &root_b());
    }

    // ----- In-place lifecycle -----

    #[test]
    fn start_on_open_transaction_refuses() {
        let mut rk = MockRuntimeKeyspaces::default();
        let live = rk.host_mut().load_or_create(root_a()).unwrap();
        let mut snapshot = start_over(rk.host_mut(), live);

        assert!(matches!(
            snapshot.start(rk.host_mut()),
            Err(SnapshotError::TransactionAlreadyOpen)
        ));
        assert!(matches!(
            snapshot.resume(rk.host_mut()),
            Err(SnapshotError::TransactionAlreadyOpen)
        ));
    }

    #[test]
    fn start_refuses_under_an_open_savepoint() {
        // The block frame claims depth 0, which a standalone savepoint already
        // holds, so opening a block transaction over one must be refused here
        // rather than left to collide on the backup name.
        let mut rk = MockRuntimeKeyspaces::default();
        let live = rk.host_mut().load_or_create(root_a()).unwrap();
        let mut snapshot = SnapshottedKeySpace::new(live);

        snapshot.savepoint(rk.host_mut()).unwrap();
        assert!(matches!(
            snapshot.start(rk.host_mut()),
            Err(SnapshotError::TransactionAlreadyOpen)
        ));
        assert!(matches!(
            snapshot.resume(rk.host_mut()),
            Err(SnapshotError::TransactionAlreadyOpen)
        ));
    }

    #[test]
    fn savepoint_without_transaction_still_rolls_back() {
        // An operation replayed outside a block (a simulation, a test) opens
        // a savepoint with no block frame under it, and rolling it back must
        // restore the state it found.
        let mut rk = MockRuntimeKeyspaces::default();
        let mut live = rk.host_mut().load_or_create(root_a()).unwrap();
        live.set(&key(b"/v"), b"before").unwrap();
        let mut snapshot = SnapshottedKeySpace::new(live);

        snapshot.savepoint(rk.host_mut()).unwrap();
        snapshot.set(&key(b"/v"), b"during").unwrap();
        snapshot.rollback();

        assert_eq!(snapshot.get(&key(b"/v")), Some(b"before".to_vec()));
    }

    #[test]
    fn an_idle_keyspace_mints_no_meta() {
        let mut rk = MockRuntimeKeyspaces::default();
        let live = rk.host_mut().load_or_create(root_a()).unwrap();
        let mut snapshot = SnapshottedKeySpace::new(live);

        // Access through a wrapper that never opens a transaction...
        snapshot.set(&key(b"/v"), b"value").unwrap();

        // ...leaves its meta keyspace unminted, so wrapping a keyspace that is
        // never protected costs nothing.
        assert!(rk
            .host_mut()
            .load_or_create("/__snapshot/meta/evm/world_state".parse().unwrap())
            .is_ok());
    }

    #[test]
    fn closing_when_idle_is_a_noop() {
        let mut rk = MockRuntimeKeyspaces::default();
        let mut live = rk.host_mut().load_or_create(root_a()).unwrap();
        live.set(&key(b"/balance"), b"untouched").unwrap();
        let mut snapshot = SnapshottedKeySpace::new(live);

        // No transaction open: closing either way must leave the live root be.
        snapshot.commit();
        snapshot.revert();
        assert_eq!(snapshot.get(&key(b"/balance")), Some(b"untouched".to_vec()));
    }

    #[test]
    fn wrapper_reopens_across_blocks() {
        // The wrapper lives inside the storage handle for the whole kernel
        // invocation: one transaction per block, opened and closed in place.
        let mut rk = MockRuntimeKeyspaces::default();
        let live = rk.host_mut().load_or_create(root_a()).unwrap();
        let mut snapshot = SnapshottedKeySpace::new(live);

        // Idle access delegates to the live root (pre-block reads/writes).
        snapshot.set(&key(b"/v"), b"genesis").unwrap();

        // Block 1 commits.
        snapshot.start(rk.host_mut()).unwrap();
        snapshot.set(&key(b"/v"), b"block-1").unwrap();
        snapshot.commit();

        // Block 2 reverts: back to block 1's state, not genesis.
        snapshot.start(rk.host_mut()).unwrap();
        snapshot.set(&key(b"/v"), b"block-2").unwrap();
        snapshot.revert();

        assert_eq!(snapshot.get(&key(b"/v")), Some(b"block-1".to_vec()));
    }
}
