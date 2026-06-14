//! Creusot spike — **success-path functional correctness, Michelson side: a
//! cross-runtime value crossing credits the Michelson destination exactly**
//! (audit 2026-06-14).
//!
//! The atom-spike's `CracValToMich(from, to, amt, dust, …)` is the EVM→Michelson
//! value crossing: the EVM source is debited, the Michelson destination credited
//! (minus the cross-runtime conversion `dust`, which is burned). Its `Applied`
//! path proves conservation (`Σ`) and safety (revert restores), but — like the
//! EVM-side transfer — it never states the **positive** effect: *that on success
//! the Michelson destination actually received the value.* So `Applied` was
//! vacuous on the Michelson side too.
//!
//! This spike adds it: a two-ledger world (EVM + Michelson + a `burned` sink) and
//! a `crac_to_mich` crossing whose `Outcome::Applied` **carries the exact
//! cross-runtime transfer** — EVM source `−amt`, Michelson dest `+(amt − dust)`,
//! `burned += dust`, every other cell unchanged — while `Reverted` leaves both
//! ledgers and `burned` untouched (atomicity). Plus a **value-conservation
//! corollary** across the crossing (no `Σ`-machinery needed): the touched EVM
//! cell + touched Michelson cell + `burned` is invariant.
//!
//! (Tier B: each ledger a `Vec<u64>` of balances — the atom-spike's `evm.state` /
//! `mich.state` shape; `dust` the realized cross-runtime loss tracked in `burned`,
//! cf. ATOM-3. The functional-correctness counterpart to the conservation/safety
//! theorems, on the Michelson destination.)

use creusot_std::prelude::*;

/// A two-runtime world: EVM balances, Michelson balances, and the burned sink
/// (realized cross-runtime dust). Mirrors the atom-spike's `World` fields.
pub struct World {
    pub evm: Vec<u64>,
    pub mich: Vec<u64>,
    pub burned: u64,
}

pub enum Outcome {
    /// The crossing committed — and now **carries** the exact transfer.
    Applied,
    /// The crossing was caught and reverted — no durable change (safety).
    Reverted,
}

/// A cross-runtime value crossing **EVM → Michelson**: debit the EVM source by
/// `amt`, credit the Michelson destination by `amt − dust`, and burn `dust`
/// (the realized conversion loss). Guarded: source funded, no overflow, and
/// `dust ≤ amt`.
///
/// **Success-path functional correctness — `Applied` is no longer vacuous:**
///   - `Applied` ⟹ EVM source `−amt`, Michelson dest `+(amt − dust)`,
///     `burned += dust`, **every other cell of both ledgers unchanged**;
///   - `Reverted` ⟹ both ledgers and `burned` unchanged (atomicity).
#[requires(from@ < w.evm@.len())]
#[requires(to@ < w.mich@.len())]
#[requires(dust@ <= amt@)]
#[ensures((^w).evm@.len() == w.evm@.len())]
#[ensures((^w).mich@.len() == w.mich@.len())]
#[ensures(match result {
    Outcome::Applied => {
        (^w).evm@[from@]@ == w.evm@[from@]@ - amt@
        && (^w).mich@[to@]@ == w.mich@[to@]@ + (amt@ - dust@)
        && (^w).burned@ == w.burned@ + dust@
        && (forall<i: Int> 0 <= i && i < w.evm@.len() && i != from@
            ==> (^w).evm@[i] == w.evm@[i])
        && (forall<i: Int> 0 <= i && i < w.mich@.len() && i != to@
            ==> (^w).mich@[i] == w.mich@[i])
    }
    Outcome::Reverted =>
        (^w).evm@ == w.evm@ && (^w).mich@ == w.mich@ && (^w).burned@ == w.burned@,
})]
pub fn crac_to_mich(w: &mut World, from: usize, to: usize, amt: u64, dust: u64) -> Outcome {
    let src = w.evm[from];
    let dst = w.mich[to];
    let credit = amt - dust; // dust <= amt ⟹ no underflow
    // guard: source funded, destination won't overflow, burned won't overflow
    if src < amt || dst > u64::MAX - credit || w.burned > u64::MAX - dust {
        return Outcome::Reverted; // catchable, zero mutation
    }
    w.evm[from] = src - amt; // debit EVM source
    w.mich[to] = dst + credit; // credit Michelson destination (amt - dust)
    w.burned = w.burned + dust; // realize the dust
    Outcome::Applied
}

/// **Corollary: value is conserved across the crossing.** On `Applied`, the
/// touched EVM cell + touched Michelson cell + `burned` is invariant — the value
/// leaving EVM equals what Michelson receives plus what is burned. This is the
/// local, machinery-free route to the global `Σ + burned` conservation the
/// ATOM-3 theorem asserts.
#[requires(from@ < w.evm@.len())]
#[requires(to@ < w.mich@.len())]
#[requires(dust@ <= amt@)]
#[ensures(match result {
    Outcome::Applied =>
        (^w).evm@[from@]@ + (^w).mich@[to@]@ + (^w).burned@
        == w.evm@[from@]@ + w.mich@[to@]@ + w.burned@,
    Outcome::Reverted =>
        (^w).evm@ == w.evm@ && (^w).mich@ == w.mich@ && (^w).burned@ == w.burned@,
})]
pub fn crac_to_mich_conserves(w: &mut World, from: usize, to: usize, amt: u64, dust: u64) -> Outcome {
    crac_to_mich(w, from, to, amt, dust)
}
