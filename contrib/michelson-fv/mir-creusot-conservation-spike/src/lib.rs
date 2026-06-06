//! **De-risk: contract-level semantics — balance conservation.**
//!
//! A Michelson contract is `(param, storage) → (operations, storage)`; the emitted
//! `operations` (e.g. `TRANSFER_TOKENS`) are then executed against global state. The
//! single most important E2E safety property is **conservation**: executing a
//! transaction's operations **never creates or destroys money** — the total balance
//! across all accounts is invariant.
//!
//! We model balances as `Mapping<account, balance>`, a transfer as the two-point
//! update `from -= amt ; to += amt`, and prove:
//!   * **per-transfer conservation:** `total(accounts, transfer(bal, from, to, amt))
//!     == total(accounts, bal)` (for distinct `from`/`to` in `accounts`);
//!   * **whole-queue conservation:** executing a list of operations preserves `total`.
//!
//! This is the contract/operation safety core: the inter-contract call mechanism
//! moves value, it cannot mint it.

use creusot_std::logic::Mapping;
use creusot_std::prelude::*;

// === a finite account set + total balance ====================================

#[logic]
#[variant(accts.len())]
pub fn mem(a: Int, accts: Seq<Int>) -> bool {
    pearlite! { if accts.len() == 0 { false } else { accts[0] == a || mem(a, accts.tail()) } }
}

#[logic]
#[variant(accts.len())]
pub fn no_dup(accts: Seq<Int>) -> bool {
    pearlite! { if accts.len() == 0 { true } else { !mem(accts[0], accts.tail()) && no_dup(accts.tail()) } }
}

/// Total balance over a finite account set.
#[logic]
#[variant(accts.len())]
pub fn total(accts: Seq<Int>, bal: Mapping<Int, Int>) -> Int {
    pearlite! { if accts.len() == 0 { 0 } else { bal.get(accts[0]) + total(accts.tail(), bal) } }
}

// === how `total` reacts to a point update ====================================

/// Updating an account NOT in the set leaves the total unchanged.
#[logic]
#[variant(accts.len())]
#[requires(!mem(a, accts))]
#[ensures(total(accts, bal.set(a, v)) == total(accts, bal))]
pub fn lemma_set_outside(accts: Seq<Int>, bal: Mapping<Int, Int>, a: Int, v: Int) {
    pearlite! {
        if accts.len() == 0 { () } else { lemma_set_outside(accts.tail(), bal, a, v); }
    }
}

/// Updating an account `a` in the (duplicate-free) set changes the total by `v - bal[a]`.
#[logic]
#[variant(accts.len())]
#[requires(no_dup(accts) && mem(a, accts))]
#[ensures(total(accts, bal.set(a, v)) == total(accts, bal) - bal.get(a) + v)]
pub fn lemma_total_set(accts: Seq<Int>, bal: Mapping<Int, Int>, a: Int, v: Int) {
    pearlite! {
        if accts[0] == a {
            lemma_set_outside(accts.tail(), bal, a, v);
        } else {
            lemma_total_set(accts.tail(), bal, a, v);
        }
    }
}

// === transfer + conservation =================================================

/// A transfer of `amt` from `from` to `to`: the two-point balance update.
#[logic]
pub fn transfer(bal: Mapping<Int, Int>, from: Int, to: Int, amt: Int) -> Mapping<Int, Int> {
    pearlite! { bal.set(from, bal.get(from) - amt).set(to, bal.get(to) + amt) }
}

/// **Per-transfer conservation:** money is moved, not minted.
#[logic]
#[requires(no_dup(accts) && mem(from, accts) && mem(to, accts) && from != to)]
#[ensures(total(accts, transfer(bal, from, to, amt)) == total(accts, bal))]
pub fn lemma_conservation(accts: Seq<Int>, bal: Mapping<Int, Int>, from: Int, to: Int, amt: Int) {
    pearlite! {
        let bal1 = bal.set(from, bal.get(from) - amt);
        lemma_total_set(accts, bal, from, bal.get(from) - amt);  // total(bal1) = total(bal) - amt
        lemma_total_set(accts, bal1, to, bal1.get(to) + amt);    // total(bal2) = total(bal1) + amt
        // bal1.get(to) == bal.get(to) because to != from
    }
}

// === the operation queue =====================================================

pub enum Operation {
    Transfer { from: Int, to: Int, amount: Int },
}

/// Execute one operation against the balances.
#[logic]
pub fn exec_op(bal: Mapping<Int, Int>, op: Operation) -> Mapping<Int, Int> {
    pearlite! {
        match op { Operation::Transfer { from, to, amount } => transfer(bal, from, to, amount) }
    }
}

/// An operation is well-formed against the account set: endpoints distinct + present.
#[logic]
pub fn op_wf(accts: Seq<Int>, op: Operation) -> bool {
    pearlite! {
        match op { Operation::Transfer { from, to, .. } => mem(from, accts) && mem(to, accts) && from != to }
    }
}

/// Execute a whole queue of operations, left to right.
#[logic]
#[variant(ops.len())]
pub fn exec_queue(bal: Mapping<Int, Int>, ops: Seq<Operation>) -> Mapping<Int, Int> {
    pearlite! {
        if ops.len() == 0 { bal } else { exec_queue(exec_op(bal, ops[0]), ops.subsequence(1, ops.len())) }
    }
}

#[logic]
#[variant(ops.len())]
pub fn queue_wf(accts: Seq<Int>, ops: Seq<Operation>) -> bool {
    pearlite! {
        if ops.len() == 0 { true } else { op_wf(accts, ops[0]) && queue_wf(accts, ops.subsequence(1, ops.len())) }
    }
}

/// **Whole-transaction conservation:** executing the operation queue preserves total.
#[logic]
#[variant(ops.len())]
#[requires(no_dup(accts) && queue_wf(accts, ops))]
#[ensures(total(accts, exec_queue(bal, ops)) == total(accts, bal))]
pub fn lemma_queue_conservation(accts: Seq<Int>, bal: Mapping<Int, Int>, ops: Seq<Operation>) {
    pearlite! {
        if ops.len() == 0 { () } else {
            // first op conserves
            match ops[0] {
                Operation::Transfer { from, to, amount } =>
                    lemma_conservation(accts, bal, from, to, amount),
            };
            // the rest conserves by induction, on the post-first-op balances
            lemma_queue_conservation(accts, exec_op(bal, ops[0]), ops.subsequence(1, ops.len()));
        }
    }
}
