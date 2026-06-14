//! Creusot spike — **success-path CAPSTONE: the general N-step `serve` loop —
//! `Applied` carries the EXACT cumulative fold over an arbitrary program**
//! (audit 2026-06-14).
//!
//! The single/fee/two-step success-path spikes proved `Applied` carries the exact
//! transition for *bounded* programs by writing each final balance explicitly.
//! That doesn't generalise: an N-step program over *shared* accounts has each
//! final balance equal to a sum of deltas, which can't be written out — and the
//! obvious fold hits a wall (computing `s[from] − amt` yields an `Int`, but you
//! cannot store an `Int` back into a `Seq<u64>`).
//!
//! **The fix (validated by a dedicated investigation):** a `Seq<Int>` *ghost
//! model*. The executable carrier stays `Vec<u64>`; the fold lives over
//! `Seq<Int>` (`int_view`), where computed values are unbounded `Int` so `.set`
//! typechecks. The only bridge is the lemma `int_view_set`
//! (`int_view(s.set(i,v)) == int_view(s).set(i, v@)`), proved by `ext_eq`.
//!
//! This spike proves, for an **arbitrary** `&[(usize,usize,u64)]` program with
//! **shared/repeated accounts** (only per-step `from != to` + in-bounds):
//!   - `Applied  ⟹ int_view((^w).state@) == fold(int_view(pre), ops)` — the
//!     exact cumulative balances of the whole program;
//!   - `Reverted ⟹ (^w).state@ == pre@` — atomic, zero mutation.
//! So `Outcome::Applied` is no longer vacuous at the **serve-loop** level: a
//! successful CRAC program is proved to produce exactly the intended cumulative
//! state. This is the general lift of the success-path content; no `#[trusted]`.
//!
//! (Tier B: `Vec<u64>` carrier, `u64` covers the reachable balance range. The
//! two-phase runner — pre-flight fundability on a scratch copy, then replay on
//! the working copy — is the promote-on-all-success / atomic-revert shape, no
//! rollback. Proof technique: head-recursive `fold`/`fold_ok` with `#[variant]`,
//! the `int_view_set` bridge, and two induction lemmas `fold_snoc` /
//! `fold_ok_prefix`.)


use creusot_std::prelude::*;

pub struct Ledger {
    pub state: Vec<u64>,
}

pub enum Outcome {
    Applied,
    Reverted,
}

/// Element-wise Int view of a Seq<u64>.
#[logic(open)]
pub fn int_view(s: Seq<u64>) -> Seq<Int> {
    pearlite! { Seq::create(s.len(), |i: Int| s[i]@) }
}

/// Guard for one transfer step in Int space, on an Int-valued ledger.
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

/// One transfer step in Int space (only meaningful when step_ok holds).
#[logic(open)]
pub fn step(s: Seq<Int>, from: Int, to: Int, amt: Int) -> Seq<Int> {
    pearlite! { s.set(from, s[from] - amt).set(to, s[to] + amt) }
}

/// Whether the whole program is fundable from `s` (every prefix step's guard holds).
#[logic(open)]
#[variant(ops.len())]
pub fn fold_ok(s: Seq<Int>, ops: Seq<(usize, usize, u64)>) -> bool {
    pearlite! {
        if ops.len() == 0 {
            true
        } else {
            let op = ops[0];
            step_ok(s, op.0@, op.1@, op.2@)
                && fold_ok(step(s, op.0@, op.1@, op.2@), ops.tail())
        }
    }
}

/// The cumulative post-state in Int space.
#[logic(open)]
#[variant(ops.len())]
pub fn fold(s: Seq<Int>, ops: Seq<(usize, usize, u64)>) -> Seq<Int> {
    pearlite! {
        if ops.len() == 0 {
            s
        } else {
            let op = ops[0];
            fold(step(s, op.0@, op.1@, op.2@), ops.tail())
        }
    }
}

/// Bridge lemma: the Int view of a u64-seq after a `.set` is the Int view's
/// `.set` with the value's `@`. (Plus the trivial framing facts about index/len.)
#[logic]
#[requires(0 <= i && i < s.len())]
#[ensures(int_view(s.set(i, v)) == int_view(s).set(i, v@))]
#[ensures(int_view(s).len() == s.len())]
#[ensures(forall<j: Int> 0 <= j && j < s.len() ==> int_view(s)[j] == s[j]@)]
pub fn int_view_set(s: Seq<u64>, i: Int, v: u64) {
    proof_assert! { int_view(s.set(i, v)).ext_eq(int_view(s).set(i, v@)) };
}

/// Fold "snoc" lemma: extending the consumed prefix by one op composes a
/// single `step` onto the prefix-fold. Proved by induction over the head of
/// `ops` (head-recursive `fold` ⟹ the inductive step is on `ops.tail()`).
/// Symmetric statement for the guard `fold_ok`.
///
/// `subsequence(0, i+1) = subsequence(0,i) ++ [ops[i]]`, and folding that
/// equals stepping the i-fold by `ops[i]`.
#[logic]
#[variant(ops.len())]
#[requires(0 <= i && i < ops.len())]
#[ensures(fold(s, ops.subsequence(0, i + 1))
          == step(fold(s, ops.subsequence(0, i)), ops[i].0@, ops[i].1@, ops[i].2@))]
#[ensures(fold_ok(s, ops.subsequence(0, i + 1))
          == (fold_ok(s, ops.subsequence(0, i))
              && step_ok(fold(s, ops.subsequence(0, i)), ops[i].0@, ops[i].1@, ops[i].2@)))]
pub fn fold_snoc(s: Seq<Int>, ops: Seq<(usize, usize, u64)>, i: Int) {
    pearlite! {
        if i == 0 {
            // subsequence(0,1) has head ops[0], tail empty; subsequence(0,0) empty.
            proof_assert! { ops.subsequence(0, 1).len() == 1 };
            proof_assert! { ops.subsequence(0, 1)[0] == ops[0] };
            proof_assert! { ops.subsequence(0, 1).tail().ext_eq(Seq::empty()) };
            proof_assert! { ops.subsequence(0, 0).ext_eq(Seq::empty()) };
        } else {
            // peel the head; recurse on the tail with index i-1.
            let op = ops[0];
            fold_snoc(step(s, op.0@, op.1@, op.2@), ops.tail(), i - 1);
            // relate prefixes of ops to prefixes of ops.tail()
            proof_assert! { ops.subsequence(0, i + 1).len() == i + 1 };
            proof_assert! { ops.subsequence(0, i + 1)[0] == op };
            proof_assert! { ops.subsequence(0, i + 1).tail().ext_eq(ops.tail().subsequence(0, i)) };
            proof_assert! { ops.subsequence(0, i).len() == i };
            proof_assert! { ops.subsequence(0, i)[0] == op };
            proof_assert! { ops.subsequence(0, i).tail().ext_eq(ops.tail().subsequence(0, i - 1)) };
            proof_assert! { ops[i] == ops.tail()[i - 1] };
        }
    }
}

/// Prefix monotonicity of `fold_ok`: if the whole program is fundable from `s`,
/// so is every prefix. Induction over the head of `ops`.
#[logic]
#[variant(ops.len())]
#[requires(0 <= k && k <= ops.len())]
#[requires(fold_ok(s, ops))]
#[ensures(fold_ok(s, ops.subsequence(0, k)))]
pub fn fold_ok_prefix(s: Seq<Int>, ops: Seq<(usize, usize, u64)>, k: Int) {
    pearlite! {
        if k == 0 {
            proof_assert! { ops.subsequence(0, 0).ext_eq(Seq::empty()) };
        } else {
            let op = ops[0];
            // whole is fundable ⟹ head guard holds & tail fundable
            fold_ok_prefix(step(s, op.0@, op.1@, op.2@), ops.tail(), k - 1);
            proof_assert! { ops.subsequence(0, k).len() == k };
            proof_assert! { ops.subsequence(0, k)[0] == op };
            proof_assert! { ops.subsequence(0, k).tail().ext_eq(ops.tail().subsequence(0, k - 1)) };
        }
    }
}

impl Ledger {
    /// Executable guarded transfer. Mirrors the reference spike, but the post-
    /// condition is stated as ONE `step` over the Int view.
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

/// **General N-step success-path runner — exact cumulative fold.**
///
/// Runs an arbitrary program `ops` (accounts may repeat / share across steps)
/// on a working copy. Two-phase atomicity: it computes whether the whole program
/// is fundable (`fold_ok` over the Int view of the pre-state); if so it applies
/// every step in order and returns `Applied`, otherwise it commits nothing and
/// returns `Reverted`.
///
///   Applied  ⟹ int_view((^w).state@) == fold(int_view(pre), ops)   (exact)
///   Reverted ⟹ (^w).state@ == pre@                                  (atomic)
#[requires(forall<k: Int> 0 <= k && k < ops@.len()
    ==> ops@[k].0@ < w.state@.len() && ops@[k].1@ < w.state@.len()
        && ops@[k].0@ != ops@[k].1@)]
#[ensures((^w).state@.len() == w.state@.len())]
#[ensures(match result {
    Outcome::Applied  => int_view((^w).state@) == fold(int_view(w.state@), ops@),
    Outcome::Reverted => (^w).state@ == w.state@,
})]
pub fn run_program(w: &mut Ledger, ops: &[(usize, usize, u64)]) -> Outcome {
    let pre = snapshot! { w.state@ };
    // Phase 1: pre-flight on a scratch copy to decide fundability without
    // mutating the real working copy.
    let mut scratch = Ledger { state: w.state.clone() };
    let mut i = 0;
    let mut fundable = true;
    let n = ops.len();
    #[invariant(scratch.state@.len() == pre.len())]
    #[invariant(0 <= i@ && i@ <= n@)]
    // `fundable` exactly tracks fundability of the consumed prefix...
    #[invariant(fundable == fold_ok(int_view(*pre), ops@.subsequence(0, i@)))]
    // ...and while fundable, scratch holds the exact prefix-fold.
    #[invariant(fundable ==> int_view(scratch.state@) == fold(int_view(*pre), ops@.subsequence(0, i@)))]
    while i < n {
        let (from, to, amt) = ops[i];
        proof_assert! { fold_snoc(int_view(*pre), ops@, i@); true };
        let ok = scratch.transfer(from, to, amt);
        if !ok {
            fundable = false;
        }
        i += 1;
    }
    proof_assert! { ops@.subsequence(0, n@).ext_eq(ops@) };
    if !fundable {
        return Outcome::Reverted;
    }
    // Phase 2: fundable (== fold_ok over the whole program) — replay on the
    // real working copy. Same prefix-fold invariant; every step succeeds
    // because the pre-flight proved the whole program is fundable.
    proof_assert! { fold_ok(int_view(*pre), ops@) };
    let mut j = 0;
    #[invariant(w.state@.len() == pre.len())]
    #[invariant(0 <= j@ && j@ <= n@)]
    #[invariant(fold_ok(int_view(*pre), ops@))]
    #[invariant(int_view(w.state@) == fold(int_view(*pre), ops@.subsequence(0, j@)))]
    while j < n {
        let (from, to, amt) = ops[j];
        // the prefix 0..j+1 is fundable (whole program is), so step j succeeds...
        proof_assert! { fold_ok_prefix(int_view(*pre), ops@, j@ + 1); true };
        // ...and stepping the prefix-fold by op j extends it to 0..j+1.
        proof_assert! { fold_snoc(int_view(*pre), ops@, j@); true };
        let _ = w.transfer(from, to, amt);
        j += 1;
    }
    proof_assert! { ops@.subsequence(0, n@).ext_eq(ops@) };
    Outcome::Applied
}
