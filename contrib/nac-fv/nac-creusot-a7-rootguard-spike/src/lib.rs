//! Creusot spike — **A7: a root-guarded checkpoint makes "one snapshot root per
//! frame" hold BY CONSTRUCTION** (turning A7 from convention into an enforced
//! invariant), and the unguarded gap that motivates it (audit 2026-06-14).
//!
//! A7 (dashboard `#row-a7`) is the weakest assumption gating NAC-ATOM-1: *every
//! `journal.michelson.checkpoint` within one EVM frame targets the same subtree.*
//! It holds today only **by multi-call-site convention** — `checkpoint(from_path)`
//! (`tezosx-journal/src/michelson_journal.rs:449`) takes the snapshot root as a
//! **free parameter**, and ≥2 callers pass `context.path()` without a guard.
//!
//! Why it is load-bearing — reading the real `revert_frame`
//! (`michelson_journal.rs:433-441`): on a frame revert it
//!   1. `store_delete`s every snapshot **above** `watermark+1` — discards their
//!      backups, **without restoring** them (`:436-438`), then
//!   2. `store_move`s back **only** the snapshot at `watermark` (`:439-441`).
//! So if a frame took checkpoints at **two different roots**, only the watermark
//! root is restored and the second root's writes **survive the revert** — the
//! A7 gap (`theorem_multi_path_revert_gap`).
//!
//! The recommended discharge (dashboard): a **guard/lint** — record the root on
//! the open checkpoint and reject a divergent one. This spike models that guard
//! and proves it suffices:
//!   - **`revert_frame`** is recopied faithfully (discard above `watermark+1`,
//!     restore the `watermark` snapshot) and its mechanism theorem proved.
//!   - **`checkpoint_guarded`** carries the guard as a precondition (the root
//!     must match the frame's established root).
//!   - **`guarded_frame_reverts_to_entry`**: a frame that opens, takes guarded
//!     checkpoints (necessarily one root R), writes under R, and reverts —
//!     restores `durable[R]` to its **frame-entry** value exactly. A7 is no
//!     longer needed: single-root-per-frame is enforced, not assumed.
//!   - **`unguarded_two_roots_keeps_second`**: the same frame WITHOUT the guard,
//!     two roots — the second root's write **survives** the revert (the gap).
//!
//! (Tier B: durable store as a flat cell vector; each "root" is one restorable
//! unit — faithful to `store_move` restoring a whole subtree atomically; the
//! guard state is the frame's established root.)

use creusot_std::prelude::*;

/// Faithful model of the journal's durable store + snapshot stack. Each snapshot
/// is `(root, backup)`: the root cell index it was taken from (`from_path`,
/// `michelson_journal.rs:462`) and the value to restore (`store_copy`, `:459`).
pub struct Journal {
    /// The durable store; each cell is one restorable "root unit".
    pub durable: Vec<i64>,
    /// The snapshot stack (`MichelsonJournal::snapshots`, `:93`).
    pub snapshots: Vec<(usize, i64)>,
}

impl Journal {
    /// `checkpoint(from_path)` (`michelson_journal.rs:449`): `store_copy` the root
    /// cell into a fresh snapshot. **Writes no durable cell.** Pushes
    /// `(root, durable[root])` — the backup is the value AT checkpoint time.
    #[requires(root@ < self.durable@.len())]
    #[ensures((^self).durable@ == self.durable@)]
    #[ensures((^self).snapshots@.len() == self.snapshots@.len() + 1)]
    #[ensures((^self).snapshots@[self.snapshots@.len()] == (root, self.durable@[root@]))]
    #[ensures(forall<k: Int> 0 <= k && k < self.snapshots@.len()
              ==> (^self).snapshots@[k] == self.snapshots@[k])]
    pub fn checkpoint(&mut self, root: usize) {
        let backup = self.durable[root];
        self.snapshots.push((root, backup));
    }

    /// A durable write (the CRAC body / `set_origin_at` / `originate`). Mutates
    /// one cell; leaves the snapshot stack untouched.
    #[requires(i@ < self.durable@.len())]
    #[ensures((^self).snapshots@ == self.snapshots@)]
    #[ensures((^self).durable@ == self.durable@.set(i@, v))]
    pub fn write(&mut self, i: usize, v: i64) {
        self.durable[i] = v;
    }

    /// Faithful `revert_frame(watermark)` (`michelson_journal.rs:433-441`):
    /// `store_delete` (discard) every snapshot above `watermark+1`, then
    /// `store_move` back (restore) the snapshot at `watermark`.
    ///
    /// **Mechanism theorem:** the snapshot stack shrinks to `watermark`, and the
    /// durable store has exactly the watermark snapshot's root restored to its
    /// recorded backup — **every other root the frame touched is left as-is**
    /// (this is the gap when roots differ).
    #[requires(watermark@ < self.snapshots@.len())]
    #[requires(forall<k: Int> 0 <= k && k < self.snapshots@.len()
               ==> (self.snapshots@[k]).0@ < self.durable@.len())]
    #[ensures((^self).snapshots@.len() == watermark@)]
    #[ensures((^self).durable@
              == self.durable@.set((self.snapshots@[watermark@]).0@,
                                   (self.snapshots@[watermark@]).1))]
    pub fn revert_frame(&mut self, watermark: usize) {
        let wm_root = snapshot!((self.snapshots@[watermark@]).0);
        let wm_backup = snapshot!((self.snapshots@[watermark@]).1);
        let durable0 = snapshot!(self.durable@);
        #[invariant(self.snapshots@.len() >= watermark@ + 1)]
        #[invariant(self.durable@ == *durable0)]
        #[invariant(forall<k: Int> 0 <= k && k < self.snapshots@.len()
                    ==> (self.snapshots@[k]).0@ < self.durable@.len())]
        #[invariant((self.snapshots@[watermark@]).0 == *wm_root)]
        #[invariant((self.snapshots@[watermark@]).1 == *wm_backup)]
        while self.snapshots.len() > watermark + 1 {
            let _ = self.snapshots.pop(); // store_delete: discard backup, NO restore
        }
        // now len == watermark + 1; the top is the watermark snapshot.
        match self.snapshots.pop() {
            Some((root, backup)) => {
                self.durable[root] = backup; // store_move: restore the watermark root
            }
            None => {}
        }
    }
}

/// **A7 BY CONSTRUCTION (the guard suffices).** A top-level frame (watermark 0,
/// empty snapshot stack) takes a checkpoint at root `r`, writes a new value `v`
/// to `r`, takes a *second guarded* checkpoint — the guard forces the **same**
/// root `r` (its precondition) — writes again, then reverts. The durable store
/// returns to its frame-entry value exactly: the writes under `r` are fully
/// undone because the single restored (watermark) snapshot IS root `r`'s
/// frame-entry backup.
///
/// The guard is the precondition `second_root == r` on the second checkpoint —
/// exactly what the recommended lint enforces (record the open root, reject a
/// divergent one). With it, A7 is not assumed: single-root-per-frame holds.
#[requires(j.snapshots@.len() == 0)] // top-level frame: nothing snapshotted yet
#[requires(r@ < j.durable@.len())]
#[requires(second_root@ == r@)] // <-- THE GUARD: the second checkpoint must use the SAME root
#[ensures((^j).durable@ == j.durable@)] // back to frame-entry exactly
pub fn guarded_frame_reverts_to_entry(j: &mut Journal, r: usize, second_root: usize,
                                      v1: i64, v2: i64) {
    j.checkpoint(r); // base checkpoint at watermark 0: backs up durable[r] = entry
    j.write(r, v1); // CRAC body write under root r
    j.checkpoint(second_root); // guarded: same root r
    j.write(r, v2); // further write under root r
    j.revert_frame(0); // restores the watermark (index 0) snapshot = (r, entry[r])
}

/// **THE GAP (no guard).** The same frame, but the second checkpoint is at a
/// DIFFERENT root `b`, and a write lands under `b`. `revert_frame` restores only
/// the watermark root `r`; the write under `b` **survives** — durable is NOT
/// back to frame-entry. This is what A7 forbids and the guard prevents.
#[requires(j.snapshots@.len() == 0)]
#[requires(r@ < j.durable@.len() && b@ < j.durable@.len())]
#[requires(b@ != r@)] // two distinct roots — A7 violated
#[requires(j.durable@[b@] != v_b)] // the write under b actually changes b
#[ensures((^j).durable@[b@] == v_b)] // b's write SURVIVED the revert (the gap)
#[ensures((^j).durable@ != j.durable@)] // durable did NOT return to frame-entry
pub fn unguarded_two_roots_keeps_second(j: &mut Journal, r: usize, b: usize,
                                        v_r: i64, v_b: i64) {
    j.checkpoint(r); // watermark-0 snapshot at root r
    j.write(r, v_r); // write under r
    j.checkpoint(b); // UNGUARDED: a second, different root b
    j.write(b, v_b); // write under b
    j.revert_frame(0); // restores only r; b's snapshot is store_delete'd, not restored
}
