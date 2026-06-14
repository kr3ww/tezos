//! Creusot spike — **success-path, cross-runtime crossing: FAITHFUL wei↔mutez
//! model (truncation + residue destruction)** (audit-corrected 2026-06-14).
//!
//! An earlier version of this spike modelled the EVM→Michelson crossing as
//! `mich += amt − dust` with `dust` *conserved* into a `burned` sink. A fidelity
//! audit found that **invented**: production debits the **full wei** amount,
//! credits `floor(wei / 10¹²)` **mutez**, and **destroys** the sub-mutez residue
//! (it zeroes the gateway precompile's balance — `burn_gateway_residual` →
//! `set_balance(U256::ZERO)`, `revm/src/precompiles/runtime_gateway.rs:550`). The
//! residue is **not** conserved anywhere, and the two runtimes use **different
//! units** (EVM = `U256` wei, Michelson = `u64` mutez, ratio `10¹²`) — which is
//! exactly where the loss arises (`parse_tez_to_mutez` truncates, `headers.rs:165`).
//!
//! This rewrite is faithful to that mechanism:
//!   - **EVM ledger in wei** (`u128` — covers the reachable wei supply, cf. the
//!     H2 wei-range spike), **Michelson ledger in mutez** (`u64`).
//!   - **EVM → Michelson** (`crac_to_mich`, lossy): debit full `amt` wei, credit
//!     `floor(amt / 10¹²)` mutez, **destroy** the residue (no sink). The
//!     destroyed value is proved to be exactly `amt mod 10¹²` (sub-mutez, `< 10¹²`).
//!   - **Michelson → EVM** (`crac_to_evm`, lossless): debit `amt` mutez, credit
//!     `amt · 10¹²` wei — exact, no dust (the up-conversion multiplies).
//!   - **round-trip** (`round_trip`): EVM→Michelson→EVM nets a loss of **exactly
//!     the first leg's truncation residue** (`< 10¹²` wei) — value is NOT
//!     conserved; the honest cross-runtime cost.
//!
//! `Outcome::Applied` still carries the **exact** intended transition — now with
//! the real truncation/destruction semantics, not an invented conserved dust.

use creusot_std::prelude::*;

/// Wei per mutez: `10¹²` (1 ETH = `10¹⁸` wei, 1 TEZ = `10⁶` mutez).
pub const MUTEZ_WEI: u128 = 1_000_000_000_000;

/// A two-runtime world. EVM balances are **wei** (`u128`); Michelson balances are
/// **mutez** (`u64`). There is **no** dust sink — destroyed residue simply leaves
/// the system (faithful to `burn_gateway_residual`).
pub struct World {
    pub evm: Vec<u128>,
    pub mich: Vec<u64>,
}

pub enum Outcome {
    Applied,
    Reverted,
}

/// **EVM → Michelson crossing (lossy).** Debit the full `amt` wei from the EVM
/// source; credit `floor(amt / 10¹²)` mutez to the Michelson destination; the
/// sub-mutez residue `amt mod 10¹²` is **destroyed** (no sink). `Applied` carries
/// the exact transition; `Reverted` leaves both ledgers unchanged.
#[requires(from@ < w.evm@.len())]
#[requires(to@ < w.mich@.len())]
#[ensures((^w).evm@.len() == w.evm@.len())]
#[ensures((^w).mich@.len() == w.mich@.len())]
#[ensures((match result { Outcome::Applied => true, _ => false }) == (w.evm@[from@]@ >= amt@
          && amt@ / MUTEZ_WEI@ <= u64::MAX@
          && w.mich@[to@]@ <= u64::MAX@ - amt@ / MUTEZ_WEI@))]
#[ensures(match result {
    Outcome::Applied => {
        (^w).evm@[from@]@ == w.evm@[from@]@ - amt@                  // full wei debited
        && (^w).mich@[to@]@ == w.mich@[to@]@ + (amt@ / MUTEZ_WEI@)  // floor mutez credited
        && (forall<i: Int> 0 <= i && i < w.evm@.len() && i != from@
            ==> (^w).evm@[i] == w.evm@[i])
        && (forall<i: Int> 0 <= i && i < w.mich@.len() && i != to@
            ==> (^w).mich@[i] == w.mich@[i])
    }
    Outcome::Reverted => (^w).evm@ == w.evm@ && (^w).mich@ == w.mich@,
})]
pub fn crac_to_mich(w: &mut World, from: usize, to: usize, amt: u128) -> Outcome {
    let src = w.evm[from];
    let dst = w.mich[to];
    let credit128 = amt / MUTEZ_WEI; // floor division (truncates sub-mutez)
    let max_mutez: u128 = u64::MAX as u128;
    if src < amt || credit128 > max_mutez || (dst as u128) > max_mutez - credit128 {
        return Outcome::Reverted; // underfunded / mutez overflow: catchable, zero mutation
    }
    let credit = credit128 as u64; // fits u64 (guarded)
    w.evm[from] = src - amt; // debit the FULL wei amount
    w.mich[to] = dst + credit; // credit the floor mutez; residue is simply not credited (destroyed)
    Outcome::Applied
}

/// **The destroyed residue is exactly `amt mod 10¹²`, and it is sub-mutez
/// (`< 10¹²` wei).** Value is *not* conserved across the lossy crossing — this
/// quantifies the (bounded) loss the truncation destroys.
#[requires(from@ < w.evm@.len())]
#[requires(to@ < w.mich@.len())]
#[ensures(match result {
    Outcome::Applied => {
        // wei out of EVM = amt;  mutez credited = amt/10¹²;  destroyed = amt mod 10¹².
        let destroyed = amt@ - (amt@ / MUTEZ_WEI@) * MUTEZ_WEI@;
        0 <= destroyed && destroyed < MUTEZ_WEI@
    }
    Outcome::Reverted => (^w).evm@ == w.evm@ && (^w).mich@ == w.mich@,
})]
pub fn crac_to_mich_residue_bound(w: &mut World, from: usize, to: usize, amt: u128) -> Outcome {
    crac_to_mich(w, from, to, amt)
}

/// **Michelson → EVM crossing (lossless).** Debit `amt` mutez from the Michelson
/// source; credit `amt · 10¹²` wei to the EVM destination — exact, no dust (the
/// up-conversion multiplies). `Applied` carries the exact transition.
#[requires(from@ < w.mich@.len())]
#[requires(to@ < w.evm@.len())]
#[ensures((^w).evm@.len() == w.evm@.len())]
#[ensures((^w).mich@.len() == w.mich@.len())]
#[ensures((match result { Outcome::Applied => true, _ => false }) == (w.mich@[from@]@ >= amt@
          && w.evm@[to@]@ <= u128::MAX@ - amt@ * MUTEZ_WEI@))]
#[ensures(match result {
    Outcome::Applied => {
        (^w).mich@[from@]@ == w.mich@[from@]@ - amt@                // mutez debited
        && (^w).evm@[to@]@ == w.evm@[to@]@ + amt@ * MUTEZ_WEI@      // exact wei credited
        && (forall<i: Int> 0 <= i && i < w.mich@.len() && i != from@
            ==> (^w).mich@[i] == w.mich@[i])
        && (forall<i: Int> 0 <= i && i < w.evm@.len() && i != to@
            ==> (^w).evm@[i] == w.evm@[i])
    }
    Outcome::Reverted => (^w).evm@ == w.evm@ && (^w).mich@ == w.mich@,
})]
pub fn crac_to_evm(w: &mut World, from: usize, to: usize, amt: u64) -> Outcome {
    let src = w.mich[from];
    let dst = w.evm[to];
    let credit: u128 = (amt as u128) * MUTEZ_WEI; // exact up-conversion (no truncation)
    if src < amt || dst > u128::MAX - credit {
        return Outcome::Reverted;
    }
    w.mich[from] = src - amt; // debit mutez source
    w.evm[to] = dst + credit; // credit exact wei
    Outcome::Applied
}

/// **Round-trip (chain abstraction), FAITHFUL: EVM `acc` → Michelson `m` → EVM
/// `acc`.** A value crosses down (lossy floor truncation) then back up (exact
/// ×10¹²). The EVM account nets a loss of **exactly the first leg's truncation
/// residue** (`amt mod 10¹²` wei, sub-mutez) — value is **NOT conserved** (the
/// residue was destroyed on the way down); the Michelson account is restored.
/// This is the honest cross-runtime round-trip cost (the earlier
/// conserved-`burned` round-trip was an audit-flagged fiction).
#[requires(acc@ < w.evm@.len())]
#[requires(m@ < w.mich@.len())]
#[requires(w.evm@[acc@]@ >= amt@)] // leg 1 funded
#[requires(amt@ / MUTEZ_WEI@ <= u64::MAX@)] // mutez credit fits u64
#[requires(w.mich@[m@]@ <= u64::MAX@ - amt@ / MUTEZ_WEI@)] // leg 1: no mutez overflow
#[ensures((^w).evm@[acc@]@ == w.evm@[acc@]@ - (amt@ - (amt@ / MUTEZ_WEI@) * MUTEZ_WEI@))] // net loss = residue
#[ensures((^w).mich@[m@] == w.mich@[m@])] // Michelson account restored
pub fn round_trip(w: &mut World, acc: usize, m: usize, amt: u128) {
    let credit = (amt / MUTEZ_WEI) as u64; // floor mutez (fits u64 by precondition)
    let r1 = crac_to_mich(w, acc, m, amt); // down: lossy
    proof_assert!(match r1 { Outcome::Applied => true, _ => false });
    let r2 = crac_to_evm(w, m, acc, credit); // up: exact ×10¹²
    proof_assert!(match r2 { Outcome::Applied => true, _ => false });
}
