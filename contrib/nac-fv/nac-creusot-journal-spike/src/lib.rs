//! Creusot spike — **NAC-J: the journal checkpoint/commit/revert machinery**
//! (M2 of `docs/nac-creusot-spec.md`).
//!
//! **Source of recopy**: `etherlink/kernel_latest/tezosx-journal/src/
//! michelson_journal.rs` at commit `968266fcd8` — the snapshot/checkpoint
//! state machine: `push_external_checkpoint`, `checkpoint`,
//! `checkpoint_commit`, `checkpoint_revert` (Michelson side, by index),
//! `commit_frame`, `revert_frame` (EVM-frame side), CRAC receipt lists and
//! the origination-nonce index.
//!
//! **The store model (assumption A1, as a reference implementation).**
//! Instead of `extern_spec`-ing the rollup host, the spike provides a
//! concrete `ModelHost` with **two regions**: `user` (durable world state,
//! keyed by path id) and `snaps` (snapshot scratch, keyed by snapshot
//! depth). Prod separates these regions inside one store by path prefixing
//! (`indexed_path(depth, path)`, `michelson_journal.rs:287-291`); the
//! injectivity of that scheme is what justifies the two-region abstraction
//! (fidelity delta PJ1). The host ops are plain proven Rust — **no
//! `#[trusted]` anywhere**; A1 becomes "the real host behaves like this
//! reference store".
//!
//! Fidelity ledger in SPIKE-FINDINGS.md (receipt payloads abstracted to a
//! status, drain loops rewritten order-preserving, etc.).

#![allow(unused)]
use creusot_std::prelude::*;

// ===========================================================================
// The A1 reference store.
// ===========================================================================

/// View of an optional byte vector (value equality on `Vec` is identity in
/// the logic; content comparisons must go through views).
#[logic(open)]
pub fn opt_view(o: Option<Vec<u8>>) -> Option<Seq<u8>> {
    pearlite! { match o { Some(v) => Some(v@), None => None } }
}

pub struct ModelHost {
    /// Durable user region (one entry per world-state subtree, e.g.
    /// `/tez/tez_accounts`). `None` = path absent.
    pub user: Vec<Option<Vec<u8>>>,
    /// Snapshot region; slot `i` models `indexed_path(i, from)`.
    pub snaps: Vec<Option<Vec<u8>>>,
}

impl ModelHost {
    /// `store_copy(from_path, indexed_path(slot, from_path))` for a fresh or
    /// reused snapshot slot (prod reuses depths after a drain).
    #[check(terminates)]
    #[requires(from@ < self.user@.len())]
    #[requires(slot@ <= self.snaps@.len())]
    #[ensures((^self).user@ == self.user@)]
    #[ensures((^self).snaps@.len()
              == if slot@ == self.snaps@.len() { self.snaps@.len() + 1 } else { self.snaps@.len() })]
    #[ensures(opt_view((^self).snaps@[slot@]) == opt_view(self.user@[from@]))]
    #[ensures(forall<i: Int> 0 <= i && i < (^self).snaps@.len() && i != slot@
              ==> (^self).snaps@[i] == self.snaps@[i])]
    pub fn snap_copy(&mut self, from: usize, slot: usize) {
        let v = match &self.user[from] {
            Some(v) => Some(clone_bytes(v)),
            None => None,
        };
        if slot == self.snaps.len() {
            self.snaps.push(v);
        } else {
            self.snaps[slot] = v;
        }
    }

    /// `store_delete(indexed_path(slot, _))`.
    #[check(terminates)]
    #[requires(slot@ < self.snaps@.len())]
    #[ensures((^self).user@ == self.user@)]
    #[ensures((^self).snaps@.len() == self.snaps@.len())]
    #[ensures((^self).snaps@[slot@] == None)]
    #[ensures(forall<i: Int> 0 <= i && i < self.snaps@.len() && i != slot@
              ==> (^self).snaps@[i] == self.snaps@[i])]
    pub fn snap_delete(&mut self, slot: usize) {
        self.snaps[slot] = None;
    }

    /// `store_move(indexed_path(slot, _), from_path)` — the revert target
    /// write-back.
    #[check(terminates)]
    #[requires(slot@ < self.snaps@.len())]
    #[requires(to@ < self.user@.len())]
    #[ensures((^self).snaps@.len() == self.snaps@.len())]
    #[ensures((^self).user@.len() == self.user@.len())]
    #[ensures((^self).user@[to@] == self.snaps@[slot@])]
    #[ensures((^self).snaps@[slot@] == None)]
    #[ensures(forall<i: Int> 0 <= i && i < self.user@.len() && i != to@
              ==> (^self).user@[i] == self.user@[i])]
    #[ensures(forall<i: Int> 0 <= i && i < self.snaps@.len() && i != slot@
              ==> (^self).snaps@[i] == self.snaps@[i])]
    pub fn snap_move_back(&mut self, slot: usize, to: usize) {
        let v = std::mem::replace(&mut self.snaps[slot], None);
        self.user[to] = v;
    }

    /// Michelson execution writing the durable state between checkpoints
    /// (the "world changes" the snapshots protect against).
    #[check(terminates)]
    #[requires(p@ < self.user@.len())]
    #[ensures((^self).snaps@ == self.snaps@)]
    #[ensures((^self).user@.len() == self.user@.len())]
    #[ensures((^self).user@[p@] == Some(v))]
    #[ensures(forall<i: Int> 0 <= i && i < self.user@.len() && i != p@
              ==> (^self).user@[i] == self.user@[i])]
    pub fn user_write(&mut self, p: usize, v: Vec<u8>) {
        self.user[p] = Some(v);
    }
}

/// Byte-vector clone (audited stand-in for `Vec::clone`, whose derive-side
/// contract is not in creusot-std's covered surface).
#[check(terminates)]
#[ensures(result@ == v@)]
pub fn clone_bytes(v: &Vec<u8>) -> Vec<u8> {
    let mut out: Vec<u8> = Vec::new();
    let mut i: usize = 0;
    #[variant(v@.len() - i@)]
    #[invariant(i@ <= v@.len())]
    #[invariant(out@.len() == i@)]
    #[invariant(forall<j: Int> 0 <= j && j < i@ ==> out@[j] == v@[j])]
    while i < v.len() {
        out.push(v[i]);
        i += 1;
    }
    proof_assert!(out@.ext_eq(v@));
    out
}

// ===========================================================================
// The journal model.
// ===========================================================================

/// A pending revert target (`michelson_journal.rs:86-89`). The snapshot
/// path is its position in `snapshots` (prod stores
/// `indexed_path(position-at-creation, from)`; positions only shrink from
/// the end and grow by push, so the stored path index always equals the
/// current position — INV-J3, baked into the model as delta PJ2).
pub struct SnapshotEntry {
    pub from: usize,
}

/// Verbatim from `michelson_journal.rs:41-55`.
pub struct ExternalCheckpoint {
    pub snapshot_watermark: usize,
    pub receipt_count: usize,
    pub origination_index: u32,
}

/// CRAC receipt status (the model collapses prod's per-node
/// `AppliedOperation` tree to its top-level status — delta PJ3; prod's
/// `backtrack_receipt` walks the tree turning every `Applied` into
/// `BackTracked`, `michelson_journal.rs:28-39`).
pub enum RStatus {
    Applied,
    Failed,
    Backtracked,
}

/// A sequence-tagged receipt (prod: `(u64, AppliedOperation)`).
pub struct Tagged {
    pub seq: u64,
    pub status: RStatus,
}

pub struct MichelsonJournalModel {
    pub snapshots: Vec<SnapshotEntry>,
    pub external_checkpoints: Vec<ExternalCheckpoint>,
    pub pending: Vec<Tagged>,
    pub failed: Vec<Tagged>,
    pub backtracked: Vec<Tagged>,
    pub next_receipt_seq: u64,
    pub origination_index: u32,
}

// ---------------------------------------------------------------------------
// INV-J (spec § 3) as logic predicates.
// ---------------------------------------------------------------------------

#[logic(open)]
pub fn all_status(l: Seq<Tagged>, applied: bool, failed: bool, backtracked: bool) -> bool {
    pearlite! {
        forall<i: Int> 0 <= i && i < l.len() ==> match l[i].status {
            RStatus::Applied => applied,
            RStatus::Failed => failed,
            RStatus::Backtracked => backtracked,
        }
    }
}

/// Strictly increasing sequence tags (drain-time merge order, INV-J2).
#[logic(open)]
pub fn sorted_tags(l: Seq<Tagged>) -> bool {
    pearlite! {
        forall<i: Int, j: Int> 0 <= i && i < j && j < l.len()
            ==> l[i].seq@ < l[j].seq@
    }
}

/// Every tag below the next-to-assign counter (INV-J2).
#[logic(open)]
pub fn tags_below(l: Seq<Tagged>, n: u64) -> bool {
    pearlite! { forall<i: Int> 0 <= i && i < l.len() ==> l[i].seq@ < n@ }
}

/// Pairwise-distinct tags (the correct invariant for `backtracked`:
/// nested reverts migrate receipts out of order — the spec's original
/// "strictly increasing within each list" is FALSE for that list; prod
/// recovers order by sorting on `seq` at drain time).
#[logic(open)]
pub fn distinct_tags(l: Seq<Tagged>) -> bool {
    pearlite! {
        forall<i: Int, j: Int> 0 <= i && i < j && j < l.len()
            ==> l[i].seq@ != l[j].seq@
    }
}

/// No tag occurs in both lists (INV-J2 cross-list distinctness).
#[logic(open)]
pub fn tags_disjoint(a: Seq<Tagged>, b: Seq<Tagged>) -> bool {
    pearlite! {
        forall<i: Int, j: Int> 0 <= i && i < a.len() && 0 <= j && j < b.len()
            ==> a[i].seq@ != b[j].seq@
    }
}

/// INV-J1 (stack shape) + INV-J2 (receipt partition & tag discipline).
#[logic(open)]
pub fn inv_j(j: MichelsonJournalModel) -> bool {
    pearlite! {
        // J1: every checkpoint's boundaries are within the current state,
        // and boundaries are monotone along the stack.
        (forall<i: Int> 0 <= i && i < j.external_checkpoints@.len()
            ==> j.external_checkpoints@[i].snapshot_watermark@ <= j.snapshots@.len()
                && j.external_checkpoints@[i].receipt_count@ <= j.pending@.len()
                && j.external_checkpoints@[i].origination_index@ <= j.origination_index@)
        && (forall<i: Int, k: Int> 0 <= i && i < k && k < j.external_checkpoints@.len()
            ==> j.external_checkpoints@[i].snapshot_watermark@
                    <= j.external_checkpoints@[k].snapshot_watermark@
                && j.external_checkpoints@[i].receipt_count@
                    <= j.external_checkpoints@[k].receipt_count@
                && j.external_checkpoints@[i].origination_index@
                    <= j.external_checkpoints@[k].origination_index@)
        // J2: status partition…
        && all_status(j.pending@, true, false, false)
        && all_status(j.failed@, false, true, false)
        && all_status(j.backtracked@, false, false, true)
        // …and tag discipline.
        && sorted_tags(j.pending@) && sorted_tags(j.failed@)
        && distinct_tags(j.backtracked@)
        && tags_below(j.pending@, j.next_receipt_seq)
        && tags_below(j.failed@, j.next_receipt_seq)
        && tags_below(j.backtracked@, j.next_receipt_seq)
        && tags_disjoint(j.pending@, j.failed@)
        && tags_disjoint(j.pending@, j.backtracked@)
        && tags_disjoint(j.failed@, j.backtracked@)
    }
}

/// Journal↔host correspondence: every live snapshot slot is materialized
/// in the snap region and its revert target is a valid user path.
#[logic(open)]
pub fn linked(j: MichelsonJournalModel, h: ModelHost) -> bool {
    pearlite! {
        j.snapshots@.len() <= h.snaps@.len()
        && (forall<i: Int> 0 <= i && i < j.snapshots@.len()
            ==> h.snaps@[i] != None
                && j.snapshots@[i].from@ < h.user@.len())
    }
}

// ===========================================================================
// Journal methods — Michelson side.
// ===========================================================================

/// The `backtrack_receipt` transform (`michelson_journal.rs:28-39`),
/// collapsed to the status model: every node becomes `Backtracked`.
#[check(terminates)]
#[ensures(result.seq == t.seq)]
#[ensures(result.status == RStatus::Backtracked)]
pub fn backtrack_tagged(t: &Tagged) -> Tagged {
    Tagged {
        seq: t.seq,
        status: RStatus::Backtracked,
    }
}

impl MichelsonJournalModel {
    /// `MichelsonJournal::new` (operation hash out of scope here).
    #[check(terminates)]
    #[ensures(inv_j(result))]
    #[ensures(result.snapshots@.len() == 0 && result.external_checkpoints@.len() == 0
              && result.pending@.len() == 0 && result.failed@.len() == 0
              && result.backtracked@.len() == 0
              && result.next_receipt_seq@ == 0 && result.origination_index@ == 0)]
    pub fn new() -> Self {
        MichelsonJournalModel {
            snapshots: Vec::new(),
            external_checkpoints: Vec::new(),
            pending: Vec::new(),
            failed: Vec::new(),
            backtracked: Vec::new(),
            next_receipt_seq: 0,
            origination_index: 0,
        }
    }

    /// Verbatim from `michelson_journal.rs:298-304` (NAC-J1).
    #[check(terminates)]
    #[requires(inv_j(*self))]
    #[ensures(inv_j(^self))]
    #[ensures((^self).external_checkpoints@.len() == self.external_checkpoints@.len() + 1)]
    #[ensures(forall<i: Int> 0 <= i && i < self.external_checkpoints@.len()
              ==> (^self).external_checkpoints@[i] == self.external_checkpoints@[i])]
    #[ensures({
        let cp = (^self).external_checkpoints@[self.external_checkpoints@.len()];
        cp.snapshot_watermark@ == self.snapshots@.len()
        && cp.receipt_count@ == self.pending@.len()
        && cp.origination_index == self.origination_index
    })]
    #[ensures((^self).snapshots@ == self.snapshots@ && (^self).pending@ == self.pending@
              && (^self).failed@ == self.failed@ && (^self).backtracked@ == self.backtracked@
              && (^self).next_receipt_seq == self.next_receipt_seq
              && (^self).origination_index == self.origination_index)]
    pub fn push_external_checkpoint(&mut self) {
        self.external_checkpoints.push(ExternalCheckpoint {
            snapshot_watermark: self.snapshots.len(),
            receipt_count: self.pending.len(),
            origination_index: self.origination_index,
        });
    }

    /// `claim_receipt_seq` (`michelson_journal.rs:205-212`); the
    /// `checked_add().expect()` becomes an explicit precondition (NAC-J5's
    /// A4 resource bound: < 2^64 receipts per block).
    #[check(terminates)]
    #[requires(self.next_receipt_seq@ < u64::MAX@)]
    #[ensures(result == self.next_receipt_seq)]
    #[ensures((^self).next_receipt_seq@ == self.next_receipt_seq@ + 1)]
    #[ensures((^self).snapshots@ == self.snapshots@
              && (^self).external_checkpoints@ == self.external_checkpoints@
              && (^self).pending@ == self.pending@ && (^self).failed@ == self.failed@
              && (^self).backtracked@ == self.backtracked@
              && (^self).origination_index == self.origination_index)]
    fn claim_receipt_seq(&mut self) -> u64 {
        let seq = self.next_receipt_seq;
        // Patch PJ5: prod uses checked_add + expect; the precondition makes
        // the resource bound explicit instead of a runtime panic.
        self.next_receipt_seq = self.next_receipt_seq + 1;
        seq
    }

    /// `push_pending_crac_receipt` (`michelson_journal.rs:219-222`) —
    /// receipts entering `pending` are Applied (load-bearing for INV-J2).
    #[check(terminates)]
    #[requires(inv_j(*self))]
    #[requires(self.next_receipt_seq@ < u64::MAX@)]
    #[ensures(inv_j(^self))]
    #[ensures((^self).pending@.len() == self.pending@.len() + 1)]
    #[ensures(forall<i: Int> 0 <= i && i < self.pending@.len()
              ==> (^self).pending@[i] == self.pending@[i])]
    #[ensures((^self).pending@[self.pending@.len()].seq == self.next_receipt_seq
              && (^self).pending@[self.pending@.len()].status == RStatus::Applied)]
    #[ensures((^self).failed@ == self.failed@ && (^self).backtracked@ == self.backtracked@
              && (^self).snapshots@ == self.snapshots@
              && (^self).origination_index == self.origination_index)]
    #[ensures((^self).external_checkpoints@ == self.external_checkpoints@)]
    #[ensures((^self).next_receipt_seq@ == self.next_receipt_seq@ + 1)]
    pub fn push_pending_crac_receipt(&mut self) {
        let seq = self.claim_receipt_seq();
        self.pending.push(Tagged {
            seq,
            status: RStatus::Applied,
        });
    }

    /// `push_failed_crac_receipt` (`michelson_journal.rs:227-230`).
    #[check(terminates)]
    #[requires(inv_j(*self))]
    #[requires(self.next_receipt_seq@ < u64::MAX@)]
    #[ensures(inv_j(^self))]
    #[ensures((^self).failed@.len() == self.failed@.len() + 1)]
    #[ensures(forall<i: Int> 0 <= i && i < self.failed@.len()
              ==> (^self).failed@[i] == self.failed@[i])]
    #[ensures((^self).failed@[self.failed@.len()].seq == self.next_receipt_seq
              && (^self).failed@[self.failed@.len()].status == RStatus::Failed)]
    #[ensures((^self).pending@ == self.pending@ && (^self).backtracked@ == self.backtracked@
              && (^self).snapshots@ == self.snapshots@
              && (^self).origination_index == self.origination_index)]
    #[ensures((^self).external_checkpoints@ == self.external_checkpoints@)]
    #[ensures((^self).next_receipt_seq@ == self.next_receipt_seq@ + 1)]
    pub fn push_failed_crac_receipt(&mut self) {
        let seq = self.claim_receipt_seq();
        self.failed.push(Tagged {
            seq,
            status: RStatus::Failed,
        });
    }

    /// `checkpoint` (`michelson_journal.rs:449-465`): snapshot `from`'s
    /// subtree into the next slot and record the revert target. The
    /// `user[from] != None` precondition models prod's host error on
    /// copying a missing path (patch PJ6).
    #[check(terminates)]
    #[requires(inv_j(*self) && linked(*self, *host))]
    #[requires(from@ < host.user@.len())]
    #[requires(host.user@[from@] != None)]
    #[ensures(inv_j(^self) && linked(^self, ^host))]
    #[ensures(result@ == self.snapshots@.len())]
    #[ensures((^self).snapshots@.len() == self.snapshots@.len() + 1)]
    #[ensures(forall<i: Int> 0 <= i && i < self.snapshots@.len()
              ==> (^self).snapshots@[i] == self.snapshots@[i])]
    #[ensures((^self).snapshots@[self.snapshots@.len()].from == from)]
    #[ensures(opt_view((^host).snaps@[self.snapshots@.len()])
              == opt_view(host.user@[from@]))]
    #[ensures((^host).user@ == host.user@)]
    #[ensures(forall<i: Int> 0 <= i && i < host.snaps@.len() && i != self.snapshots@.len()
              ==> (^host).snaps@[i] == host.snaps@[i])]
    #[ensures((^self).external_checkpoints@ == self.external_checkpoints@
              && (^self).pending@ == self.pending@ && (^self).failed@ == self.failed@
              && (^self).backtracked@ == self.backtracked@
              && (^self).next_receipt_seq == self.next_receipt_seq
              && (^self).origination_index == self.origination_index)]
    pub fn checkpoint(&mut self, host: &mut ModelHost, from: usize) -> usize {
        let new_index = self.snapshots.len();
        host.snap_copy(from, new_index);
        self.snapshots.push(SnapshotEntry { from });
        new_index
    }

    /// `checkpoint_commit` (`michelson_journal.rs:471-484`): drop the
    /// snapshots above `checkpoint_index`, keeping the one **at** the index
    /// for the parent's potential revert. Patch PJ4: prod's front-to-back
    /// `drain` is rewritten as a back-to-front pop loop (same final state —
    /// the deleted slots are distinct).
    #[check(terminates)]
    #[requires(inv_j(*self) && linked(*self, *host))]
    // Caller discipline (implicit in prod's "Called by Michelson CRAC
    // logic"): the committed index must not undercut the newest EVM frame's
    // watermark, or INV-J1 would break. Made explicit by the proof.
    #[requires(self.external_checkpoints@.len() == 0
               || self.external_checkpoints@[self.external_checkpoints@.len() - 1]
                      .snapshot_watermark@ <= checkpoint_index@ + 1)]
    #[ensures(inv_j(^self) && linked(^self, ^host))]
    #[ensures({
        let start = if checkpoint_index@ + 1 <= self.snapshots@.len()
                    { checkpoint_index@ + 1 } else { self.snapshots@.len() };
        (^self).snapshots@ == self.snapshots@.subsequence(0, start)
        && (forall<i: Int> start <= i && i < self.snapshots@.len()
            ==> (^host).snaps@[i] == None)
        && (forall<i: Int> 0 <= i && i < host.snaps@.len()
              && !(start <= i && i < self.snapshots@.len())
            ==> (^host).snaps@[i] == host.snaps@[i])
    })]
    #[ensures((^host).user@ == host.user@)]
    #[ensures((^host).snaps@.len() == host.snaps@.len())]
    #[ensures((^self).external_checkpoints@ == self.external_checkpoints@
              && (^self).pending@ == self.pending@ && (^self).failed@ == self.failed@
              && (^self).backtracked@ == self.backtracked@
              && (^self).next_receipt_seq == self.next_receipt_seq
              && (^self).origination_index == self.origination_index)]
    pub fn checkpoint_commit(&mut self, host: &mut ModelHost, checkpoint_index: usize) {
        // `idx + 1 <= len` phrased as `idx < len` to avoid the usize
        // overflow VC on `idx + 1` (same value; prod's `.min()` form would
        // wrap at usize::MAX — unreachable there by construction).
        let start = if checkpoint_index < self.snapshots.len() {
            checkpoint_index + 1
        } else {
            self.snapshots.len()
        };
        let old_len = snapshot!(self.snapshots@.len());
        let old_snaps = snapshot!(host.snaps@);
        let old_self = snapshot!(self.snapshots@);
        let old_user = snapshot!(host.user@);
        proof_assert!(old_self.subsequence(0, self.snapshots@.len()).ext_eq(*old_self));
        #[variant(self.snapshots@.len() - start@)]
        #[invariant(start@ <= self.snapshots@.len() && self.snapshots@.len() <= *old_len)]
        #[invariant(self.snapshots@ == old_self.subsequence(0, self.snapshots@.len()))]
        #[invariant(host.snaps@.len() == old_snaps.len())]
        #[invariant(forall<i: Int> self.snapshots@.len() <= i && i < *old_len
                    ==> host.snaps@[i] == None)]
        #[invariant(forall<i: Int> 0 <= i && i < old_snaps.len()
                      && !(self.snapshots@.len() <= i && i < *old_len)
                    ==> host.snaps@[i] == old_snaps[i])]
        #[invariant(host.user@ == *old_user)]
        while self.snapshots.len() > start {
            let i = self.snapshots.len() - 1;
            host.snap_delete(i);
            self.snapshots.pop();
            proof_assert!(self.snapshots@
                .ext_eq(old_self.subsequence(0, self.snapshots@.len())));
        }
    }
}

impl MichelsonJournalModel {
    /// `checkpoint_revert` (`michelson_journal.rs:491-507`): drop the
    /// snapshots above `checkpoint_index`, then restore durable storage
    /// from the snapshot at the index (NAC-J3, Michelson side).
    #[check(terminates)]
    #[requires(inv_j(*self) && linked(*self, *host))]
    #[requires(checkpoint_index@ < self.snapshots@.len())]
    // Caller discipline, as for checkpoint_commit.
    #[requires(self.external_checkpoints@.len() == 0
               || self.external_checkpoints@[self.external_checkpoints@.len() - 1]
                      .snapshot_watermark@ <= checkpoint_index@)]
    #[ensures(inv_j(^self) && linked(^self, ^host))]
    #[ensures((^self).snapshots@ == self.snapshots@.subsequence(0, checkpoint_index@))]
    // The revert target gets the snapshotted subtree back…
    #[ensures((^host).user@.len() == host.user@.len())]
    #[ensures((^host).user@[self.snapshots@[checkpoint_index@].from@]
              == host.snaps@[checkpoint_index@])]
    // …and nothing else in the user region moves.
    #[ensures(forall<i: Int> 0 <= i && i < host.user@.len()
                && i != self.snapshots@[checkpoint_index@].from@
              ==> (^host).user@[i] == host.user@[i])]
    #[ensures((^host).snaps@.len() == host.snaps@.len())]
    #[ensures(forall<i: Int> checkpoint_index@ <= i && i < self.snapshots@.len()
              ==> (^host).snaps@[i] == None)]
    #[ensures(forall<i: Int> 0 <= i && i < host.snaps@.len()
                && !(checkpoint_index@ <= i && i < self.snapshots@.len())
              ==> (^host).snaps@[i] == host.snaps@[i])]
    #[ensures((^self).external_checkpoints@ == self.external_checkpoints@
              && (^self).pending@ == self.pending@ && (^self).failed@ == self.failed@
              && (^self).backtracked@ == self.backtracked@
              && (^self).next_receipt_seq == self.next_receipt_seq
              && (^self).origination_index == self.origination_index)]
    pub fn checkpoint_revert(&mut self, host: &mut ModelHost, checkpoint_index: usize) {
        let start = checkpoint_index + 1;
        let old_len = snapshot!(self.snapshots@.len());
        let old_snaps = snapshot!(host.snaps@);
        let old_self = snapshot!(self.snapshots@);
        let old_user = snapshot!(host.user@);
        proof_assert!(old_self.subsequence(0, self.snapshots@.len()).ext_eq(*old_self));
        #[variant(self.snapshots@.len() - start@)]
        #[invariant(start@ <= self.snapshots@.len() && self.snapshots@.len() <= *old_len)]
        #[invariant(self.snapshots@ == old_self.subsequence(0, self.snapshots@.len()))]
        #[invariant(host.snaps@.len() == old_snaps.len())]
        #[invariant(forall<i: Int> self.snapshots@.len() <= i && i < *old_len
                    ==> host.snaps@[i] == None)]
        #[invariant(forall<i: Int> 0 <= i && i < old_snaps.len()
                      && !(self.snapshots@.len() <= i && i < *old_len)
                    ==> host.snaps@[i] == old_snaps[i])]
        #[invariant(host.user@ == *old_user)]
        while self.snapshots.len() > start {
            let i = self.snapshots.len() - 1;
            host.snap_delete(i);
            self.snapshots.pop();
            proof_assert!(self.snapshots@
                .ext_eq(old_self.subsequence(0, self.snapshots@.len())));
        }
        if let Some(snap) = self.snapshots.pop() {
            host.snap_move_back(checkpoint_index, snap.from);
            proof_assert!(self.snapshots@
                .ext_eq(old_self.subsequence(0, checkpoint_index@)));
        }
    }
}
