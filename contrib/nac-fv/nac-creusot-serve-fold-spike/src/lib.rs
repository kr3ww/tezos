//! Creusot spike — **success-path on the REAL `serve` recursion: `Applied`
//! carries the exact cumulative fold** (audit follow-up 2026-06-15).
//!
//! The capstone loop spike (`nac-creusot-success-loop-spike`) proved the N-step
//! fold using a **clone-and-replay** two-phase runner. A fidelity audit noted
//! that is *not* how the real `serve` works: the real `serve`
//! (`nac-creusot-atom-spike`) **recurses and applies in place** — `Transfer`
//! applies `ledger_transfer` then recurses on the continuation; a mid-program
//! failure returns `Reverted` **without rolling back** the earlier legs (rollback
//! is the *outer CRAC frame's* job, not `serve`'s). So a clone-replay runner
//! proves a different algorithm.
//!
//! This spike mirrors the **real `serve` structure** — a cons-list program, a
//! fuel-bounded recursion, `ledger_transfer`-then-recurse, mid-failure →
//! `Reverted` (no rollback) — and proves the honest functional-success theorem on
//! it: **`Applied ⟹ int_view((^led).state) == fold(int_view(pre), program)`**
//! (the exact cumulative balances). It deliberately does **not** claim
//! `Reverted ⟹ unchanged` (the real `serve` doesn't roll back plain transfers;
//! atomicity is the journaled frame's theorem — `atom-spike`'s `theorem_atom1_*`).
//!
//! The `Seq<u64>` computed-value wall is crossed with the same `Seq<Int>` ghost
//! model as the loop spike (`int_view` + the `int_view_set` bridge), but the fold
//! here is **head-recursive over the program** (matching `serve`'s recursion), so
//! no `subsequence`/`fold_snoc` gymnastics are needed. (Tier B: `Vec<u64>` ledger,
//! same shape as `atom-spike`'s `ledger.state`; no `#[trusted]`.)

use creusot_std::prelude::*;

pub struct Ledger {
    pub state: Vec<u64>,
}

pub enum Outcome {
    Applied,
    Reverted,
}

/// A program — the transfer fragment of the real `serve`'s `Prog`
/// (`Transfer(from, to, amt, continuation)` | `Done`).
pub enum Prog {
    Done,
    Transfer(usize, usize, u64, Box<Prog>),
}

/// Element-wise `Int` view of a `Seq<u64>` (the ghost model).
#[logic(open)]
pub fn int_view(s: Seq<u64>) -> Seq<Int> {
    pearlite! { Seq::create(s.len(), |i: Int| s[i]@) }
}

/// Guard for one transfer step over the `Int`-valued ledger.
#[logic(open)]
pub fn step_ok(s: Seq<Int>, from: Int, to: Int, amt: Int) -> bool {
    pearlite! {
        0 <= from && from < s.len()
            && 0 <= to && to < s.len()
            && from != to
            && s[from] >= amt
            && s[to] <= u64::MAX@ - amt
    }
}

/// One transfer step over the `Int`-valued ledger.
#[logic(open)]
pub fn step(s: Seq<Int>, from: Int, to: Int, amt: Int) -> Seq<Int> {
    pearlite! { s.set(from, s[from] - amt).set(to, s[to] + amt) }
}

/// The cumulative post-state of a whole program — **head-recursive over `Prog`**,
/// mirroring `serve`'s recursion (apply the head transfer, fold the tail).
#[logic(open)]
pub fn fold(s: Seq<Int>, p: Prog) -> Seq<Int> {
    pearlite! {
        match p {
            Prog::Done => s,
            Prog::Transfer(from, to, amt, k) => fold(step(s, from@, to@, amt@), *k),
        }
    }
}

/// Whether the whole program is fundable from `s` (every step's guard holds).
#[logic(open)]
pub fn fold_ok(s: Seq<Int>, p: Prog) -> bool {
    pearlite! {
        match p {
            Prog::Done => true,
            Prog::Transfer(from, to, amt, k) =>
                step_ok(s, from@, to@, amt@) && fold_ok(step(s, from@, to@, amt@), *k),
        }
    }
}

/// Bridge lemma: `int_view` commutes with `.set` (value's `@`). Proved by `ext_eq`.
#[logic]
#[requires(0 <= i && i < s.len())]
#[ensures(int_view(s.set(i, v)) == int_view(s).set(i, v@))]
pub fn int_view_set(s: Seq<u64>, i: Int, v: u64) {
    proof_assert! { int_view(s.set(i, v)).ext_eq(int_view(s).set(i, v@)) };
}

impl Ledger {
    /// Executable guarded transfer (same body as `atom-spike`'s `ledger_transfer`),
    /// postcondition stated as ONE `step` over the `Int` view.
    #[requires(from@ < self.state@.len())]
    #[requires(to@ < self.state@.len())]
    #[requires(from@ != to@)]
    #[ensures((^self).state@.len() == self.state@.len())]
    #[ensures(result == step_ok(int_view(self.state@), from@, to@, amt@))]
    #[ensures(result ==> int_view((^self).state@) == step(int_view(self.state@), from@, to@, amt@))]
    #[ensures(!result ==> int_view((^self).state@) == int_view(self.state@))]
    pub fn transfer(&mut self, from: usize, to: usize, amt: u64) -> bool {
        let a = self.state[from];
        let b = self.state[to];
        if a < amt || b > u64::MAX - amt {
            return false;
        }
        let s0 = snapshot! { self.state@ };
        self.state[from] = a - amt;
        let s1 = snapshot! { self.state@ };
        self.state[to] = b + amt;
        proof_assert! { int_view_set(*s0, from@, a - amt); true };
        proof_assert! { int_view_set(*s1, to@, b + amt); true };
        true
    }
}

/// **`serve` — faithful to the real recurse-and-apply structure.** Fuel-bounded;
/// `Transfer` validates + applies `ledger_transfer` then recurses on the
/// continuation; any failure (malformed / underfunded / OOG) returns `Reverted`
/// **without rolling back** the earlier legs.
///
/// **Functional-success theorem:** `Applied ⟹ int_view((^led).state) ==
/// fold(int_view(pre), program)` — the exact cumulative balances of the whole
/// program. (No `Reverted ⟹ unchanged`: `serve` does not roll back; that is the
/// journaled outer frame's theorem.)
#[variant(fuel@)]
#[ensures(match result {
    Outcome::Applied => int_view((^led).state@) == fold(int_view(led.state@), *p),
    Outcome::Reverted => true,
})]
pub fn serve(led: &mut Ledger, p: &Prog, fuel: u64) -> Outcome {
    if fuel == 0 {
        return Outcome::Reverted; // budget-refused
    }
    match p {
        Prog::Done => Outcome::Applied, // fold of Done = identity (ledger unchanged)
        Prog::Transfer(from, to, amt, k) => {
            if *from >= led.state.len() || *to >= led.state.len() || *from == *to {
                return Outcome::Reverted; // malformed
            }
            if !led.transfer(*from, *to, *amt) {
                return Outcome::Reverted; // underfunded/cap (no rollback of earlier legs)
            }
            serve(led, k, fuel - 1) // recurse; on Applied the tail-fold composes
        }
    }
}
