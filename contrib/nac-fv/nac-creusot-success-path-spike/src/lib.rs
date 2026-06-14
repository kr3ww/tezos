//! Creusot spike — **success-path functional correctness: `Applied` carries the
//! exact intended transition** (audit 2026-06-14).
//!
//! NAC's atomicity proofs are **safety-under-failure**: on a caught revert the
//! durable state returns to its pre-state (proved). But the *success* path was
//! left **vacuous** — the atom-spike's `serve` postcondition is effectively
//! `Outcome::Applied => true` (it proves conservation `Σ` and stack/receipt
//! framing for *all* outcomes, and `result == false ==> no mutation` for the
//! transfer primitive, but **never** that an `Applied` outcome *produced the
//! intended state transition*). So "the transfer succeeded" carried no positive
//! meaning: an implementation that returned `Applied` while doing nothing (or the
//! wrong thing) would still satisfy the spec, as long as `Σ` was conserved.
//!
//! This spike adds the missing half: the transfer primitive's **positive**
//! functional spec (`true ==> from debited by amt, to credited by amt, every
//! other cell unchanged`), and lifts it through the outcome so that
//! **`Outcome::Applied` carries the exact post-state** while `Outcome::Reverted`
//! carries no-change. Together with the existing safety-under-failure, the
//! success path is no longer vacuous: a successful cross-runtime transfer is
//! proved to move *exactly* the intended balance and nothing else.
//!
//! (Tier B: the ledger as a `Vec<u64>` of balances — the same shape as the
//! atom-spike's `EvmJournalModel.state`; `u64` covers the reachable range, cf.
//! the wei-range conservation spike H2. This is the functional-correctness
//! counterpart to the safety/conservation theorems, not a replacement.)

use creusot_std::prelude::*;

/// A ledger: a vector of account balances (the atom-spike's `state` shape).
pub struct Ledger {
    pub state: Vec<u64>,
}

/// The outcome of a cross-runtime call (the atom-spike's `Outcome`, success half).
pub enum Outcome {
    /// The call committed — and now **carries** the exact intended transition.
    Applied,
    /// The call was caught and reverted — no durable change (safety).
    Reverted,
}

impl Ledger {
    /// A guarded balance transfer. **Full functional spec — this is the content
    /// the safety proofs omitted:**
    ///   - `true`  ⟹ `from` debited by `amt`, `to` credited by `amt`, and
    ///     **every other cell is unchanged** (the exact intended transition);
    ///   - `false` ⟹ **no mutation** (catchable-failure shape);
    ///   - length is preserved either way.
    #[requires(from@ < self.state@.len())]
    #[requires(to@ < self.state@.len())]
    #[requires(from@ != to@)]
    #[ensures((^self).state@.len() == self.state@.len())]
    // result is fully determined by the pre-state guard (funded + no overflow):
    #[ensures(result == (self.state@[from@]@ >= amt@ && self.state@[to@]@ <= u64::MAX@ - amt@))]
    #[ensures(result ==> (^self).state@[from@]@ == self.state@[from@]@ - amt@)]
    #[ensures(result ==> (^self).state@[to@]@ == self.state@[to@]@ + amt@)]
    #[ensures(result ==> forall<i: Int> 0 <= i && i < self.state@.len()
              && i != from@ && i != to@ ==> (^self).state@[i] == self.state@[i])]
    #[ensures(!result ==> (^self).state@ == self.state@)]
    pub fn transfer(&mut self, from: usize, to: usize, amt: u64) -> bool {
        let a = self.state[from];
        let b = self.state[to];
        if a < amt || b > u64::MAX - amt {
            return false; // underfunded or cap: catchable, zero mutation
        }
        self.state[from] = a - amt; // debit (guard ⟹ no underflow)
        self.state[to] = b + amt; // credit (guard ⟹ no overflow)
        true
    }
}

/// **Success-path functional correctness — `Applied` is no longer vacuous.**
/// Serve a cross-runtime transfer and reflect the outcome. The postcondition
/// ties **`Applied` to the exact intended transition** (from debited, to
/// credited, all else unchanged) and **`Reverted` to no durable change**. So
/// "the transfer succeeded" now *means* the balance moved exactly as intended —
/// the positive complement to NAC's safety-under-failure.
#[requires(from@ < w.state@.len())]
#[requires(to@ < w.state@.len())]
#[requires(from@ != to@)]
#[ensures((^w).state@.len() == w.state@.len())]
#[ensures(match result {
    Outcome::Applied =>
        (^w).state@[from@]@ == w.state@[from@]@ - amt@
        && (^w).state@[to@]@ == w.state@[to@]@ + amt@
        && (forall<i: Int> 0 <= i && i < w.state@.len()
            && i != from@ && i != to@ ==> (^w).state@[i] == w.state@[i]),
    Outcome::Reverted => (^w).state@ == w.state@,
})]
pub fn serve_transfer(w: &mut Ledger, from: usize, to: usize, amt: u64) -> Outcome {
    if w.transfer(from, to, amt) {
        Outcome::Applied
    } else {
        Outcome::Reverted
    }
}

/// **Corollary: on `Applied`, the moved value is conserved between the two
/// accounts** — `from + to` is invariant across a successful transfer (the
/// debit and credit are equal and opposite). This is the functional-correctness
/// route to the local conservation the global `Σ` theorem asserts.
#[requires(from@ < w.state@.len())]
#[requires(to@ < w.state@.len())]
#[requires(from@ != to@)]
#[ensures(match result {
    Outcome::Applied =>
        (^w).state@[from@]@ + (^w).state@[to@]@ == w.state@[from@]@ + w.state@[to@]@,
    Outcome::Reverted => (^w).state@ == w.state@,
})]
pub fn serve_transfer_conserves_pair(w: &mut Ledger, from: usize, to: usize, amt: u64) -> Outcome {
    serve_transfer(w, from, to, amt)
}

impl Ledger {
    /// Fee-carrying transfer (the ATOM-3 multi-leg / PM6 shape): `from` pays
    /// `amt + fee`, `to` receives `amt`, `collector` receives `fee`. The
    /// atom-spike's `ledger_transfer_with_fee` proves only `Σ` conserved + no-op
    /// on failure — this adds the **positive 3-way functional effect on success**.
    #[requires(from@ < self.state@.len())]
    #[requires(to@ < self.state@.len())]
    #[requires(collector@ < self.state@.len())]
    #[requires(from@ != to@ && from@ != collector@ && to@ != collector@)]
    #[ensures((^self).state@.len() == self.state@.len())]
    #[ensures(result ==> (^self).state@[from@]@ == self.state@[from@]@ - amt@ - fee@)]
    #[ensures(result ==> (^self).state@[to@]@ == self.state@[to@]@ + amt@)]
    #[ensures(result ==> (^self).state@[collector@]@ == self.state@[collector@]@ + fee@)]
    #[ensures(result ==> forall<i: Int> 0 <= i && i < self.state@.len()
              && i != from@ && i != to@ && i != collector@
              ==> (^self).state@[i] == self.state@[i])]
    #[ensures(!result ==> (^self).state@ == self.state@)]
    pub fn transfer_with_fee(&mut self, from: usize, to: usize, collector: usize,
                             amt: u64, fee: u64) -> bool {
        let a = self.state[from];
        let b = self.state[to];
        let c = self.state[collector];
        // guard: from can pay amt+fee (no underflow), to/collector don't overflow
        if amt > u64::MAX - fee || a < amt + fee
            || b > u64::MAX - amt || c > u64::MAX - fee {
            return false;
        }
        self.state[from] = a - amt - fee;
        self.state[to] = b + amt;
        self.state[collector] = c + fee;
        true
    }
}

/// **Cumulative success-path content: `Applied` carries the COMPOSED effect of
/// two transfers.** A two-step CRAC program (`from1→to1` then `from2→to2`) that
/// commits only if *both* legs succeed. On `Applied`, both transitions are
/// reflected in the final state (composition); on `Reverted` (either leg
/// refused), the state is left at its pre-program value — atomicity.
///
/// This lifts the single-transfer `Applied`-carries-the-transition shape to a
/// multi-step program: the first concrete step toward the serve-loop-level
/// success spec. The disjoint-accounts precondition keeps the two legs'
/// footprints independent so the composed effect is stated cleanly.
#[requires(a@ < w.state@.len() && b@ < w.state@.len())]
#[requires(c@ < w.state@.len() && d@ < w.state@.len())]
#[requires(a@ != b@ && c@ != d@)]
// the four indices are pairwise distinct: independent footprints
#[requires(a@ != c@ && a@ != d@ && b@ != c@ && b@ != d@)]
#[ensures((^w).state@.len() == w.state@.len())]
#[ensures(match result {
    // both legs applied — the final state reflects BOTH transitions (composed)
    Outcome::Applied =>
        (^w).state@[a@]@ == w.state@[a@]@ - amt1@
        && (^w).state@[b@]@ == w.state@[b@]@ + amt1@
        && (^w).state@[c@]@ == w.state@[c@]@ - amt2@
        && (^w).state@[d@]@ == w.state@[d@]@ + amt2@,
    // atomic: if either leg refused, nothing committed
    Outcome::Reverted => (^w).state@ == w.state@,
})]
pub fn serve_two(w: &mut Ledger, a: usize, b: usize, c: usize, d: usize,
                 amt1: u64, amt2: u64) -> Outcome {
    // Two-phase: check BOTH legs' guards on the pre-state first (the four
    // accounts are pairwise distinct, so leg 1's effect cannot change leg 2's
    // guard), then either apply both or commit nothing — atomic by construction,
    // no rollback needed.
    let leg1_ok = w.state[a] >= amt1 && w.state[b] <= u64::MAX - amt1;
    let leg2_ok = w.state[c] >= amt2 && w.state[d] <= u64::MAX - amt2;
    if leg1_ok && leg2_ok {
        let r1 = w.transfer(a, b, amt1); // guard holds ⟹ succeeds
        let r2 = w.transfer(c, d, amt2); // c,d untouched by leg 1 ⟹ guard still holds ⟹ succeeds
        proof_assert!(r1 && r2);
        Outcome::Applied
    } else {
        Outcome::Reverted // no leg applied — zero mutation
    }
}
