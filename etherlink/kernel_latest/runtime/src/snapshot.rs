// SPDX-FileCopyrightText: 2026 Functori <contact@functori.com>
//
// SPDX-License-Identifier: MIT

//! Storage-backed, revertible transaction over a *set* of keyspace `roots`.
//!
//! This is the keyspace replacement for the `SafeStorage` block transaction.
//! The caller loads each live `root` once and threads it by borrow; the loader
//! only creates the backup keyspaces and the single shared marker. `start`
//! backs up every live `root` before block code mutates it in place;
//! `savepoint` does the same at a deeper frame; `commit`/`release` discard the
//! backups, `revert`/`rollback` restore them.
//!
//! # Multi-root atomicity (one shared marker)
//!
//! Unlike a per-root marker, a single `/__snapshot/meta` marker gates the whole
//! set of roots: `start` sets it once, `commit`/`revert` clear it once. This
//! keeps the block transaction all-roots-atomic (matching the single
//! `SafeStorage::promote`) and makes `resume` re-attach every root together.
//!
//! # Crash safety
//!
//! The backup keyspaces and the marker live in durable storage, so a reboot
//! mid-block is recovered by `resume`. `commit` clears the marker *first* (the
//! decision point) then discards backups; a crash in between leaves stale
//! backups that the next `start` overwrites. `revert` restores every live root
//! from its block backup *first* (with a non-destructive `copy_from`, so a
//! replay after a mid-revert crash is idempotent), then clears the marker, then
//! discards the backups.

use tezos_smart_rollup_keyspace::{
    Key, KeySpace, KeySpaceLoader, KeySpaceLoaderError, Name, NameError,
};

#[derive(Debug)]
pub enum SnapshotError {
    /// Underlying loader failure.
    Loader(KeySpaceLoaderError),
    /// `resume` found no in-progress marker.
    NothingToResume,
    /// A derived backup or meta keyspace name was not a valid `Name` (e.g.
    /// savepoints nested deep enough to exceed the name length limit).
    InvalidName(NameError),
}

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

/// Single shared keyspace holding the in-progress marker for the whole root
/// set. One marker (rather than one per root) keeps the transaction
/// all-roots-atomic.
const META_NAME: &str = "/__snapshot/meta";

fn meta_name() -> Result<Name, SnapshotError> {
    META_NAME.parse().map_err(SnapshotError::InvalidName)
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

/// The backup stack for one root: `frames[0]` is the block backup,
/// `frames[1..]` are savepoints.
struct RootBackup<KS: KeySpace> {
    name: Name,
    frames: Vec<KS>,
}

/// An open transaction over a set of `roots`.
pub struct Snapshot<KS: KeySpace> {
    /// Per-root backup stacks. The order matches the `lives` slice passed to
    /// `start`/`resume`; lives handed to `revert`/`rollback` are matched back
    /// to their root by name, so callers need not preserve ordering there.
    roots: Vec<RootBackup<KS>>,
    /// Single shared keyspace holding the in-progress marker.
    meta: KS,
}

impl<KS: KeySpace> Snapshot<KS> {
    /// Index of the root managed under `name`, if any.
    fn position_of(&self, name: &Name) -> Option<usize> {
        self.roots
            .iter()
            .position(|r| r.name.as_ref() == name.as_ref())
    }

    /// Begin a transaction: back up every live `root` at depth 0 and set the
    /// single shared in-progress marker.
    pub fn start(
        loader: &mut impl KeySpaceLoader<KeySpace = KS>,
        lives: &[&KS],
    ) -> Result<Self, SnapshotError> {
        let mut roots = Vec::with_capacity(lives.len());
        for live in lives {
            let name = live.name().clone();
            let backup = snapshot_root(loader, live, frame_name(&name, 0)?)?;
            roots.push(RootBackup {
                name,
                frames: vec![backup],
            });
        }
        let mut meta = loader.load_or_create(meta_name()?)?;
        meta.set(IN_PROGRESS_KEY, IN_PROGRESS_MARKER)
            .expect("the in-progress marker is a tiny value");
        Ok(Self { roots, meta })
    }

    /// Re-attach to a transaction interrupted by a reboot: the depth-0 backups
    /// still hold the pre-block state and the live `roots` keep their partial
    /// work. Fails `NothingToResume` if there is no in-progress marker.
    pub fn resume(
        loader: &mut impl KeySpaceLoader<KeySpace = KS>,
        roots: &[&Name],
    ) -> Result<Self, SnapshotError> {
        let meta = loader.load_or_create(meta_name()?)?;
        if !meta.contains(IN_PROGRESS_KEY) {
            return Err(SnapshotError::NothingToResume);
        }
        let mut root_backups = Vec::with_capacity(roots.len());
        for name in roots {
            let backup = loader.load_or_create(frame_name(name, 0)?)?;
            root_backups.push(RootBackup {
                name: (*name).clone(),
                frames: vec![backup],
            });
        }
        Ok(Self {
            roots: root_backups,
            meta,
        })
    }

    /// Open a nested sub-transaction: back up each live `root` at its next
    /// frame depth. `lives` may be a subset of the managed roots (a root not
    /// managed by this snapshot is ignored).
    pub fn savepoint(
        &mut self,
        loader: &mut impl KeySpaceLoader<KeySpace = KS>,
        lives: &[&KS],
    ) -> Result<(), SnapshotError> {
        for live in lives {
            if let Some(idx) = self.position_of(live.name()) {
                let name = self.roots[idx].name.clone();
                let depth = self.roots[idx].frames.len();
                let backup = snapshot_root(loader, live, frame_name(&name, depth)?)?;
                self.roots[idx].frames.push(backup);
            }
        }
        Ok(())
    }

    /// Accept the top savepoint of every root: discard its backup, keeping the
    /// live writes. Roots with only the block frame open are left untouched.
    pub fn release(&mut self) {
        for root in &mut self.roots {
            if root.frames.len() > 1 {
                let mut backup = root.frames.pop().expect("len > 1");
                backup.clear();
            }
        }
    }

    /// Undo the top savepoint of every root: restore the live `root` from its
    /// backup. Roots with only the block frame open are left untouched.
    pub fn rollback(&mut self, lives: &mut [&mut KS]) {
        for root in &mut self.roots {
            if root.frames.len() > 1 {
                let mut backup = root.frames.pop().expect("len > 1");
                let live = lives
                    .iter_mut()
                    .find(|l| l.name().as_ref() == root.name.as_ref())
                    .expect("rollback: missing live handle for a snapshotted root");
                live.move_from(&mut backup);
            }
        }
    }

    /// Accept the whole transaction: clear the shared marker (the decision
    /// point), then discard all backups. Every live `root` keeps its writes.
    pub fn commit(mut self) {
        self.meta.clear();
        for root in &mut self.roots {
            for backup in &mut root.frames {
                backup.clear();
            }
        }
    }

    /// Undo the whole transaction: restore every live `root` from its depth-0
    /// block backup, clear the shared marker, then discard all backups.
    ///
    /// Restore uses `copy_from` (not `move_from`) so the backups survive until
    /// the marker is cleared: a crash mid-restore leaves the marker set and the
    /// backups intact, so a subsequent `resume` + `revert` replays idempotently.
    pub fn revert(mut self, lives: &mut [&mut KS]) {
        for root in &self.roots {
            let live = lives
                .iter_mut()
                .find(|l| l.name().as_ref() == root.name.as_ref())
                .expect("revert: missing live handle for a snapshotted root");
            live.copy_from(&root.frames[0]);
        }
        self.meta.clear();
        for root in &mut self.roots {
            for backup in &mut root.frames {
                backup.clear();
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::runtime::MockKernelHost;

    /// Safe roots, addressed by keyspace name.
    const ROOT_A: &str = "/evm/world_state";
    const ROOT_B: &str = "/tez/tez_accounts";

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
    fn read_backup(host: &mut MockKernelHost, name: &str, k: &[u8]) -> Option<Vec<u8>> {
        let ks = host.load_or_create(name.parse().unwrap()).unwrap();
        ks.get(&key(k))
    }

    /// The block frame (depth 0) backup of ROOT_A / ROOT_B.
    const BLOCK_A: &str = "/__snapshot/frame/0/evm/world_state";
    const BLOCK_B: &str = "/__snapshot/frame/0/tez/tez_accounts";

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
    fn meta_name_is_shared() {
        assert_eq!(meta_name().unwrap().as_ref(), "/__snapshot/meta");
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

    // ----- Block level (single root) -----

    #[test]
    fn commit_keeps_live_writes() {
        let mut host = MockKernelHost::default();
        let mut live = host.load_or_create(root_a()).unwrap();
        live.set(&key(b"/balance"), b"initial").unwrap();

        let snapshot = Snapshot::start(&mut host, &[&live]).unwrap();

        // Mutate the live root directly, as block execution would.
        live.set(&key(b"/balance"), b"updated").unwrap();
        live.set(&key(b"/new"), b"value").unwrap();

        snapshot.commit();

        assert_eq!(live.get(&key(b"/balance")), Some(b"updated".to_vec()));
        assert_eq!(live.get(&key(b"/new")), Some(b"value".to_vec()));
        // Backup discarded.
        assert_eq!(read_backup(&mut host, BLOCK_A, b"/balance"), None);
    }

    #[test]
    fn revert_restores_pre_block_state() {
        let mut host = MockKernelHost::default();
        let mut live = host.load_or_create(root_a()).unwrap();
        live.set(&key(b"/balance"), b"initial").unwrap();

        let snapshot = Snapshot::start(&mut host, &[&live]).unwrap();

        // Mutate the live root.
        live.set(&key(b"/balance"), b"updated").unwrap();
        live.set(&key(b"/new"), b"value").unwrap();

        snapshot.revert(&mut [&mut live]);

        // Everything restored to the pre-block snapshot.
        assert_eq!(live.get(&key(b"/balance")), Some(b"initial".to_vec()));
        assert_eq!(live.get(&key(b"/new")), None);
    }

    #[test]
    fn revert_clears_root_that_started_empty() {
        let mut host = MockKernelHost::default();
        let mut live = host.load_or_create(root_a()).unwrap();
        // ROOT_A starts empty (no writes before the snapshot).
        let snapshot = Snapshot::start(&mut host, &[&live]).unwrap();

        live.set(&key(b"/created"), b"during-block").unwrap();

        snapshot.revert(&mut [&mut live]);

        // A root that did not exist before the block must be empty again.
        assert_eq!(live.get(&key(b"/created")), None);
    }

    #[test]
    fn resume_then_revert_uses_existing_backup() {
        let mut host = MockKernelHost::default();
        let mut live = host.load_or_create(root_a()).unwrap();
        live.set(&key(b"/balance"), b"initial").unwrap();

        // First reboot: take a snapshot and accumulate partial work, then
        // drop the snapshot without committing (simulating a reboot).
        {
            let snapshot = Snapshot::start(&mut host, &[&live]).unwrap();
            live.set(&key(b"/balance"), b"partial").unwrap();
            drop(snapshot);
        }

        // The backup from the first reboot must still hold the original value.
        assert_eq!(
            read_backup(&mut host, BLOCK_A, b"/balance"),
            Some(b"initial".to_vec())
        );

        // Second reboot: resume (no fresh snapshot), do more work, then fail.
        {
            let snapshot = Snapshot::resume(&mut host, &[&root_a()]).unwrap();
            live.set(&key(b"/balance"), b"more-partial").unwrap();
            snapshot.revert(&mut [&mut live]);
        }

        // Revert must restore the original pre-block state, not the partial
        // work from either reboot.
        assert_eq!(live.get(&key(b"/balance")), Some(b"initial".to_vec()));
    }

    #[test]
    fn resume_then_commit_keeps_accumulated_work() {
        let mut host = MockKernelHost::default();
        let mut live = host.load_or_create(root_a()).unwrap();
        live.set(&key(b"/balance"), b"initial").unwrap();

        {
            let snapshot = Snapshot::start(&mut host, &[&live]).unwrap();
            live.set(&key(b"/balance"), b"reboot1").unwrap();
            drop(snapshot);
        }
        {
            let snapshot = Snapshot::resume(&mut host, &[&root_a()]).unwrap();
            live.set(&key(b"/balance"), b"reboot2").unwrap();
            snapshot.commit();
        }

        assert_eq!(live.get(&key(b"/balance")), Some(b"reboot2".to_vec()));
    }

    #[test]
    fn start_overwrites_stale_backup() {
        let mut host = MockKernelHost::default();
        // Pre-seed a stale backup from a hypothetical crashed run, then release
        // the handle so `start` can reload it.
        {
            let mut stale = host.load_or_create(BLOCK_A.parse().unwrap()).unwrap();
            stale.set(&key(b"/stale"), b"garbage").unwrap();
        }

        let mut live = host.load_or_create(root_a()).unwrap();
        live.set(&key(b"/balance"), b"initial").unwrap();

        // `start` must *replace* the stale backup with a clean copy of the live
        // root, not merge into it.
        let snapshot = Snapshot::start(&mut host, &[&live]).unwrap();

        live.set(&key(b"/balance"), b"updated").unwrap();
        snapshot.revert(&mut [&mut live]);

        // Revert restores the live root from the backup. If `start` had merged
        // (kept `/stale`) instead of overwriting, the stale key would leak into
        // the live root; it must not, and the pre-block balance is restored.
        assert_eq!(live.get(&key(b"/balance")), Some(b"initial".to_vec()));
        assert_eq!(live.get(&key(b"/stale")), None);
    }

    // ----- Resume marker (guards against silent live-root wipe) -----

    #[test]
    fn resume_without_marker_refuses() {
        let mut host = MockKernelHost::default();
        let mut live = host.load_or_create(root_a()).unwrap();
        live.set(&key(b"/balance"), b"live-data").unwrap();

        // No prior `start`, so no in-progress marker: resume must refuse rather
        // than re-attach to absent backups.
        let err = Snapshot::resume(&mut host, &[&root_a()]);
        assert!(matches!(err, Err(SnapshotError::NothingToResume)));

        // The live root must be untouched (no accidental wipe).
        assert_eq!(live.get(&key(b"/balance")), Some(b"live-data".to_vec()));
    }

    #[test]
    fn commit_clears_marker_so_later_resume_refuses() {
        let mut host = MockKernelHost::default();
        let mut live = host.load_or_create(root_a()).unwrap();
        live.set(&key(b"/balance"), b"initial").unwrap();

        let snapshot = Snapshot::start(&mut host, &[&live]).unwrap();
        live.set(&key(b"/balance"), b"committed").unwrap();
        snapshot.commit();

        // After commit the backups are discarded; a stale resume (e.g. a BIP
        // left behind) must refuse rather than restore from the empty backups.
        let err = Snapshot::resume(&mut host, &[&root_a()]);
        assert!(matches!(err, Err(SnapshotError::NothingToResume)));

        // Committed state is intact.
        assert_eq!(live.get(&key(b"/balance")), Some(b"committed".to_vec()));
    }

    #[test]
    fn revert_clears_marker_so_later_resume_refuses() {
        let mut host = MockKernelHost::default();
        let mut live = host.load_or_create(root_a()).unwrap();
        live.set(&key(b"/balance"), b"initial").unwrap();

        let snapshot = Snapshot::start(&mut host, &[&live]).unwrap();
        live.set(&key(b"/balance"), b"aborted").unwrap();
        snapshot.revert(&mut [&mut live]);

        let err = Snapshot::resume(&mut host, &[&root_a()]);
        assert!(matches!(err, Err(SnapshotError::NothingToResume)));
    }

    // ----- Multi-root (Strategy A: one shared marker gates every root) -----

    #[test]
    fn commit_keeps_writes_across_all_roots() {
        let mut host = MockKernelHost::default();
        let mut live_a = host.load_or_create(root_a()).unwrap();
        let mut live_b = host.load_or_create(root_b()).unwrap();
        live_a.set(&key(b"/x"), b"a0").unwrap();
        live_b.set(&key(b"/y"), b"b0").unwrap();

        let snapshot = Snapshot::start(&mut host, &[&live_a, &live_b]).unwrap();
        live_a.set(&key(b"/x"), b"a1").unwrap();
        live_b.set(&key(b"/y"), b"b1").unwrap();
        snapshot.commit();

        assert_eq!(live_a.get(&key(b"/x")), Some(b"a1".to_vec()));
        assert_eq!(live_b.get(&key(b"/y")), Some(b"b1".to_vec()));
        assert_eq!(read_backup(&mut host, BLOCK_A, b"/x"), None);
        assert_eq!(read_backup(&mut host, BLOCK_B, b"/y"), None);
    }

    #[test]
    fn revert_restores_every_root() {
        let mut host = MockKernelHost::default();
        let mut live_a = host.load_or_create(root_a()).unwrap();
        let mut live_b = host.load_or_create(root_b()).unwrap();
        live_a.set(&key(b"/x"), b"a0").unwrap();
        live_b.set(&key(b"/y"), b"b0").unwrap();

        let snapshot = Snapshot::start(&mut host, &[&live_a, &live_b]).unwrap();
        live_a.set(&key(b"/x"), b"a1").unwrap();
        live_a.set(&key(b"/extra"), b"junk").unwrap();
        live_b.set(&key(b"/y"), b"b1").unwrap();

        // Lives handed to revert in the *opposite* order to `start`: they must
        // be matched back to their root by name.
        snapshot.revert(&mut [&mut live_b, &mut live_a]);

        assert_eq!(live_a.get(&key(b"/x")), Some(b"a0".to_vec()));
        assert_eq!(live_a.get(&key(b"/extra")), None);
        assert_eq!(live_b.get(&key(b"/y")), Some(b"b0".to_vec()));
    }

    #[test]
    fn resume_reattaches_all_roots_via_shared_marker() {
        let mut host = MockKernelHost::default();
        let mut live_a = host.load_or_create(root_a()).unwrap();
        let mut live_b = host.load_or_create(root_b()).unwrap();
        live_a.set(&key(b"/x"), b"a0").unwrap();
        live_b.set(&key(b"/y"), b"b0").unwrap();

        // First reboot: start over both roots, do partial work, drop (reboot).
        {
            let snapshot = Snapshot::start(&mut host, &[&live_a, &live_b]).unwrap();
            live_a.set(&key(b"/x"), b"a-partial").unwrap();
            live_b.set(&key(b"/y"), b"b-partial").unwrap();
            drop(snapshot);
        }

        // Second reboot: resume both roots together and revert.
        let snapshot = Snapshot::resume(&mut host, &[&root_a(), &root_b()]).unwrap();
        snapshot.revert(&mut [&mut live_a, &mut live_b]);

        // Both roots restored to their pre-block state.
        assert_eq!(live_a.get(&key(b"/x")), Some(b"a0".to_vec()));
        assert_eq!(live_b.get(&key(b"/y")), Some(b"b0".to_vec()));
    }

    // ----- Savepoints (nested per-operation transactions) -----

    /// The first savepoint (depth 1, above the block at depth 0) backup of ROOT_B.
    const SP1_B: &str = "/__snapshot/frame/1/tez/tez_accounts";

    #[test]
    fn release_keeps_savepoint_writes() {
        let mut host = MockKernelHost::default();
        let mut live = host.load_or_create(root_b()).unwrap();
        live.set(&key(b"/balance"), b"initial").unwrap();

        let mut snapshot = Snapshot::start(&mut host, &[&live]).unwrap();
        snapshot.savepoint(&mut host, &[&live]).unwrap();
        live.set(&key(b"/balance"), b"updated").unwrap();
        snapshot.release();

        assert_eq!(live.get(&key(b"/balance")), Some(b"updated".to_vec()));
        // Savepoint backup discarded.
        assert_eq!(read_backup(&mut host, SP1_B, b"/balance"), None);
        snapshot.commit();
    }

    #[test]
    fn rollback_restores_pre_savepoint_state() {
        let mut host = MockKernelHost::default();
        let mut live = host.load_or_create(root_b()).unwrap();
        live.set(&key(b"/balance"), b"initial").unwrap();

        let mut snapshot = Snapshot::start(&mut host, &[&live]).unwrap();
        snapshot.savepoint(&mut host, &[&live]).unwrap();
        live.set(&key(b"/balance"), b"updated").unwrap();
        live.set(&key(b"/new"), b"value").unwrap();
        snapshot.rollback(&mut [&mut live]);

        assert_eq!(live.get(&key(b"/balance")), Some(b"initial".to_vec()));
        assert_eq!(live.get(&key(b"/new")), None);
        assert_eq!(read_backup(&mut host, SP1_B, b"/balance"), None);
        snapshot.commit();
    }

    #[test]
    fn rollback_clears_root_empty_at_savepoint() {
        let mut host = MockKernelHost::default();
        let mut live = host.load_or_create(root_b()).unwrap();
        // ROOT_B is empty when the savepoint is taken.
        let mut snapshot = Snapshot::start(&mut host, &[&live]).unwrap();
        snapshot.savepoint(&mut host, &[&live]).unwrap();
        live.set(&key(b"/created"), b"during-op").unwrap();
        snapshot.rollback(&mut [&mut live]);

        assert_eq!(live.get(&key(b"/created")), None);
        snapshot.commit();
    }

    #[test]
    fn two_phase_keeps_validation_drops_application() {
        // Mirrors validate_and_apply_operation: phase 1 (validation) is
        // released, phase 2 (application) is rolled back; the validation-phase
        // write survives.
        let mut host = MockKernelHost::default();
        let mut live = host.load_or_create(root_b()).unwrap();
        live.set(&key(b"/balance"), b"initial").unwrap();

        let mut snapshot = Snapshot::start(&mut host, &[&live]).unwrap();

        // Phase 1: validation succeeds and is released (kept).
        snapshot.savepoint(&mut host, &[&live]).unwrap();
        live.set(&key(b"/balance"), b"fee-debited").unwrap();
        snapshot.release();

        // Phase 2: application fails and is rolled back.
        snapshot.savepoint(&mut host, &[&live]).unwrap();
        live.set(&key(b"/balance"), b"applied").unwrap();
        live.set(&key(b"/storage"), b"junk").unwrap();
        snapshot.rollback(&mut [&mut live]);

        // The fee debit from validation survives; the application is gone.
        assert_eq!(live.get(&key(b"/balance")), Some(b"fee-debited".to_vec()));
        assert_eq!(live.get(&key(b"/storage")), None);
        snapshot.commit();
    }

    #[test]
    fn nested_savepoints_roll_back_independently() {
        let mut host = MockKernelHost::default();
        let mut live = host.load_or_create(root_b()).unwrap();
        live.set(&key(b"/v"), b"0").unwrap();

        let mut snapshot = Snapshot::start(&mut host, &[&live]).unwrap();

        snapshot.savepoint(&mut host, &[&live]).unwrap(); // depth 1
        live.set(&key(b"/v"), b"1").unwrap();

        snapshot.savepoint(&mut host, &[&live]).unwrap(); // depth 2
        live.set(&key(b"/v"), b"2").unwrap();

        // Roll back the inner savepoint: back to "1".
        snapshot.rollback(&mut [&mut live]);
        assert_eq!(live.get(&key(b"/v")), Some(b"1".to_vec()));

        // Roll back the outer savepoint: back to "0".
        snapshot.rollback(&mut [&mut live]);
        assert_eq!(live.get(&key(b"/v")), Some(b"0".to_vec()));

        snapshot.commit();
    }

    #[test]
    fn savepoint_disjoint_from_block_backup() {
        // A nested savepoint rollback restores mid-block state, while the block
        // backup still allows a full revert to pre-block.
        let mut host = MockKernelHost::default();
        let mut live = host.load_or_create(root_b()).unwrap();
        live.set(&key(b"/account"), b"pre-block").unwrap();

        let mut snapshot = Snapshot::start(&mut host, &[&live]).unwrap();
        live.set(&key(b"/account"), b"mid-block").unwrap();

        // Nested savepoint + rollback: restores mid-block, not pre-block.
        snapshot.savepoint(&mut host, &[&live]).unwrap();
        live.set(&key(b"/account"), b"in-op").unwrap();
        snapshot.rollback(&mut [&mut live]);
        assert_eq!(live.get(&key(b"/account")), Some(b"mid-block".to_vec()));

        // The block backup is still intact: a block revert restores pre-block.
        snapshot.revert(&mut [&mut live]);
        assert_eq!(live.get(&key(b"/account")), Some(b"pre-block".to_vec()));
    }

    #[test]
    fn savepoint_rolls_back_per_root() {
        // A multi-root savepoint: rolling back restores each root to its
        // pre-savepoint state independently.
        let mut host = MockKernelHost::default();
        let mut live_a = host.load_or_create(root_a()).unwrap();
        let mut live_b = host.load_or_create(root_b()).unwrap();
        live_a.set(&key(b"/x"), b"a-mid").unwrap();
        live_b.set(&key(b"/y"), b"b-mid").unwrap();

        let mut snapshot = Snapshot::start(&mut host, &[&live_a, &live_b]).unwrap();
        snapshot.savepoint(&mut host, &[&live_a, &live_b]).unwrap();
        live_a.set(&key(b"/x"), b"a-op").unwrap();
        live_b.set(&key(b"/y"), b"b-op").unwrap();
        snapshot.rollback(&mut [&mut live_a, &mut live_b]);

        assert_eq!(live_a.get(&key(b"/x")), Some(b"a-mid".to_vec()));
        assert_eq!(live_b.get(&key(b"/y")), Some(b"b-mid".to_vec()));
        snapshot.commit();
    }

    #[test]
    fn release_with_no_savepoint_is_noop() {
        // With only the block frame open, release/rollback must not pop it.
        let mut host = MockKernelHost::default();
        let mut live = host.load_or_create(root_a()).unwrap();
        live.set(&key(b"/balance"), b"initial").unwrap();

        let mut snapshot = Snapshot::start(&mut host, &[&live]).unwrap();
        snapshot.release();
        snapshot.rollback(&mut [&mut live]);

        // The block frame is intact: a revert still restores pre-block state.
        live.set(&key(b"/balance"), b"updated").unwrap();
        snapshot.revert(&mut [&mut live]);
        assert_eq!(live.get(&key(b"/balance")), Some(b"initial".to_vec()));
    }
}
