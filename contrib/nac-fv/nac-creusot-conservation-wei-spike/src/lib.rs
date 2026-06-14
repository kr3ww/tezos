//! Creusot spike — **H2: conservation at the real wei range, not a `u64` ceiling**
//! (audit 2026-06-14).
//!
//! `NAC-ATOM-3` tez conservation is proved (atom-spike) on a `Vec<u64>` ledger
//! with `u64::MAX` guards. But the real cross-runtime credit/balance is **`U256`
//! wei** (`revm/src/lib.rs` credit `(Address, U256)`; `account.rs` `balance:
//! U256`). The audit (H2) gave a witness: a single account holding **19 TEZ =
//! 1.9×10¹⁹ wei > u64::MAX (1.84×10¹⁹)** cannot even be represented in the
//! model's `u64` slot — so the conservation theorem is proved *out of domain*
//! for real wei, not as a conservative abstraction.
//!
//! This spike re-states conservation over **`u128`**, which holds the **entire
//! reachable wei supply** (total ≈ 1.1×10⁹ tez × 10¹⁸ wei/tez ≈ 1.1×10²⁷ wei)
//! with a > 3×10¹¹ margin below `u128::MAX` (≈ 3.4×10³⁸) — so **no real ledger
//! state is out of domain** (unlike the `u64` model). The conservation equation
//! is stated over `Int` (the `@` values), so it is **exact** — no wrap, no
//! ceiling in the claim itself. (Tier B: `u128` carrier covering the reachable
//! domain; the literal `U256` type is a Tier-A refinement.)

use creusot_std::prelude::*;

/// A cross-runtime **transfer** of `amt` wei from `from` to `to`. Faithful shape
/// of `cross_runtime_transfer`'s value move (debit one, credit the other).
/// Conserves value: the post-balances sum to the pre-balances sum, **exactly**
/// (the equation is over `Int`).
#[requires(amt@ <= from@)] // no underflow on the debit
#[requires(to@ + amt@ <= u128::MAX@)] // the credit fits (holds: total supply << u128::MAX)
#[ensures(result.0@ + result.1@ == from@ + to@)] // value conserved, exact, full range
#[ensures(result.0@ == from@ - amt@ && result.1@ == to@ + amt@)]
pub fn transfer(from: u128, to: u128, amt: u128) -> (u128, u128) {
    (from - amt, to + amt)
}

/// A **fee/burn**: `amt` wei leaves `from` and is added to the running `burned`
/// total. Net-burn conservation: `from + burned` is invariant (no mint, value
/// only debited and tracked).
#[requires(amt@ <= from@)]
#[requires(burned@ + amt@ <= u128::MAX@)]
#[ensures(result.0@ + result.1@ == from@ + burned@)] // (balance + burned) conserved
pub fn burn(from: u128, amt: u128, burned: u128) -> (u128, u128) {
    (from - amt, burned + amt)
}

/// **The witness the audit asked for:** a balance *above* `u64::MAX` is
/// representable here and transfers conservatively — exactly the state the `u64`
/// model could not hold. `19 TEZ = 19 × 10¹⁸ = 1.9×10¹⁹ wei`; `u64::MAX ≈
/// 1.84×10¹⁹`, so this balance overflows `u64` but is fine in `u128`.
#[ensures(result.0@ + result.1@ == 19_000_000_000_000_000_000u128@) ] // sum conserved
#[ensures(19_000_000_000_000_000_000u128@ > u64::MAX@)] // and it exceeds the old u64 ceiling
pub fn witness_above_u64_max() -> (u128, u128) {
    let from: u128 = 19_000_000_000_000_000_000; // 19 TEZ in wei — > u64::MAX
    transfer(from, 0, 5_000_000_000_000_000_000)
}

/// Two transfers in sequence still conserve (multi-leg, at wei range): value
/// debited from `a`, routed through `b`, to `c` — `a+b+c` invariant.
#[requires(amt1@ <= a@ && b@ + amt1@ <= u128::MAX@)]
#[requires(amt2@ <= b@ + amt1@ && c@ + amt2@ <= u128::MAX@)]
#[ensures(result.0@ + result.1@ + result.2@ == a@ + b@ + c@)]
pub fn two_leg(a: u128, b: u128, c: u128, amt1: u128, amt2: u128) -> (u128, u128, u128) {
    let (a1, b1) = transfer(a, b, amt1); // a -> b
    let (b2, c1) = transfer(b1, c, amt2); // b -> c
    (a1, b2, c1)
}
