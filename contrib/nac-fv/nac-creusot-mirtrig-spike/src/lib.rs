//! NAC A13 — the MIR `FAILWITH` trigger reaches exactly the group
//! frame's revert pair (the *trigger* half of NAC-ATOM-2; the erasure
//! half is the proven journal machinery).
//!
//! Recopy of the control flow of `tezos_execution/src/lib.rs` on
//! master:
//!  - `execute_internal_operations` (`:374-540`): the per-group loop
//!    with the `failed` LATCH — once an internal operation fails, every
//!    later operation is pushed `Skipped` WITHOUT executing
//!    (`:440-446`); the failing one becomes `Failed`/`BackTracked`.
//!  - `cross_runtime_transfer` (`:1044-1121`): `transfer()` returns
//!    `Ok` even when internal operations FAILWITH (failures live only
//!    in receipts — the comment at `:1067-1071`); the trigger is the
//!    LAST-RECEIPT INSPECTION (`internal_receipts.last()
//!    .is_none_or(is_applied)`, `:1072-1074`), choosing
//!    `checkpoint_commit` or `checkpoint_revert` +
//!    `transform_result_backtrack` (`:1075-1105`).
//!
//! What this spike proves: the last-receipt inspection is a SOUND
//! trigger — `last == Applied ⟺ no failure in the group` — as a
//! consequence of the latch discipline, and the receipt list on the
//! revert path has exactly the RFC Example 4 shape
//! (`BackTracked* · Failed · Skipped*`). A13 then shrinks from
//! review-grounded to recopy faithfulness.
#![cfg_attr(not(creusot), allow(unused))]
use creusot_std::logic::{Int, Seq};
use creusot_std::prelude::*;

/// Internal-operation receipt status (prod: `ContentResult`).
/// (No derives — the campaign's DeepModel/ambiguity trap.)
pub enum RStat {
    Applied,
    Failed,
    BackTracked,
    Skipped,
}

/// Which side of the paired frame close ran (prod: `checkpoint_commit`
/// vs `checkpoint_revert` — the machinery itself is proven in the
/// journal/atom spikes; here we prove WHICH one the trigger picks).
pub enum Close {
    Commit,
    Revert,
}

/// First failure index, or `n` if none (the latch's denotation).
#[logic]
#[variant(n)]
pub fn ff(ops: Seq<bool>, n: Int) -> Int {
    pearlite! {
        if n <= 0 {
            0
        } else if ff(ops, n - 1) < n - 1 {
            ff(ops, n - 1)
        } else if ops[n - 1] {
            n
        } else {
            n - 1
        }
    }
}

#[logic]
#[variant(n)]
#[requires(0 <= n)]
#[ensures(0 <= ff(ops, n) && ff(ops, n) <= n)]
#[ensures(forall<i: Int> 0 <= i && i < ff(ops, n) ==> ops[i])]
#[ensures(ff(ops, n) < n ==> !ops[ff(ops, n)])]
pub fn lemma_ff(ops: Seq<bool>, n: Int) {
    pearlite! {
        if n <= 0 {
        } else {
            lemma_ff(ops, n - 1)
        }
    }
}

/// `execute_internal_operations`' loop, flat slice: the latch
/// discipline (`failed: Option<_>` recopied as the boolean latch; the
/// op kinds collapsed — every kind follows the same Skipped/Failed
/// pattern, `lib.rs:440-446` / `:486-...`).
#[check(terminates)]
#[ensures(result@.len() == ops@.len())]
#[ensures(forall<i: Int> 0 <= i && i < ff(ops@, ops@.len())
          ==> result@[i] == RStat::Applied)]
#[ensures(ff(ops@, ops@.len()) < ops@.len()
          ==> result@[ff(ops@, ops@.len())] == RStat::Failed)]
#[ensures(forall<i: Int> ff(ops@, ops@.len()) < i && i < ops@.len()
          ==> result@[i] == RStat::Skipped)]
pub fn run_ops(ops: &Vec<bool>) -> Vec<RStat> {
    let mut receipts: Vec<RStat> = Vec::new();
    let mut failed: bool = false;
    let mut i: usize = 0;
    proof_assert!(lemma_ff(ops@, ops@.len()); true);
    #[variant(ops@.len() - i@)]
    #[invariant(i@ <= ops@.len())]
    #[invariant(receipts@.len() == i@)]
    #[invariant(failed == (ff(ops@, i@) < i@))]
    #[invariant(ff(ops@, i@) == if ff(ops@, ops@.len()) < i@
                { ff(ops@, ops@.len()) } else { i@ })]
    #[invariant(forall<k: Int> 0 <= k && k < i@ && k < ff(ops@, ops@.len())
                ==> receipts@[k] == RStat::Applied)]
    #[invariant(ff(ops@, ops@.len()) < i@
                ==> receipts@[ff(ops@, ops@.len())] == RStat::Failed)]
    #[invariant(forall<k: Int> ff(ops@, ops@.len()) < k && k < i@
                ==> receipts@[k] == RStat::Skipped)]
    while i < ops.len() {
        if failed {
            // prod `lib.rs:440-446`: latch set — push Skipped, do NOT run.
            receipts.push(RStat::Skipped);
        } else if ops[i] {
            receipts.push(RStat::Applied);
        } else {
            // prod `:486-...`: the op FAILWITHs — Failed receipt + latch.
            failed = true;
            receipts.push(RStat::Failed);
        }
        i += 1;
    }
    receipts
}

/// `transform_result_backtrack` (`lib.rs:1091-1093`): on the revert
/// path, applied receipts become BackTracked (RFC Example 4).
#[check(terminates)]
#[ensures((^r)@.len() == r@.len())]
#[ensures(forall<i: Int> 0 <= i && i < r@.len()
          ==> (^r)@[i] == (if r@[i] == RStat::Applied { RStat::BackTracked }
                           else { r@[i] }))]
pub fn backtrack_applied(r: &mut Vec<RStat>) {
    let n0 = snapshot!(r@);
    let mut i: usize = 0;
    #[variant(r@.len() - i@)]
    #[invariant(i@ <= r@.len())]
    #[invariant(r@.len() == n0.len())]
    #[invariant(forall<k: Int> 0 <= k && k < i@
                ==> r@[k] == (if n0[k] == RStat::Applied { RStat::BackTracked }
                              else { n0[k] }))]
    #[invariant(forall<k: Int> i@ <= k && k < r@.len() ==> r@[k] == n0[k])]
    while i < r.len() {
        if matches!(r[i], RStat::Applied) {
            r[i] = RStat::BackTracked;
        }
        i += 1;
    }
}

#[check(terminates)]
#[ensures(result == (*i == RStat::Applied))]
pub fn is_applied(i: &RStat) -> bool {
    matches!(i, RStat::Applied)
}

/// `cross_runtime_transfer`'s trigger (`lib.rs:1066-1105`): inspect the
/// LAST receipt; commit iff it is absent or Applied, else revert +
/// backtrack. (The journal pair itself is the proven machinery; this
/// picks the side.)
#[check(terminates)]
#[ensures(result.1@.len() == ops@.len())]
#[ensures(match result.0 {
    Close::Revert =>
        (exists<i: Int> 0 <= i && i < ops@.len() && !ops@[i])
        && (forall<i: Int> 0 <= i && i < ff(ops@, ops@.len())
            ==> result.1@[i] == RStat::BackTracked)
        && result.1@[ff(ops@, ops@.len())] == RStat::Failed
        && (forall<i: Int> ff(ops@, ops@.len()) < i && i < ops@.len()
            ==> result.1@[i] == RStat::Skipped),
    Close::Commit =>
        (forall<i: Int> 0 <= i && i < ops@.len() ==> ops@[i])
        && (forall<i: Int> 0 <= i && i < ops@.len()
            ==> result.1@[i] == RStat::Applied),
})]
pub fn group_close(ops: &Vec<bool>) -> (Close, Vec<RStat>) {
    let mut receipts = run_ops(ops);
    proof_assert!(lemma_ff(ops@, ops@.len()); true);
    // prod `:1072-1074`: `last().is_none_or(is_applied)`.
    let all_ok = match receipts.len() {
        0 => true,
        n => is_applied(&receipts[n - 1]),
    };
    if all_ok {
        (Close::Commit, receipts)
    } else {
        backtrack_applied(&mut receipts);
        (Close::Revert, receipts)
    }
}

/// **A13 — the trigger is sound and the receipts have the RFC Example 4
/// shape.** For ANY operation group: the revert pair runs IFF some
/// operation FAILWITHs; on commit every receipt is Applied; on revert
/// the list is exactly `BackTracked* · Failed · Skipped*`. The
/// load-bearing step is the latch discipline making the LAST receipt a
/// sound failure detector — prod's `last().is_none_or(is_applied)`
/// would silently MISS a failure if any Applied receipt could follow
/// one (it cannot: the latch skips execution entirely).
#[check(terminates)]
#[ensures(match result.0 {
    Close::Revert =>
        (exists<i: Int> 0 <= i && i < ops@.len() && !ops@[i])
        && (forall<i: Int> 0 <= i && i < ff(ops@, ops@.len())
            ==> result.1@[i] == RStat::BackTracked)
        && result.1@[ff(ops@, ops@.len())] == RStat::Failed
        && (forall<i: Int> ff(ops@, ops@.len()) < i && i < ops@.len()
            ==> result.1@[i] == RStat::Skipped),
    Close::Commit =>
        (forall<i: Int> 0 <= i && i < ops@.len() ==> ops@[i])
        && (forall<i: Int> 0 <= i && i < ops@.len()
            ==> result.1@[i] == RStat::Applied),
})]
pub fn theorem_a13_trigger(ops: &Vec<bool>) -> (Close, Vec<RStat>) {
    proof_assert!(lemma_ff(ops@, ops@.len()); true);
    group_close(ops)
}
