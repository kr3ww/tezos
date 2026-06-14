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
// result is fully determined by the pre-state guard (funded + no overflow):
#[ensures((match result { Outcome::Applied => true, _ => false }) == (w.evm@[from@]@ >= amt@
          && w.mich@[to@]@ <= u64::MAX@ - (amt@ - dust@)
          && w.burned@ <= u64::MAX@ - dust@))]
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

/// The reverse crossing **Michelson → EVM**: debit the Michelson source by `amt`,
/// credit the EVM destination by `amt − dust`, burn `dust`. Mirror of
/// `crac_to_mich`; `Applied` carries the exact transfer, `Reverted` is atomic.
#[requires(from@ < w.mich@.len())]
#[requires(to@ < w.evm@.len())]
#[requires(dust@ <= amt@)]
#[ensures((^w).evm@.len() == w.evm@.len())]
#[ensures((^w).mich@.len() == w.mich@.len())]
// result is fully determined by the pre-state guard (funded + no overflow):
#[ensures((match result { Outcome::Applied => true, _ => false }) == (w.mich@[from@]@ >= amt@
          && w.evm@[to@]@ <= u64::MAX@ - (amt@ - dust@)
          && w.burned@ <= u64::MAX@ - dust@))]
#[ensures(match result {
    Outcome::Applied => {
        (^w).mich@[from@]@ == w.mich@[from@]@ - amt@
        && (^w).evm@[to@]@ == w.evm@[to@]@ + (amt@ - dust@)
        && (^w).burned@ == w.burned@ + dust@
        && (forall<i: Int> 0 <= i && i < w.mich@.len() && i != from@
            ==> (^w).mich@[i] == w.mich@[i])
        && (forall<i: Int> 0 <= i && i < w.evm@.len() && i != to@
            ==> (^w).evm@[i] == w.evm@[i])
    }
    Outcome::Reverted =>
        (^w).evm@ == w.evm@ && (^w).mich@ == w.mich@ && (^w).burned@ == w.burned@,
})]
pub fn crac_to_evm(w: &mut World, from: usize, to: usize, amt: u64, dust: u64) -> Outcome {
    let src = w.mich[from];
    let dst = w.evm[to];
    let credit = amt - dust;
    if src < amt || dst > u64::MAX - credit || w.burned > u64::MAX - dust {
        return Outcome::Reverted;
    }
    w.mich[from] = src - amt;
    w.evm[to] = dst + credit;
    w.burned = w.burned + dust;
    Outcome::Applied
}

/// **Round-trip (chain abstraction), success path: EVM `acc` → Michelson `m` →
/// EVM `acc`.** Under preconditions that fund both legs, the value leaves an EVM
/// account to a Michelson account and returns: the EVM account nets to
/// `initial − 2·dust` (two crossing costs), the Michelson account is restored,
/// and the `2·dust` is conserved into `burned`. This is the realistic
/// cross-runtime round-trip cost — the value isn't lost, it is the two crossings'
/// realized dust. (`acc`/`m` are independent ledgers, so the legs don't alias.)
#[requires(acc@ < w.evm@.len())]
#[requires(m@ < w.mich@.len())]
#[requires(2 * dust@ <= amt@)]
#[requires(w.evm@[acc@]@ >= amt@)] // leg 1 funded
#[requires(w.mich@[m@]@ <= u64::MAX@ - (amt@ - dust@))] // leg 1: m won't overflow
#[requires(w.burned@ + 2 * dust@ <= u64::MAX@)] // both burns fit
#[ensures((^w).evm@[acc@]@ == w.evm@[acc@]@ - 2 * dust@)] // paid exactly two crossing costs
#[ensures((^w).mich@[m@] == w.mich@[m@])] // Michelson account restored
#[ensures((^w).burned@ == w.burned@ + 2 * dust@)] // value conserved into burned
pub fn round_trip(w: &mut World, acc: usize, m: usize, amt: u64, dust: u64) {
    // leg 1: EVM acc -> Michelson m  (m receives amt - dust)
    let r1 = crac_to_mich(w, acc, m, amt, dust);
    proof_assert!((match r1 { Outcome::Applied => true, _ => false })); // guards hold by precondition
    // leg 2: Michelson m -> EVM acc  (acc receives (amt-dust) - dust = amt - 2*dust)
    let r2 = crac_to_evm(w, m, acc, amt - dust, dust);
    proof_assert!((match r2 { Outcome::Applied => true, _ => false })); // m now funded, acc/ burned fit
}
