//! M3 atom spike — step S1: the IFACE-EJ **reference implementation**.
//!
//! The M3 design (spec § 6 Log, 2026-06-11) axiomatizes the EVM journal
//! half as a six-clause interface (IFACE-EJ) and registers the planned
//! assumption A8* = "prod's `JournaledState` + the tezosx
//! `checkpoint_revert` glue satisfy the clauses". This spike provides the
//! **proven reference implementation** those clauses are stated against —
//! a snapshot stack over a toy EVM state — so A8* has the same shape and
//! epistemic weight as A1 (the host-store reference): "the real pair
//! behaves like this proven model".
//!
//! Proven here: EJ-1 (checkpoint captures the view, mutates nothing),
//! EJ-2 (revert restores the captured view exactly; LIFO token
//! discipline; older tokens stay live), EJ-3 (commit keeps the view and
//! preserves every OLDER live token's captured view — the clause that
//! makes an outer revert through committed children sound), plus the two
//! composition theorems used by ATOM-1/ATOM-2's lift:
//! `theorem_ej_revert_restores` and `theorem_ej_commit_composes`
//! (revert THROUGH a committed child).
#![cfg_attr(not(creusot), allow(unused))]
use creusot_std::logic::Seq;
use creusot_std::prelude::*;

/// Contractual copy of a state vector (no derives — spike convention).
#[check(terminates)]
#[ensures(result@ == v@)]
pub fn copy_state(v: &Vec<u64>) -> Vec<u64> {
    let mut out: Vec<u64> = Vec::new();
    let mut i: usize = 0;
    #[invariant(i@ <= v@.len())]
    #[invariant(out@.len() == i@)]
    #[invariant(forall<j: Int> 0 <= j && j < i@ ==> out@[j] == v@[j])]
    #[variant(v@.len() - i@)]
    while i < v.len() {
        out.push(v[i]);
        i += 1;
    }
    proof_assert!(out@.ext_eq(v@));
    out
}

/// The IFACE-EJ reference: a LIFO snapshot stack over a toy EVM state.
/// `view(self) = state@`; a checkpoint token is the stack index it was
/// pushed at; `view_at(self, cp) = stack@[cp]@`; `live(cp) = cp < |stack|`.
pub struct EvmJournalModel {
    pub state: Vec<u64>,
    pub stack: Vec<Vec<u64>>,
}

/// EJ-1 — checkpoint captures the current view and mutates nothing:
/// the returned token is live and its captured view equals the view now.
#[check(terminates)]
#[ensures((^ej).state@ == (*ej).state@)]
#[ensures(result@ == (*ej).stack@.len())]
#[ensures((^ej).stack@.len() == (*ej).stack@.len() + 1)]
#[ensures((^ej).stack@[result@]@ == (*ej).state@)]
#[ensures(forall<c: Int> 0 <= c && c < (*ej).stack@.len()
          ==> (^ej).stack@[c] == (*ej).stack@[c])]
pub fn checkpoint(ej: &mut EvmJournalModel) -> usize {
    let cp = ej.stack.len();
    let snap = copy_state(&ej.state);
    ej.stack.push(snap);
    cp
}

/// EJ-2 — revert restores the token's captured view exactly; the token
/// and every younger one are invalidated (LIFO), every older token stays
/// live with its captured view untouched.
#[check(terminates)]
#[requires(cp@ < (*ej).stack@.len())]
#[ensures((^ej).state@ == (*ej).stack@[cp@]@)]
#[ensures((^ej).stack@.len() == cp@)]
#[ensures(forall<c: Int> 0 <= c && c < cp@
          ==> (^ej).stack@[c] == (*ej).stack@[c])]
pub fn revert(ej: &mut EvmJournalModel, cp: usize) {
    let orig = snapshot!(ej.stack@);
    let restored = copy_state(&ej.stack[cp]);
    ej.state = restored;
    #[invariant(cp@ <= ej.stack@.len())]
    #[invariant(ej.stack@.len() <= orig.len())]
    #[invariant(forall<c: Int> 0 <= c && c < ej.stack@.len()
                ==> ej.stack@[c] == orig[c])]
    #[invariant(ej.state@ == orig[cp@]@)]
    #[variant(ej.stack@.len())]
    while ej.stack.len() > cp {
        ej.stack.pop();
    }
}

/// EJ-3 — commit keeps the view; committing the YOUNGEST live token (the
/// LIFO discipline prod's revm follows) pops it while every older token's
/// captured view survives — the parent's revert capability is funded.
#[check(terminates)]
#[requires(cp@ == (*ej).stack@.len() - 1)]
#[ensures((^ej).state@ == (*ej).state@)]
#[ensures((^ej).stack@.len() == cp@)]
#[ensures(forall<c: Int> 0 <= c && c < cp@
          ==> (^ej).stack@[c] == (*ej).stack@[c])]
pub fn commit(ej: &mut EvmJournalModel, cp: usize) {
    let _ = cp;
    ej.stack.pop();
}

/// A toy EVM effect (the write alphabet of the M3 design's `EvmOp::Write`).
#[check(terminates)]
#[ensures((^ej).state@ == (*ej).state@.push_back(x))]
#[ensures((^ej).stack@ == (*ej).stack@)]
pub fn write(ej: &mut EvmJournalModel, x: u64) {
    ej.state.push(x);
}

/// **Round-trip**: checkpoint; write; revert ⟹ the view is restored
/// byte-for-byte (EJ-1 + EJ-2 composed).
#[check(terminates)]
#[ensures((^ej).state@ == (*ej).state@)]
#[ensures((^ej).stack@.len() == (*ej).stack@.len())]
pub fn theorem_ej_revert_restores(ej: &mut EvmJournalModel, x: u64) {
    let snap = snapshot!(ej.state@);
    let cp = checkpoint(ej);
    write(ej, x);
    revert(ej, cp);
    proof_assert!(ej.state@ == *snap);
}

/// **Compose — revert through a committed child** (the ATOM-2-critical
/// case): outer checkpoint; write; inner checkpoint; write; commit the
/// inner; revert the outer ⟹ the view is the OUTER capture exactly —
/// an inner commit does not destroy the parent's revert capability.
#[check(terminates)]
#[ensures((^ej).state@ == (*ej).state@)]
#[ensures((^ej).stack@.len() == (*ej).stack@.len())]
pub fn theorem_ej_commit_composes(ej: &mut EvmJournalModel, x: u64, y: u64) {
    let snap = snapshot!(ej.state@);
    let outer = checkpoint(ej);
    write(ej, x);
    let inner = checkpoint(ej);
    write(ej, y);
    commit(ej, inner);
    revert(ej, outer);
    proof_assert!(ej.state@ == *snap);
}
