//! Creusot spike — **NAC-J6: no withdrawal/outbox effect queued inside a
//! reverted CRAC frame ever reaches L1.** The L1-theft-class property
//! (a reverted-frame withdrawal that still fires is worse than any
//! intra-L2 atomicity break).
//!
//! **Source / model basis** (commit `968266fcd8`, confirmed by code
//! research): withdrawals are queued in the EVM `LayeredState`
//! (`tezosx-journal/src/layered_state.rs:141-143`) with a checkpoint
//! entry log (`EtherlinkEntry::PushWithdrawal`); `checkpoint_revert`
//! replays the log in reverse, **popping** each withdrawal
//! (`layered_state.rs:168-209`); `Journal::checkpoint_revert` drives it
//! (`revm/src/journal.rs:335-337`); only on commit does `Journal::finalize`
//! transfer survivors to the database (`journal.rs:397-403`), and the
//! outbox is flushed at block promotion (`block.rs:421`) — after all
//! transaction reverts are final.
//!
//! The model mirrors the entry-log discipline as a withdrawal vector with
//! a checkpoint stack of watermarks: revert truncates to the watermark
//! (behaviourally identical to the reverse-replay pop loop — delta PW1),
//! commit keeps. `finalize` returns exactly the survivors = what reaches
//! the L1 outbox. Withdrawals are modeled by an opaque id (PW2).

#![allow(unused)]
use creusot_std::prelude::*;

/// The EVM layered-state withdrawal queue + its checkpoint stack.
pub struct Layered {
    /// The live withdrawal queue (each entry = one outbox message id).
    pub withdrawals: Vec<u64>,
    /// Watermarks: `checkpoints[k]` = `withdrawals.len()` when frame `k`
    /// opened. Revert truncates back to the top watermark.
    pub checkpoints: Vec<usize>,
}

/// INV-W: watermarks are non-decreasing and never exceed the queue length
/// — the stack-shape invariant (mirrors INV-J1 for the journal).
#[logic(open)]
pub fn inv_w(l: Layered) -> bool {
    pearlite! {
        (forall<i: Int> 0 <= i && i < l.checkpoints@.len()
            ==> l.checkpoints@[i]@ <= l.withdrawals@.len())
        && (forall<i: Int, k: Int> 0 <= i && i < k && k < l.checkpoints@.len()
            ==> l.checkpoints@[i]@ <= l.checkpoints@[k]@)
    }
}

impl Layered {
    #[check(terminates)]
    #[ensures(inv_w(result) && result.withdrawals@.len() == 0
              && result.checkpoints@.len() == 0)]
    pub fn new() -> Self {
        Layered { withdrawals: Vec::new(), checkpoints: Vec::new() }
    }

    /// Open a frame (revm `checkpoint` → `layered_state` watermark).
    #[check(terminates)]
    #[requires(inv_w(*self))]
    #[ensures(inv_w(^self))]
    #[ensures((^self).withdrawals@ == self.withdrawals@)]
    #[ensures((^self).checkpoints@.len() == self.checkpoints@.len() + 1)]
    #[ensures(forall<i: Int> 0 <= i && i < self.checkpoints@.len()
              ==> (^self).checkpoints@[i] == self.checkpoints@[i])]
    #[ensures((^self).checkpoints@[self.checkpoints@.len()]@ == self.withdrawals@.len())]
    pub fn checkpoint(&mut self) {
        let wm = self.withdrawals.len();
        self.checkpoints.push(wm);
    }

    /// Queue a withdrawal inside the current frame.
    #[check(terminates)]
    #[requires(inv_w(*self))]
    #[ensures(inv_w(^self))]
    #[ensures((^self).withdrawals@ == self.withdrawals@.push_back(w))]
    #[ensures((^self).checkpoints@ == self.checkpoints@)]
    pub fn push_withdrawal(&mut self, w: u64) {
        self.withdrawals.push(w);
    }

    /// Commit the current frame: keep every queued withdrawal, pop the
    /// watermark (revm `checkpoint_commit`).
    #[check(terminates)]
    #[requires(inv_w(*self) && self.checkpoints@.len() > 0)]
    #[ensures(inv_w(^self))]
    #[ensures((^self).withdrawals@ == self.withdrawals@)]
    #[ensures((^self).checkpoints@
              == self.checkpoints@.subsequence(0, self.checkpoints@.len() - 1))]
    pub fn checkpoint_commit(&mut self) {
        self.checkpoints.pop();
    }

    /// Revert the current frame: truncate the queue back to the frame's
    /// watermark — every withdrawal queued in the frame is dropped
    /// (`layered_state.rs:168-209` reverse-replay; revm
    /// `checkpoint_revert`).
    #[check(terminates)]
    #[requires(inv_w(*self) && self.checkpoints@.len() > 0)]
    #[ensures(inv_w(^self))]
    #[ensures({
        let wm = self.checkpoints@[self.checkpoints@.len() - 1]@;
        (^self).withdrawals@ == self.withdrawals@.subsequence(0, wm)
    })]
    #[ensures((^self).checkpoints@
              == self.checkpoints@.subsequence(0, self.checkpoints@.len() - 1))]
    pub fn checkpoint_revert(&mut self) {
        let wm = self.checkpoints[self.checkpoints.len() - 1];
        let old = snapshot!(self.withdrawals@);
        let old_len = snapshot!(self.withdrawals@.len());
        proof_assert!(old.subsequence(0, self.withdrawals@.len()).ext_eq(*old));
        #[variant(self.withdrawals@.len())]
        #[invariant(wm@ <= self.withdrawals@.len() && self.withdrawals@.len() <= *old_len)]
        #[invariant(self.withdrawals@ == old.subsequence(0, self.withdrawals@.len()))]
        while self.withdrawals.len() > wm {
            self.withdrawals.pop();
            proof_assert!(self.withdrawals@
                .ext_eq(old.subsequence(0, self.withdrawals@.len())));
        }
        self.checkpoints.pop();
    }

    /// Finalize: the surviving queue is what reaches the L1 outbox
    /// (`Journal::finalize` → DB commit → `flush_queue` at block
    /// promotion). Only meaningful with the frame stack balanced (all
    /// frames committed or reverted).
    #[check(terminates)]
    #[ensures(result@ == self.withdrawals@)]
    pub fn finalize(&self) -> &Vec<u64> {
        &self.withdrawals
    }
}

/// Membership of a withdrawal id in a queue.
#[logic(open)]
pub fn contains(q: Seq<u64>, w: u64) -> bool {
    pearlite! { exists<i: Int> 0 <= i && i < q.len() && q[i] == w }
}

/// **NAC-J6 (single frame)**: a withdrawal queued inside a frame that
/// reverts is **not** in the finalized queue — it never reaches L1. Holds
/// whatever the queue held before the frame.
#[check(terminates)]
#[requires(inv_w(*l))]
#[requires(!contains(l.withdrawals@, w))]
#[ensures(inv_w(^l))]
#[ensures(!contains((^l).withdrawals@, w))]
#[ensures((^l).withdrawals@ == l.withdrawals@)]
pub fn theorem_j6_reverted_withdrawal_never_fires(l: &mut Layered, w: u64) {
    let before = snapshot!(l.withdrawals@);
    l.checkpoint();
    l.push_withdrawal(w);
    // ... arbitrary further activity in the frame could go here ...
    l.checkpoint_revert();
    // the frame's watermark was withdrawals.len() before the push, so the
    // revert truncates exactly the pushed withdrawal away.
    proof_assert!(l.withdrawals@.ext_eq(*before));
}

/// **NAC-J6 (committed sibling survives, reverted does not)**: in one
/// outer frame, a committed inner frame's withdrawal reaches finalize and
/// a reverted inner frame's does not — the two are independent.
#[check(terminates)]
#[requires(inv_w(*l))]
#[requires(l.withdrawals@.len() == 0 && l.checkpoints@.len() == 0)]
#[ensures(inv_w(^l))]
// the committed withdrawal survives…
#[ensures(contains((^l).withdrawals@, wc))]
// …the reverted one does not (given the two ids differ).
#[ensures(wr != wc ==> !contains((^l).withdrawals@, wr))]
pub fn theorem_j6_commit_survives_revert_drops(l: &mut Layered, wc: u64, wr: u64) {
    // inner frame A: queue wc, commit → kept.
    l.checkpoint();
    l.push_withdrawal(wc);
    l.checkpoint_commit();
    // inner frame B: queue wr, revert → dropped.
    l.checkpoint();
    l.push_withdrawal(wr);
    l.checkpoint_revert();
    proof_assert!(l.withdrawals@.len() == 1 && l.withdrawals@[0] == wc);
}

// ===========================================================================
// NAC-ALIAS-G8 — alias materialization is all-or-nothing in the frame.
// ===========================================================================
//
// **Grounded in master** (`b88d8af30d`, not the battle-test): on master the
// EVM alias is *staged in `layered_state`* —
//   `journal.evm.layered_state.create_alias(alias, Origin::Alias(...))`
// with the comment "The staged alias reverts with its EVM frame and flushes
// only at commit, so a failed parent leaves no durable state"
// (`tezosx-ethereum-runtime/src/lib.rs:700-705`). So a materialized alias is
// ONE staged entry in the same revert-scoped layer as withdrawals — the
// all-or-nothing property is the NAC-J6 mechanism applied to a single
// alias item, and no half-state (code-without-classification) is even
// representable because `create_alias` stages the whole alias atomically.
//
// The `Layered` model already captures exactly this (a staged item that
// reverts to the frame watermark); an alias materialization is modeled as
// one staged item (id), so the two theorems below are NAC-ALIAS-G8.

/// **NAC-ALIAS-G8 (materialization atomicity)**: an alias staged inside a
/// frame that reverts leaves **no** durable alias state — and because the
/// alias is staged as one atomic item (`create_alias`), no partial
/// materialization (code without classification) can survive either. Same
/// shape as the withdrawal theorem; named separately as the asset-safety
/// statement that a failed parent cannot brick or half-create a victim's
/// alias.
#[check(terminates)]
#[requires(inv_w(*l))]
#[requires(!contains(l.withdrawals@, alias))]
#[ensures(inv_w(^l))]
#[ensures(!contains((^l).withdrawals@, alias))]
#[ensures((^l).withdrawals@ == l.withdrawals@)]
pub fn theorem_g8_reverted_alias_leaves_no_state(l: &mut Layered, alias: u64) {
    let before = snapshot!(l.withdrawals@);
    l.checkpoint();
    // `create_alias`: stage the whole alias as one atomic item.
    l.push_withdrawal(alias);
    l.checkpoint_revert();
    proof_assert!(l.withdrawals@.ext_eq(*before));
}

/// **NAC-ALIAS-G8 (committed alias persists)**: an alias staged in a frame
/// that commits reaches finalize (becomes durable). With the reverted case
/// above, this is the full all-or-nothing: the alias is either entirely
/// durable or entirely absent — never half.
#[check(terminates)]
#[requires(inv_w(*l))]
#[requires(l.withdrawals@.len() == 0 && l.checkpoints@.len() == 0)]
#[ensures(inv_w(^l))]
#[ensures(contains((^l).withdrawals@, alias))]
pub fn theorem_g8_committed_alias_persists(l: &mut Layered, alias: u64) {
    l.checkpoint();
    l.push_withdrawal(alias);
    l.checkpoint_commit();
    proof_assert!(l.withdrawals@.len() == 1 && l.withdrawals@[0] == alias);
}

// ===========================================================================
// NAC-CREDIT — the inbound temporary credit is checkpoint-scoped.
// ===========================================================================
//
// **Grounded in master** (`b88d8af30d`): an inbound value-bearing CRAC
// credits the synthetic EVM sender *before* bytecode runs, so the callee
// can observe the balance in-frame — but the credit "lives behind a
// `journaled_state.checkpoint()`" (`revm/src/lib.rs:74-84`,
// `TransactionOrigin::CrossRuntime { credit }`). On a failed EVM result the
// checkpoint revert undoes it. So no durable/applied effect conditioned on
// the credit survives a failed frame. Modeled as a checkpoint-scoped
// balance: the credit is observable while the frame is open and gone after
// revert.

pub struct Balance {
    pub bal: u64,
    /// Watermark stack: saved balance at each open frame.
    pub saved: Vec<u64>,
}

#[logic(open)]
pub fn inv_bal(_b: Balance) -> bool { pearlite! { true } }

impl Balance {
    #[check(terminates)]
    #[ensures(result.bal@ == b0@ && result.saved@.len() == 0)]
    pub fn new(b0: u64) -> Self { Balance { bal: b0, saved: Vec::new() } }

    /// Open the inbound-CRAC frame (REVM `journaled_state.checkpoint()`):
    /// save the current balance.
    #[check(terminates)]
    #[ensures((^self).bal@ == self.bal@)]
    #[ensures((^self).saved@ == self.saved@.push_back(self.bal))]
    pub fn checkpoint(&mut self) { let b = self.bal; self.saved.push(b); }

    /// Apply the pre-execution credit (the callee can observe `bal` now).
    #[check(terminates)]
    #[requires(self.bal@ + amount@ <= u64::MAX@)]
    #[ensures((^self).bal@ == self.bal@ + amount@)]
    #[ensures((^self).saved@ == self.saved@)]
    pub fn credit(&mut self, amount: u64) { self.bal += amount; }

    /// Commit the frame: keep the balance, drop the saved watermark.
    #[check(terminates)]
    #[requires(self.saved@.len() > 0)]
    #[ensures((^self).bal@ == self.bal@)]
    #[ensures((^self).saved@ == self.saved@.subsequence(0, self.saved@.len() - 1))]
    pub fn checkpoint_commit(&mut self) { self.saved.pop(); }

    /// Revert the frame (failed EVM result): restore the saved balance —
    /// the credit is undone.
    #[check(terminates)]
    #[requires(self.saved@.len() > 0)]
    #[ensures((^self).bal@ == self.saved@[self.saved@.len() - 1]@)]
    #[ensures((^self).saved@ == self.saved@.subsequence(0, self.saved@.len() - 1))]
    pub fn checkpoint_revert(&mut self) {
        let b = self.saved[self.saved.len() - 1];
        self.bal = b;
        self.saved.pop();
    }
}

/// **NAC-CREDIT**: the inbound credit is observable in-frame but does not
/// survive a failed frame — after the frame reverts the balance is exactly
/// what it was before the credit, for any prior balance and any amount.
#[check(terminates)]
#[requires(b.bal@ + amount@ <= u64::MAX@)]
#[ensures((^b).bal@ == b.bal@)]
pub fn theorem_credit_does_not_survive_revert(b: &mut Balance, amount: u64) {
    let before = snapshot!(b.bal@);
    b.checkpoint();
    b.credit(amount);
    proof_assert!(b.bal@ == *before + amount@);   // callee observes it in-frame
    b.checkpoint_revert();
    proof_assert!(b.bal@ == *before);             // and it is gone after revert
}

/// **NAC-CREDIT (committed)**: if the inbound frame commits, the credit
/// stays — the value really crossed.
#[check(terminates)]
#[requires(b.bal@ + amount@ <= u64::MAX@ && b.saved@.len() == 0)]
#[ensures((^b).bal@ == b.bal@ + amount@)]
pub fn theorem_credit_survives_commit(b: &mut Balance, amount: u64) {
    b.checkpoint();
    b.credit(amount);
    b.checkpoint_commit();
}
