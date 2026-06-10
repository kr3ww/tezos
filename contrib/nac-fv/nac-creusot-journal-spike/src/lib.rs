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
#![recursion_limit = "512"]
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

/// An originated child address, modeled as the pair the digest is
/// computed from: prod derives `KT1 = digest_160(operation_hash ‖ index)`
/// (`michelson_journal.rs:148-154`). Making the address BE the pair makes
/// the A2 idealization (blake2b collision-freedom) structural: two model
/// addresses are equal iff their (seed, index) pairs are — exactly what A2
/// grants for the real digests.
pub struct ChildAddr {
    pub op_seed: u64,
    pub index: u32,
}

pub struct MichelsonJournalModel {
    pub snapshots: Vec<SnapshotEntry>,
    pub external_checkpoints: Vec<ExternalCheckpoint>,
    pub pending: Vec<Tagged>,
    pub failed: Vec<Tagged>,
    pub backtracked: Vec<Tagged>,
    pub next_receipt_seq: u64,
    pub origination_index: u32,
    /// Models `operation_hash` (set once at construction, never mutated;
    /// prod seeds it with blake2b(crac:<block>:<crac_id>) — see
    /// `TezosXJournal::new`). Seed-derivation uniqueness per
    /// (block, crac_id) is not modeled here (fidelity note PJ8).
    pub op_seed: u64,
    /// The children originated through this synthetic op whose durable
    /// state is **live** (not reverted). In prod this "list" is the
    /// originated KT1s' durable storage itself, which the snapshot
    /// mechanism reverts together with the origination-index rollback
    /// (`michelson_journal.rs:409-417`); the model keeps it explicit so
    /// uniqueness/reuse become provable statements (fidelity note PJ9).
    pub live_children: Vec<ChildAddr>,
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
        // INV-ORIG: live children carry this op's seed, indices strictly
        // increasing (hence pairwise distinct) and below the counter.
        && (forall<i: Int> 0 <= i && i < j.live_children@.len()
            ==> j.live_children@[i].op_seed == j.op_seed
                && j.live_children@[i].index@ < j.origination_index@)
        && (forall<i: Int, k: Int> 0 <= i && i < k && k < j.live_children@.len()
            ==> j.live_children@[i].index@ < j.live_children@[k].index@)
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
    /// `MichelsonJournal::new(operation_hash)`.
    #[check(terminates)]
    #[ensures(inv_j(result))]
    #[ensures(result.snapshots@.len() == 0 && result.external_checkpoints@.len() == 0
              && result.pending@.len() == 0 && result.failed@.len() == 0
              && result.backtracked@.len() == 0
              && result.next_receipt_seq@ == 0 && result.origination_index@ == 0
              && result.op_seed == op_seed && result.live_children@.len() == 0)]
    pub fn new(op_seed: u64) -> Self {
        MichelsonJournalModel {
            snapshots: Vec::new(),
            external_checkpoints: Vec::new(),
            pending: Vec::new(),
            failed: Vec::new(),
            backtracked: Vec::new(),
            next_receipt_seq: 0,
            origination_index: 0,
            op_seed,
            live_children: Vec::new(),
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
              && (^self).origination_index == self.origination_index
              && (^self).op_seed == self.op_seed
              && (^self).live_children@ == self.live_children@)]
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
              && (^self).origination_index == self.origination_index
              && (^self).op_seed == self.op_seed
              && (^self).live_children@ == self.live_children@)]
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
              && (^self).origination_index == self.origination_index
              && (^self).op_seed == self.op_seed
              && (^self).live_children@ == self.live_children@)]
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
              && (^self).origination_index == self.origination_index
              && (^self).op_seed == self.op_seed
              && (^self).live_children@ == self.live_children@)]
    #[ensures((^self).external_checkpoints@ == self.external_checkpoints@)]
    #[ensures((^self).next_receipt_seq@ == self.next_receipt_seq@ + 1)]
    pub fn push_failed_crac_receipt(&mut self) {
        let seq = self.claim_receipt_seq();
        self.failed.push(Tagged {
            seq,
            status: RStatus::Failed,
        });
    }

    /// One `CREATE_CONTRACT` through an inbound CRAC: the child address is
    /// derived from (operation hash, current index) and the counter
    /// advances (`michelson_journal.rs:148-162,261-284`; prod batches the
    /// counter write-back per call via `set_origination_index` — PJ9).
    #[check(terminates)]
    #[requires(inv_j(*self))]
    #[requires(self.origination_index@ < u32::MAX@)]
    #[ensures(inv_j(^self))]
    #[ensures(result.op_seed == self.op_seed && result.index == self.origination_index)]
    #[ensures((^self).origination_index@ == self.origination_index@ + 1)]
    #[ensures((^self).live_children@.len() == self.live_children@.len() + 1)]
    #[ensures(forall<i: Int> 0 <= i && i < self.live_children@.len()
              ==> (^self).live_children@[i] == self.live_children@[i])]
    #[ensures((^self).live_children@[self.live_children@.len()].op_seed == self.op_seed
              && (^self).live_children@[self.live_children@.len()].index
                  == self.origination_index)]
    #[ensures((^self).snapshots@ == self.snapshots@
              && (^self).external_checkpoints@ == self.external_checkpoints@
              && (^self).pending@ == self.pending@ && (^self).failed@ == self.failed@
              && (^self).backtracked@ == self.backtracked@
              && (^self).next_receipt_seq == self.next_receipt_seq
              && (^self).op_seed == self.op_seed)]
    pub fn originate(&mut self) -> ChildAddr {
        let index = self.origination_index;
        self.origination_index = index + 1;
        self.live_children.push(ChildAddr {
            op_seed: self.op_seed,
            index,
        });
        ChildAddr {
            op_seed: self.op_seed,
            index,
        }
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
              && (^self).origination_index == self.origination_index
              && (^self).op_seed == self.op_seed
              && (^self).live_children@ == self.live_children@)]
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
              && (^self).origination_index == self.origination_index
              && (^self).op_seed == self.op_seed
              && (^self).live_children@ == self.live_children@)]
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
              && (^self).origination_index == self.origination_index
              && (^self).op_seed == self.op_seed
              && (^self).live_children@ == self.live_children@)]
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

// ===========================================================================
// Journal methods — EVM-frame side (NAC-J3/J4 proper + the H-0189 fallback).
// ===========================================================================

impl MichelsonJournalModel {
    /// `commit_frame` (`michelson_journal.rs:356-382`), **total contract**:
    /// the `unwrap_or(default checkpoint)` fallback (battle-test H-0189) is
    /// part of the postcondition instead of being silently absorbed — on an
    /// empty checkpoint stack the drain boundary collapses to 0 and every
    /// snapshot is discarded.
    #[check(terminates)]
    #[requires(inv_j(*self) && linked(*self, *host))]
    #[ensures(inv_j(^self) && linked(^self, ^host))]
    #[ensures({
        let n = self.external_checkpoints@.len();
        let wm = if n == 0 { 0 } else { self.external_checkpoints@[n - 1].snapshot_watermark@ };
        let drain_from = if n <= 1 { wm }
                         else if wm + 1 <= self.snapshots@.len() { wm + 1 }
                         else { self.snapshots@.len() };
        (^self).external_checkpoints@.len() == (if n == 0 { 0 } else { n - 1 })
        && (forall<i: Int> 0 <= i && i < (^self).external_checkpoints@.len()
            ==> (^self).external_checkpoints@[i] == self.external_checkpoints@[i])
        && (^self).snapshots@ == self.snapshots@.subsequence(0, drain_from)
        && (forall<i: Int> drain_from <= i && i < self.snapshots@.len()
            ==> (^host).snaps@[i] == None)
        && (forall<i: Int> 0 <= i && i < host.snaps@.len()
              && !(drain_from <= i && i < self.snapshots@.len())
            ==> (^host).snaps@[i] == host.snaps@[i])
    })]
    #[ensures((^host).user@ == host.user@)]
    #[ensures((^host).snaps@.len() == host.snaps@.len())]
    // Commit keeps every receipt, the origination index and the children
    // (NAC-J4).
    #[ensures((^self).pending@ == self.pending@ && (^self).failed@ == self.failed@
              && (^self).backtracked@ == self.backtracked@
              && (^self).next_receipt_seq == self.next_receipt_seq
              && (^self).origination_index == self.origination_index
              && (^self).op_seed == self.op_seed
              && (^self).live_children@ == self.live_children@)]
    pub fn commit_frame(&mut self, host: &mut ModelHost) {
        let checkpoint = match self.external_checkpoints.pop() {
            Some(c) => c,
            None => ExternalCheckpoint {
                snapshot_watermark: 0,
                receipt_count: 0,
                origination_index: 0,
            },
        };
        let _ = checkpoint.origination_index;
        let drain_from = if self.external_checkpoints.len() == 0 {
            checkpoint.snapshot_watermark
        } else if checkpoint.snapshot_watermark < self.snapshots.len() {
            // Patch PJ7: prod's `(wm + 1).min(len)` phrased without the
            // usize-overflow on `wm + 1` (same value).
            checkpoint.snapshot_watermark + 1
        } else {
            self.snapshots.len()
        };
        let old_len = snapshot!(self.snapshots@.len());
        let old_snaps = snapshot!(host.snaps@);
        let old_self = snapshot!(self.snapshots@);
        let old_user = snapshot!(host.user@);
        proof_assert!(old_self.subsequence(0, self.snapshots@.len()).ext_eq(*old_self));
        #[variant(self.snapshots@.len() - drain_from@)]
        #[invariant(drain_from@ <= self.snapshots@.len() && self.snapshots@.len() <= *old_len)]
        #[invariant(self.snapshots@ == old_self.subsequence(0, self.snapshots@.len()))]
        #[invariant(host.snaps@.len() == old_snaps.len())]
        #[invariant(forall<i: Int> self.snapshots@.len() <= i && i < *old_len
                    ==> host.snaps@[i] == None)]
        #[invariant(forall<i: Int> 0 <= i && i < old_snaps.len()
                      && !(self.snapshots@.len() <= i && i < *old_len)
                    ==> host.snaps@[i] == old_snaps[i])]
        #[invariant(host.user@ == *old_user)]
        while self.snapshots.len() > drain_from {
            let i = self.snapshots.len() - 1;
            host.snap_delete(i);
            self.snapshots.pop();
            proof_assert!(self.snapshots@
                .ext_eq(old_self.subsequence(0, self.snapshots@.len())));
        }
    }

    /// `revert_frame` (`michelson_journal.rs:397-443`), **total contract**
    /// (NAC-J3): pops the frame's checkpoint (H-0189 fallback = the origin
    /// checkpoint), rolls the origination index back, migrates the frame's
    /// pending receipts to `backtracked` (order- and seq-preserving,
    /// `failed` untouched), and restores durable storage from the
    /// watermark snapshot.
    #[check(terminates)]
    #[requires(inv_j(*self) && linked(*self, *host))]
    #[ensures(inv_j(^self) && linked(^self, ^host))]
    #[ensures({
        let n = self.external_checkpoints@.len();
        let wm = if n == 0 { 0 } else { self.external_checkpoints@[n - 1].snapshot_watermark@ };
        let rc = if n == 0 { 0 } else { self.external_checkpoints@[n - 1].receipt_count@ };
        let oi = if n == 0 { 0u32 } else { self.external_checkpoints@[n - 1].origination_index };
        // Stack pop (fallback: stays empty).
        (^self).external_checkpoints@.len() == (if n == 0 { 0 } else { n - 1 })
        && (forall<i: Int> 0 <= i && i < (^self).external_checkpoints@.len()
            ==> (^self).external_checkpoints@[i] == self.external_checkpoints@[i])
        // Origination rollback (frees CREATE_CONTRACT slots).
        && (^self).origination_index == oi
        // Receipt migration: pending truncated to the checkpoint count…
        && (^self).pending@ == self.pending@.subsequence(0, rc)
        // …the frame's entries land in backtracked, order and seq kept,
        // every status Backtracked…
        && (^self).backtracked@.len() == self.backtracked@.len() + (self.pending@.len() - rc)
        && (forall<i: Int> 0 <= i && i < self.backtracked@.len()
            ==> (^self).backtracked@[i] == self.backtracked@[i])
        && (forall<i: Int> self.backtracked@.len() <= i && i < (^self).backtracked@.len()
            ==> (^self).backtracked@[i].seq
                    == self.pending@[rc + (i - self.backtracked@.len())].seq
                && (^self).backtracked@[i].status == RStatus::Backtracked)
        // …and failed receipts are NOT subject to revert (H-0173 clause).
        && (^self).failed@ == self.failed@
        && (^self).next_receipt_seq == self.next_receipt_seq
        // Store restoration at the watermark.
        && (if wm < self.snapshots@.len() {
                (^self).snapshots@ == self.snapshots@.subsequence(0, wm)
                && (^host).user@[self.snapshots@[wm].from@] == host.snaps@[wm]
                && (forall<i: Int> 0 <= i && i < host.user@.len()
                      && i != self.snapshots@[wm].from@
                    ==> (^host).user@[i] == host.user@[i])
                && (forall<i: Int> wm <= i && i < self.snapshots@.len()
                    ==> (^host).snaps@[i] == None)
                && (forall<i: Int> 0 <= i && i < host.snaps@.len()
                      && !(wm <= i && i < self.snapshots@.len())
                    ==> (^host).snaps@[i] == host.snaps@[i])
            } else {
                (^self).snapshots@ == self.snapshots@
                && (^host).user@ == host.user@
                && (^host).snaps@ == host.snaps@
            })
    })]
    #[ensures((^host).user@.len() == host.user@.len())]
    #[ensures((^host).snaps@.len() == host.snaps@.len())]
    // Children rollback: exactly the records at or above the restored
    // origination index are dropped — their durable state is inside the
    // reverted subtree (prod comment michelson_journal.rs:409-417); the
    // freed indices become reusable (H-0095), soundly, because no live
    // record survives for them.
    #[ensures({
        let n = self.external_checkpoints@.len();
        let oi = if n == 0 { 0 } else { self.external_checkpoints@[n - 1].origination_index@ };
        (^self).live_children@.len() <= self.live_children@.len()
        && (forall<i: Int> 0 <= i && i < (^self).live_children@.len()
            ==> (^self).live_children@[i] == self.live_children@[i]
                && self.live_children@[i].index@ < oi)
        && (forall<i: Int> (^self).live_children@.len() <= i && i < self.live_children@.len()
            ==> self.live_children@[i].index@ >= oi)
    })]
    #[ensures((^self).op_seed == self.op_seed)]
    pub fn revert_frame(&mut self, host: &mut ModelHost) {
        let checkpoint = match self.external_checkpoints.pop() {
            Some(c) => c,
            None => ExternalCheckpoint {
                snapshot_watermark: 0,
                receipt_count: 0,
                origination_index: 0,
            },
        };
        self.origination_index = checkpoint.origination_index;
        // Drop the child records freed by the index rollback (sorted by
        // index, so a back-to-front pop-while suffices).
        let old_children = snapshot!(self.live_children@);
        proof_assert!(old_children.subsequence(0, self.live_children@.len())
            .ext_eq(*old_children));
        #[variant(self.live_children@.len())]
        #[invariant(self.live_children@.len() <= old_children.len())]
        #[invariant(self.live_children@
            == old_children.subsequence(0, self.live_children@.len()))]
        #[invariant(forall<i: Int> self.live_children@.len() <= i && i < old_children.len()
            ==> old_children[i].index@ >= checkpoint.origination_index@)]
        while self.live_children.len() > 0
            && self.live_children[self.live_children.len() - 1].index
                >= checkpoint.origination_index
        {
            self.live_children.pop();
            proof_assert!(forall<i: Int> 0 <= i && i < self.live_children@.len()
                ==> self.live_children@[i] == old_children[i]);
            proof_assert!(self.live_children@
                .ext_eq(old_children.subsequence(0, self.live_children@.len())));
        }
        // Sorted + last-below-threshold ⟹ every kept child is below the
        // restored counter (feeds the INV-ORIG re-establishment).
        proof_assert!(self.live_children@.len() == 0
            || self.live_children@[self.live_children@.len() - 1].index@
                < checkpoint.origination_index@);
        proof_assert!(forall<i: Int> 0 <= i && i < self.live_children@.len()
            ==> self.live_children@[i].index@ < self.origination_index@);
        // Receipt migration (patch PJ4: prod's drain+transform+push,
        // rewritten as an order-preserving copy loop + truncation).
        let rc = checkpoint.receipt_count;
        let old_pending = snapshot!(self.pending@);
        let old_back = snapshot!(self.backtracked@);
        let mut k = rc;
        #[variant(self.pending@.len() - k@)]
        #[invariant(rc@ <= k@ && k@ <= self.pending@.len())]
        #[invariant(self.pending@ == *old_pending)]
        #[invariant(self.backtracked@.len() == old_back.len() + (k@ - rc@))]
        #[invariant(forall<i: Int> 0 <= i && i < old_back.len()
                    ==> self.backtracked@[i] == old_back[i])]
        #[invariant(forall<i: Int> old_back.len() <= i && i < self.backtracked@.len()
                    ==> self.backtracked@[i].seq == old_pending[rc@ + (i - old_back.len())].seq
                        && self.backtracked@[i].status == RStatus::Backtracked)]
        while k < self.pending.len() {
            let migrated = backtrack_tagged(&self.pending[k]);
            self.backtracked.push(migrated);
            k += 1;
        }
        proof_assert!(old_pending.subsequence(0, self.pending@.len())
            .ext_eq(*old_pending));
        #[variant(self.pending@.len() - rc@)]
        #[invariant(self.pending@.len() <= old_pending.len())]
        #[invariant(self.pending@ == old_pending.subsequence(0, self.pending@.len()))]
        #[invariant(rc@ <= self.pending@.len())]
        while self.pending.len() > rc {
            self.pending.pop();
            proof_assert!(forall<i: Int> 0 <= i && i < self.pending@.len()
                ==> self.pending@[i] == old_pending[i]);
            proof_assert!(self.pending@
                .ext_eq(old_pending.subsequence(0, self.pending@.len())));
        }
        proof_assert!(self.pending@.ext_eq(old_pending.subsequence(0, rc@)));
        // Snapshot handling (prod michelson_journal.rs:433-442).
        let wm = checkpoint.snapshot_watermark;
        // INV-J re-establishment hops (shared by both exits).
        proof_assert!(all_status(self.backtracked@, false, false, true));
        proof_assert!(distinct_tags(self.backtracked@));
        proof_assert!(tags_disjoint(self.pending@, self.backtracked@));
        proof_assert!(tags_disjoint(self.failed@, self.backtracked@));
        proof_assert!(tags_disjoint(self.pending@, self.failed@));
        proof_assert!(sorted_tags(self.pending@));
        if wm >= self.snapshots.len() {
            proof_assert!(inv_j(*self));
            return;
        }
        let old_len = snapshot!(self.snapshots@.len());
        let old_snaps = snapshot!(host.snaps@);
        let old_self = snapshot!(self.snapshots@);
        let old_user = snapshot!(host.user@);
        proof_assert!(old_self.subsequence(0, self.snapshots@.len()).ext_eq(*old_self));
        #[variant(self.snapshots@.len() - wm@)]
        #[invariant(wm@ + 1 <= self.snapshots@.len() && self.snapshots@.len() <= *old_len)]
        #[invariant(self.snapshots@ == old_self.subsequence(0, self.snapshots@.len()))]
        #[invariant(host.snaps@.len() == old_snaps.len())]
        #[invariant(forall<i: Int> self.snapshots@.len() <= i && i < *old_len
                    ==> host.snaps@[i] == None)]
        #[invariant(forall<i: Int> 0 <= i && i < old_snaps.len()
                      && !(self.snapshots@.len() <= i && i < *old_len)
                    ==> host.snaps@[i] == old_snaps[i])]
        #[invariant(host.user@ == *old_user)]
        while self.snapshots.len() > wm + 1 {
            let i = self.snapshots.len() - 1;
            host.snap_delete(i);
            self.snapshots.pop();
            proof_assert!(self.snapshots@
                .ext_eq(old_self.subsequence(0, self.snapshots@.len())));
        }
        proof_assert!(self.snapshots@.len() == wm@ + 1);
        proof_assert!(forall<i: Int> 0 <= i && i < self.snapshots@.len()
            ==> self.snapshots@[i] == old_self[i]);
        if let Some(snap) = self.snapshots.pop() {
            proof_assert!(forall<i: Int> 0 <= i && i < self.snapshots@.len()
                ==> self.snapshots@[i] == old_self[i]);
            proof_assert!(self.snapshots@.len() == wm@);
            proof_assert!(self.snapshots@
                .ext_eq(old_self.subsequence(0, wm@)));
            host.snap_move_back(wm, snap.from);
        }
        proof_assert!(inv_j(*self));
    }
}

// ===========================================================================
// Theorems.
// ===========================================================================

/// **H-0189, as a theorem.** Calling `revert_frame` with no open external
/// checkpoint (the `unwrap_or(default)` fallback, `michelson_journal.rs:
/// 401-408`) silently reverts to the journal's origin: every applied CRAC
/// receipt of the whole journal era is wiped to `backtracked`, the
/// origination index is zeroed, every snapshot is consumed, and the
/// durable state rolls back to the very first snapshot. An unbalanced
/// stack is a kernel bug; this pins exactly how destructive the silent
/// fallback is.
#[check(terminates)]
#[requires(inv_j(*j) && linked(*j, *host))]
#[requires(j.external_checkpoints@.len() == 0)]
#[requires(j.snapshots@.len() > 0)]
#[ensures((^j).pending@.len() == 0)]
#[ensures((^j).backtracked@.len() == j.backtracked@.len() + j.pending@.len())]
#[ensures((^j).origination_index@ == 0)]
#[ensures((^j).snapshots@.len() == 0)]
#[ensures((^host).user@[j.snapshots@[0].from@] == host.snaps@[0])]
pub fn theorem_h0189_unbalanced_revert_wipes(
    j: &mut MichelsonJournalModel,
    host: &mut ModelHost,
) {
    j.revert_frame(host);
}

/// **US-1, as a theorem** (∀-quantified version of prod's
/// `test_us1_evm_calls_mich_failwith`, `michelson_journal.rs:534-556`):
/// an EVM frame opens, a Michelson callee checkpoints the world, writes,
/// then FAILWITHs (`checkpoint_revert`); the EVM caller catches and
/// commits. The world subtree is back byte-for-byte — for **every**
/// initial journal/store state and **every** written value, not just the
/// unit test's `v0`/`vb`.
#[check(terminates)]
#[requires(inv_j(*j) && linked(*j, *host))]
#[requires(from@ < host.user@.len())]
#[requires(host.user@[from@] != None)]
#[ensures(inv_j(^j) && linked(^j, ^host))]
#[ensures(opt_view((^host).user@[from@]) == opt_view(host.user@[from@]))]
#[ensures(forall<i: Int> 0 <= i && i < host.user@.len() && i != from@
          ==> (^host).user@[i] == host.user@[i])]
#[ensures((^host).user@.len() == host.user@.len())]
#[ensures((^j).pending@ == j.pending@ && (^j).failed@ == j.failed@
          && (^j).backtracked@ == j.backtracked@
          && (^j).origination_index == j.origination_index)]
pub fn theorem_us1_catch_restores_world(
    j: &mut MichelsonJournalModel,
    host: &mut ModelHost,
    from: usize,
    vb: Vec<u8>,
) {
    // A enters: external checkpoint at the current boundary.
    j.push_external_checkpoint();
    // B starts: snapshot the world, then B writes.
    let idx = j.checkpoint(host, from);
    host.user_write(from, vb);
    // B FAILWITH: its frame reverts; the world is restored.
    j.checkpoint_revert(host, idx);
    // A catches: nothing left in A's frame, commit is a no-op.
    j.commit_frame(host);
}

/// **The snapshot-path-constancy constraint is load-bearing** (companion
/// to battle-test H-0122, which established that prod snapshots the single
/// root `/tez/tez_accounts`). The journal mechanism itself accepts a
/// per-snapshot `from_path`, but `revert_frame` `store_move`s **only the
/// watermark snapshot** and deletes the rest. Proven consequence: if two
/// CRACs in one EVM frame ever snapshot **different** subtrees (both
/// committed Michelson-side, as prod does), the frame revert restores the
/// first subtree and **silently keeps the second subtree's writes** — its
/// snapshot is discarded unrestored. Not reachable today (every prod
/// `checkpoint` uses the one `TEZ_TEZ_ACCOUNTS` root; the other context
/// root is test-only), but any future second snapshot root breaks EVM
/// revert atomicity exactly like this.
#[check(terminates)]
#[requires(inv_j(*j) && linked(*j, *host))]
#[requires(j.external_checkpoints@.len() == 0)]
#[requires(j.snapshots@.len() == 0)]
#[requires(pa@ < host.user@.len() && pb@ < host.user@.len() && pa@ != pb@)]
#[requires(host.user@[pa@] != None && host.user@[pb@] != None)]
// The first subtree is restored to its pre-frame value…
#[ensures(opt_view((^host).user@[pa@]) == opt_view(host.user@[pa@]))]
// …but the second subtree KEEPS the in-frame write: vb survives the revert.
#[ensures((^host).user@[pb@] == Some(vb))]
#[ensures(inv_j(^j) && linked(^j, ^host))]
pub fn theorem_multi_path_revert_gap(
    j: &mut MichelsonJournalModel,
    host: &mut ModelHost,
    pa: usize,
    pb: usize,
    va: Vec<u8>,
    vb: Vec<u8>,
) {
    // EVM frame opens.
    j.push_external_checkpoint();
    // CRAC 1: snapshot subtree A, write it, commit (snapshot kept for the
    // parent's potential revert — prod checkpoint_commit semantics).
    let idx_a = j.checkpoint(host, pa);
    host.user_write(pa, va);
    j.checkpoint_commit(host, idx_a);
    // CRAC 2: snapshot a DIFFERENT subtree B, write it, commit.
    let idx_b = j.checkpoint(host, pb);
    host.user_write(pb, vb);
    j.checkpoint_commit(host, idx_b);
    // EVM frame reverts: only the watermark snapshot (A) is moved back;
    // B's snapshot is deleted without restoration.
    j.revert_frame(host);
}

// ===========================================================================
// J-COMPOSE, step 1 — the frame-capital invariant and flat traces.
// ===========================================================================

/// **The frame-capital invariant** — the semantic heart of the journal
/// design, made explicit. Inside an open frame whose watermark is `wm` and
/// whose entry value of the (constancy, A7) path `p` was `v`:
/// either nothing was snapshotted yet in this frame era and the live value
/// still **is** `v`, or the watermark snapshot holds `v` (the
/// "restoration capital") and its recorded revert target is `p`.
/// `revert_frame` then restores `v` in both cases; every journal
/// operation below preserves the predicate.
#[logic(open)]
pub fn frame_capital(
    j: MichelsonJournalModel,
    h: ModelHost,
    p: Int,
    wm: Int,
    v: Option<Seq<u8>>,
) -> bool {
    pearlite! {
        if j.snapshots@.len() == wm {
            opt_view(h.user@[p]) == v
        } else {
            j.snapshots@.len() > wm
            && opt_view(h.snaps@[wm]) == v
            && j.snapshots@[wm].from@ == p
        }
    }
}

/// One Michelson CRAC over the constancy path: snapshot, execute (one
/// write), then commit or revert its own pair — exactly prod's
/// `cross_runtime_transfer` bracketing. The caller-discipline
/// preconditions of `checkpoint_commit`/`checkpoint_revert` are
/// **discharged by proof** here (no hand-audited assumption left inside
/// the harness).
#[check(terminates)]
#[requires(inv_j(*j) && linked(*j, *host))]
#[requires(p@ < host.user@.len())]
#[requires(host.user@[p@] != None)]
#[requires(j.external_checkpoints@.len() > 0)]
#[requires({
    let wm = j.external_checkpoints@[j.external_checkpoints@.len() - 1].snapshot_watermark@;
    wm <= j.snapshots@.len() && frame_capital(*j, *host, p@, wm, *v)
})]
#[ensures(inv_j(^j) && linked(^j, ^host))]
#[ensures({
    let wm = j.external_checkpoints@[j.external_checkpoints@.len() - 1].snapshot_watermark@;
    frame_capital(^j, ^host, p@, wm, *v)
    && (^j).snapshots@.len() >= j.snapshots@.len()
})]
// Frames for everything the outer induction will rely on:
#[ensures((^j).external_checkpoints@ == j.external_checkpoints@)]
#[ensures((^j).pending@ == j.pending@ && (^j).failed@ == j.failed@
          && (^j).backtracked@ == j.backtracked@
          && (^j).origination_index == j.origination_index)]
#[ensures(forall<i: Int> 0 <= i && i < j.snapshots@.len()
          && i < (^j).snapshots@.len() ==> (^j).snapshots@[i] == j.snapshots@[i])]
#[ensures((^host).user@.len() == host.user@.len())]
#[ensures(forall<i: Int> 0 <= i && i < host.user@.len() && i != p@
          ==> (^host).user@[i] == host.user@[i])]
#[ensures((^host).user@[p@] != None)]
#[ensures(forall<i: Int>
          0 <= i && i < j.external_checkpoints@[j.external_checkpoints@.len() - 1]
              .snapshot_watermark@
          && i < host.snaps@.len()
          ==> (^host).snaps@[i] == host.snaps@[i])]
pub fn run_crac(
    j: &mut MichelsonJournalModel,
    host: &mut ModelHost,
    p: usize,
    value: Vec<u8>,
    succeed: bool,
    v: Snapshot<Option<Seq<u8>>>,
) {
    let idx = j.checkpoint(host, p);
    host.user_write(p, value);
    if succeed {
        j.checkpoint_commit(host, idx);
    } else {
        j.checkpoint_revert(host, idx);
    }
}

/// One flat trace element: a CRAC writing `value`, succeeding or failing.
pub struct CracOp {
    pub succeed: bool,
    pub value: Vec<u8>,
}

/// Run a flat sequence of CRACs inside the current frame. Preserves the
/// frame capital and every frame condition `run_crac` guarantees,
/// transitively.
#[check(terminates)]
#[requires(inv_j(*j) && linked(*j, *host))]
#[requires(p@ < host.user@.len())]
#[requires(host.user@[p@] != None)]
#[requires(j.external_checkpoints@.len() > 0)]
#[requires({
    let wm = j.external_checkpoints@[j.external_checkpoints@.len() - 1].snapshot_watermark@;
    wm <= j.snapshots@.len() && frame_capital(*j, *host, p@, wm, *v)
})]
#[ensures(inv_j(^j) && linked(^j, ^host))]
#[ensures({
    let wm = j.external_checkpoints@[j.external_checkpoints@.len() - 1].snapshot_watermark@;
    frame_capital(^j, ^host, p@, wm, *v)
    && (^j).snapshots@.len() >= j.snapshots@.len()
})]
#[ensures((^j).external_checkpoints@ == j.external_checkpoints@)]
#[ensures((^j).pending@ == j.pending@ && (^j).failed@ == j.failed@
          && (^j).backtracked@ == j.backtracked@
          && (^j).origination_index == j.origination_index)]
#[ensures(forall<i: Int> 0 <= i && i < j.snapshots@.len()
          && i < (^j).snapshots@.len() ==> (^j).snapshots@[i] == j.snapshots@[i])]
#[ensures((^host).user@.len() == host.user@.len())]
#[ensures(forall<i: Int> 0 <= i && i < host.user@.len() && i != p@
          ==> (^host).user@[i] == host.user@[i])]
#[ensures((^host).user@[p@] != None)]
#[ensures(forall<i: Int>
          0 <= i && i < j.external_checkpoints@[j.external_checkpoints@.len() - 1]
              .snapshot_watermark@
          && i < host.snaps@.len()
          ==> (^host).snaps@[i] == host.snaps@[i])]
pub fn run_flat_trace(
    j: &mut MichelsonJournalModel,
    host: &mut ModelHost,
    p: usize,
    ops: &Vec<CracOp>,
    v: Snapshot<Option<Seq<u8>>>,
) {
    let entry_cps = snapshot!(j.external_checkpoints@);
    let entry_pending = snapshot!(j.pending@);
    let entry_failed = snapshot!(j.failed@);
    let entry_back = snapshot!(j.backtracked@);
    let entry_orig = snapshot!(j.origination_index);
    let entry_snapshots = snapshot!(j.snapshots@);
    let entry_user = snapshot!(host.user@);
    let entry_snaps = snapshot!(host.snaps@);
    let mut k: usize = 0;
    #[variant(ops@.len() - k@)]
    #[invariant(k@ <= ops@.len())]
    #[invariant(inv_j(*j) && linked(*j, *host))]
    #[invariant(j.external_checkpoints@ == *entry_cps)]
    #[invariant(j.pending@ == *entry_pending && j.failed@ == *entry_failed
                && j.backtracked@ == *entry_back && j.origination_index == *entry_orig)]
    #[invariant(j.snapshots@.len() >= entry_snapshots.len())]
    #[invariant(forall<i: Int> 0 <= i && i < entry_snapshots.len()
                ==> j.snapshots@[i] == entry_snapshots[i])]
    #[invariant(host.user@.len() == entry_user.len())]
    #[invariant(forall<i: Int> 0 <= i && i < entry_user.len() && i != p@
                ==> host.user@[i] == entry_user[i])]
    #[invariant(host.user@[p@] != None)]
    #[invariant({
        let wm = j.external_checkpoints@[j.external_checkpoints@.len() - 1].snapshot_watermark@;
        wm <= j.snapshots@.len() && frame_capital(*j, *host, p@, wm, *v)
    })]
    #[invariant(forall<i: Int>
        0 <= i && i < j.external_checkpoints@[j.external_checkpoints@.len() - 1]
            .snapshot_watermark@
        && i < entry_snaps.len()
        ==> host.snaps@[i] == entry_snaps[i])]
    while k < ops.len() {
        let val = clone_bytes(&ops[k].value);
        let succeed = ops[k].succeed;
        run_crac(j, host, p, val, succeed, v);
        k += 1;
    }
}

/// **J-COMPOSE, flat case** — US-1 generalized from one CRAC to **any**
/// flat sequence of succeeding/failing CRACs inside one EVM frame: when
/// the frame reverts, the constancy path is back to its entry value,
/// byte for byte, whatever the sequence did.
#[check(terminates)]
#[requires(inv_j(*j) && linked(*j, *host))]
#[requires(p@ < host.user@.len())]
#[requires(host.user@[p@] != None)]
#[ensures(inv_j(^j) && linked(^j, ^host))]
#[ensures(opt_view((^host).user@[p@]) == opt_view(host.user@[p@]))]
#[ensures(forall<i: Int> 0 <= i && i < host.user@.len() && i != p@
          ==> (^host).user@[i] == host.user@[i])]
#[ensures((^host).user@.len() == host.user@.len())]
#[ensures((^j).pending@ == j.pending@ && (^j).failed@ == j.failed@
          && (^j).backtracked@ == j.backtracked@
          && (^j).origination_index == j.origination_index)]
pub fn theorem_flat_frame_revert(
    j: &mut MichelsonJournalModel,
    host: &mut ModelHost,
    p: usize,
    ops: &Vec<CracOp>,
) {
    let v = snapshot!(opt_view(host.user@[p@]));
    j.push_external_checkpoint();
    run_flat_trace(j, host, p, ops, v);
    proof_assert!(j.pending@
        .ext_eq(j.pending@.subsequence(0, j.pending@.len())));
    j.revert_frame(host);
}

// ===========================================================================
// J-COMPOSE, step 2 — nested frames (fuel-bounded recursion over a
// Box cons-list; Creusot rejects type recursion through Vec, same wall and
// same remedy as michelson-fv's `Code` lists).
// ===========================================================================

/// A well-nested trace, as a cons-list: a CRAC then the rest, or a nested
/// EVM frame (with its own sub-trace, closed by commit `true` / revert
/// `false`) then the rest. Nesting is structural, so every executed frame
/// is balanced by construction — exactly REVM's guarantee.
pub enum Trace {
    Done,
    Crac(bool, Vec<u8>, Box<Trace>),
    Frame(bool, Box<Trace>, Box<Trace>),
}

/// Run a trace inside the current frame, recursing with `fuel` covering
/// both length and depth (an exhausted-fuel tail is skipped — a skipped
/// tail is itself a valid trace truncation, so no generality is lost for
/// the restoration property). Preserves the frame capital and all frame
/// conditions; **every** checkpoint/commit/revert discipline precondition
/// along the way is discharged by proof. The contract is the induction
/// hypothesis — no loop invariants needed.
#[check(terminates)]
#[variant(fuel@)]
#[requires(inv_j(*j) && linked(*j, *host))]
#[requires(p@ < host.user@.len())]
#[requires(host.user@[p@] != None)]
#[requires(j.external_checkpoints@.len() > 0)]
#[requires({
    let wm = j.external_checkpoints@[j.external_checkpoints@.len() - 1].snapshot_watermark@;
    wm <= j.snapshots@.len() && frame_capital(*j, *host, p@, wm, *v)
})]
#[ensures(inv_j(^j) && linked(^j, ^host))]
#[ensures({
    let wm = j.external_checkpoints@[j.external_checkpoints@.len() - 1].snapshot_watermark@;
    frame_capital(^j, ^host, p@, wm, *v)
    && wm <= (^j).snapshots@.len()
})]
#[ensures((^j).external_checkpoints@ == j.external_checkpoints@)]
#[ensures((^j).pending@ == j.pending@ && (^j).failed@ == j.failed@
          && (^j).backtracked@ == j.backtracked@
          && (^j).origination_index == j.origination_index)]
#[ensures(forall<i: Int>
          0 <= i && i < j.external_checkpoints@[j.external_checkpoints@.len() - 1]
              .snapshot_watermark@
          && i < j.snapshots@.len() && i < (^j).snapshots@.len()
          ==> (^j).snapshots@[i] == j.snapshots@[i])]
#[ensures((^host).user@.len() == host.user@.len())]
#[ensures(forall<i: Int> 0 <= i && i < host.user@.len() && i != p@
          ==> (^host).user@[i] == host.user@[i])]
#[ensures((^host).user@[p@] != None)]
#[ensures(forall<i: Int>
          0 <= i && i < j.external_checkpoints@[j.external_checkpoints@.len() - 1]
              .snapshot_watermark@
          && i < host.snaps@.len()
          ==> (^host).snaps@[i] == host.snaps@[i])]
pub fn run_trace(
    fuel: u64,
    j: &mut MichelsonJournalModel,
    host: &mut ModelHost,
    p: usize,
    t: &Trace,
    v: Snapshot<Option<Seq<u8>>>,
) {
    if fuel == 0 {
        return;
    }
    match t {
        Trace::Done => {}
        Trace::Crac(succeed, value, rest) => {
            let val = clone_bytes(value);
            run_crac(j, host, p, val, *succeed, v);
            run_trace(fuel - 1, j, host, p, rest, v);
        }
        Trace::Frame(commit, sub, rest) => {
            let vg = snapshot!(opt_view(host.user@[p@]));
            j.push_external_checkpoint();
            run_trace(fuel - 1, j, host, p, sub, vg);
            if *commit {
                j.commit_frame(host);
            } else {
                proof_assert!(j.pending@
                    .ext_eq(j.pending@.subsequence(0, j.pending@.len())));
                j.revert_frame(host);
            }
            proof_assert!(j.external_checkpoints@.len() >= 1);
            run_trace(fuel - 1, j, host, p, rest, v);
        }
    }
}

/// **J-COMPOSE** — the bracketing theorem at arbitrary nesting depth:
/// open a frame, run ANY well-nested trace of CRACs and sub-frames
/// (committing or reverting, in any mix), then revert the frame — the
/// constancy path is restored to its entry value, byte for byte, no other
/// user path moves, and receipts/origination are untouched. US-1 is the
/// depth-1, length-1 instance; `theorem_flat_frame_revert` the depth-1
/// case.
#[check(terminates)]
#[requires(inv_j(*j) && linked(*j, *host))]
#[requires(p@ < host.user@.len())]
#[requires(host.user@[p@] != None)]
#[ensures(inv_j(^j) && linked(^j, ^host))]
#[ensures(opt_view((^host).user@[p@]) == opt_view(host.user@[p@]))]
#[ensures(forall<i: Int> 0 <= i && i < host.user@.len() && i != p@
          ==> (^host).user@[i] == host.user@[i])]
#[ensures((^host).user@.len() == host.user@.len())]
#[ensures((^j).pending@ == j.pending@ && (^j).failed@ == j.failed@
          && (^j).backtracked@ == j.backtracked@
          && (^j).origination_index == j.origination_index)]
pub fn theorem_jcompose_frame_revert(
    fuel: u64,
    j: &mut MichelsonJournalModel,
    host: &mut ModelHost,
    p: usize,
    t: &Trace,
) {
    let v = snapshot!(opt_view(host.user@[p@]));
    j.push_external_checkpoint();
    run_trace(fuel, j, host, p, t, v);
    proof_assert!(j.pending@
        .ext_eq(j.pending@.subsequence(0, j.pending@.len())));
    j.revert_frame(host);
}

// ===========================================================================
// NAC-ORIG theorems.
// ===========================================================================

/// **NAC-ORIG, uniqueness of live children**: under INV-J, no two live
/// originated children share an address (their indices are strictly
/// increasing, and the address is the (seed, index) pair).
#[logic]
#[requires(inv_j(j))]
#[ensures(forall<i: Int, k: Int> 0 <= i && i < k && k < j.live_children@.len()
          ==> !(j.live_children@[i].op_seed == j.live_children@[k].op_seed
                && j.live_children@[i].index == j.live_children@[k].index))]
pub fn lemma_live_children_unique(j: MichelsonJournalModel) {}

/// **NAC-ORIG / H-0095 — index reuse after revert is real, and safe.**
/// A child originated inside a reverted frame frees its index; the next
/// origination reuses it — `result.0` (reverted) and `result.1` (new)
/// have the SAME address. This is sound, not a collision: the reverted
/// child's record (and, by NAC-J3, its durable state) is gone, so the
/// live set never holds two children with one address
/// (`lemma_live_children_unique` still applies to the final state).
#[check(terminates)]
#[requires(inv_j(*j) && linked(*j, *host))]
#[requires(j.origination_index@ < u32::MAX@)]
#[ensures(inv_j(^j) && linked(^j, ^host))]
#[ensures(result.0.op_seed == result.1.op_seed && result.0.index == result.1.index)]
#[ensures((^j).live_children@.len() == j.live_children@.len() + 1)]
pub fn theorem_orig_index_reuse_after_revert(
    j: &mut MichelsonJournalModel,
    host: &mut ModelHost,
) -> (ChildAddr, ChildAddr) {
    j.push_external_checkpoint();
    let a = j.originate();
    j.revert_frame(host);
    let b = j.originate();
    (a, b)
}

/// **F-0017, as a theorem — why the `Default` operation hash is
/// production-unsafe.** Two synthetic operations seeded with the SAME
/// operation hash (e.g. `OperationHash::default()`'s 32 zero bytes,
/// `michelson_journal.rs:165-176`) originate **colliding** children at
/// equal indices — the historical "every CRAC-originated KT1 collapses
/// onto one address" bug class, reduced to seed reuse.
#[check(terminates)]
#[ensures(result.0.op_seed == result.1.op_seed && result.0.index == result.1.index)]
pub fn theorem_f0017_same_seed_collapse(seed: u64) -> (ChildAddr, ChildAddr) {
    let mut j1 = MichelsonJournalModel::new(seed);
    let mut j2 = MichelsonJournalModel::new(seed);
    let a = j1.originate();
    let b = j2.originate();
    (a, b)
}

/// **NAC-ORIG, cross-operation uniqueness**: distinct operation-hash
/// seeds give disjoint child-address spaces (the seed is part of the
/// address pair). Reduces cross-op uniqueness to the uniqueness of the
/// seed derivation `blake2b(crac:<block>:<crac_id>)` per (block, CRAC-ID)
/// — assumption PJ8 + A2.
#[check(terminates)]
#[requires(s1@ != s2@)]
#[ensures(result.0.op_seed != result.1.op_seed)]
pub fn theorem_distinct_seeds_distinct_children(s1: u64, s2: u64) -> (ChildAddr, ChildAddr) {
    let mut j1 = MichelsonJournalModel::new(s1);
    let mut j2 = MichelsonJournalModel::new(s2);
    let a = j1.originate();
    let b = j2.originate();
    (a, b)
}
