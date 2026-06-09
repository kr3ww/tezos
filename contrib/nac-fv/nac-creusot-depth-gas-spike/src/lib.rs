//! Creusot spike — **NAC-DEPTH + NAC-GAS-1** (pure value layer).
//!
//! **Source of recopy** (commit `968266fcd8`):
//! - `etherlink/kernel_latest/tezosx-types/src/headers.rs:108-115`
//!   (`check_crac_depth`) and `tezosx-types/src/lib.rs:45` (`MAX_CRAC_DEPTH`);
//! - `tezosx-types/src/lib.rs:268-281` (`gas::convert`) and
//!   `tezosx-constants` (`EVM_GAS_TO_MILLIGAS = 100`).
//!
//! Audited patches (see SPIKE-FINDINGS.md):
//!   P1. `TezosXRuntimeError`'s `String` payloads dropped (Creusot does not
//!       handle `format!`); the **variant** is the semantics under proof —
//!       the kernel classifies HTTP status (4xx revert vs 5xx block-abort)
//!       from the variant alone, never from the message.
//!   P2. derives / `thiserror` attributes dropped (no semantics).
//!
//! **Spec proven** (tezos-x `docs/nac-creusot-spec.md` § 4.1):
//! - NAC-DEPTH: `check_crac_depth(d) = Ok` ⟺ `d ≤ 128`, and the **only**
//!   error ever produced is `BadRequest` — the catchable, operation-level
//!   revert. Producing any 5xx-classified variant (`HeaderError`, `Custom`,
//!   `Runtime`, …) on this user-triggerable path would be a block-abort DoS
//!   (battle-test F-0120/F-0200 class); that is now a machine obligation.
//! - NAC-GAS-1: conversion soundness (E→T exact `×100` with explicit
//!   overflow, T→E floor `÷100`, identity otherwise), the round-trip loss
//!   bound `0 ≤ loss < 100` (never negative — no gas minting), exact E→T→E
//!   round-trip, and monotonicity (no overflow inversion).

use creusot_std::prelude::*;

/// Verbatim from `tezosx-types/src/lib.rs:45`.
pub const MAX_CRAC_DEPTH: u32 = 128;

/// Verbatim from `tezosx-constants` (`EVM_GAS_TO_MILLIGAS`).
pub const EVM_GAS_TO_MILLIGAS: u64 = 100;

/// Variant skeleton of `tezosx-types/src/lib.rs:77-107` — patch P1: payloads
/// dropped. The 4xx/5xx classification the gateways apply is per-variant:
/// `BadRequest`/`NotFound`/`MethodNotAllowed`/`OutOfGas` → 4xx (catchable
/// revert); everything else → 5xx (block abort).
pub enum TezosXRuntimeError {
    RuntimeNotFound,
    ConversionError,
    Runtime,
    Storage,
    Path,
    Custom,
    BadRequest,
    NotFound,
    MethodNotAllowed,
    HeaderError,
    OutOfGas,
}

/// Verbatim from `tezosx-types/src/lib.rs:126-133` (minus encodings, P2).
pub enum RuntimeId {
    Tezos,
    Ethereum,
}

// ---------------------------------------------------------------------------
// NAC-DEPTH
// ---------------------------------------------------------------------------

/// Body verbatim from `headers.rs:108-115`, patch P1 (no `format!` payload).
///
/// The two ensures are the whole of NAC-DEPTH: the cap is an iff (the cap
/// value itself is allowed), and the *only* reachable error is the catchable
/// `BadRequest` — never a 5xx-classified variant.
#[check(terminates)]
#[ensures((result == Ok(())) == (depth@ <= MAX_CRAC_DEPTH@))]
#[ensures((result == Err(TezosXRuntimeError::BadRequest)) == (depth@ > MAX_CRAC_DEPTH@))]
pub fn check_crac_depth(depth: u32) -> Result<(), TezosXRuntimeError> {
    if depth > MAX_CRAC_DEPTH {
        return Err(TezosXRuntimeError::BadRequest);
    }
    Ok(())
}

// ---------------------------------------------------------------------------
// NAC-GAS-1
// ---------------------------------------------------------------------------

/// Body verbatim from `tezosx-types/src/lib.rs:273-281`.
///
/// Full functional characterization:
/// - E→T: exact `×EVM_GAS_TO_MILLIGAS`, `None` exactly on u64 overflow;
/// - T→E: total, floor `÷EVM_GAS_TO_MILLIGAS` (Pearlite `/` on
///   non-negative `Int` agrees with Rust `u64` truncation);
/// - same-runtime: identity.
#[check(terminates)]
#[ensures(match (source, target) {
    (RuntimeId::Ethereum, RuntimeId::Tezos) => match result {
        Some(g) => g@ == gas@ * EVM_GAS_TO_MILLIGAS@,
        None => gas@ * EVM_GAS_TO_MILLIGAS@ > u64::MAX@,
    },
    (RuntimeId::Tezos, RuntimeId::Ethereum) => match result {
        Some(g) => g@ == gas@ / EVM_GAS_TO_MILLIGAS@,
        None => false,
    },
    _ => result == Some(gas),
})]
pub fn convert(source: RuntimeId, target: RuntimeId, gas: u64) -> Option<u64> {
    match (source, target) {
        (RuntimeId::Ethereum, RuntimeId::Tezos) => gas.checked_mul(EVM_GAS_TO_MILLIGAS),
        (RuntimeId::Tezos, RuntimeId::Ethereum) => Some(gas / EVM_GAS_TO_MILLIGAS),
        _ => Some(gas),
    }
}

/// **Loss bound** (T→E truncation): converting Tezos milligas to EVM gas
/// loses `0 ≤ loss < 100` milligas — strictly less than one EVM gas unit,
/// and never negative (truncation cannot *mint* gas).
#[check(terminates)]
#[ensures(match result {
    Some(ge) => {
        let loss = gas@ - ge@ * EVM_GAS_TO_MILLIGAS@;
        0 <= loss && loss < EVM_GAS_TO_MILLIGAS@
    }
    None => false,
})]
pub fn tezos_to_evm_loss_bound(gas: u64) -> Option<u64> {
    convert(RuntimeId::Tezos, RuntimeId::Ethereum, gas)
}

/// **Exact round-trip** E→T→E: forwarding an EVM gas limit to the Tezos
/// runtime and converting back is the identity (whenever the outbound
/// conversion did not overflow).
#[check(terminates)]
#[ensures(match result {
    Some(g) => g@ == gas@,
    None => gas@ * EVM_GAS_TO_MILLIGAS@ > u64::MAX@,
})]
pub fn evm_roundtrip_exact(gas: u64) -> Option<u64> {
    match convert(RuntimeId::Ethereum, RuntimeId::Tezos, gas) {
        Some(milligas) => convert(RuntimeId::Tezos, RuntimeId::Ethereum, milligas),
        None => None,
    }
}

/// **Monotonicity / no overflow inversion**: for `g1 ≤ g2`, a converted
/// `g1` never exceeds a converted `g2`, and `g1` cannot overflow if `g2`
/// does not (the `(None, Some)` case is proven unreachable).
#[check(terminates)]
#[requires(g1@ <= g2@)]
#[ensures(match (result.0, result.1) {
    (Some(a), Some(b)) => a@ <= b@,
    (Some(_), None) => true,
    (None, Some(_)) => false,
    (None, None) => true,
})]
pub fn convert_monotone(
    source: RuntimeId,
    target: RuntimeId,
    g1: u64,
    g2: u64,
) -> (Option<u64>, Option<u64>) {
    // Patch P3: `RuntimeId` is `Copy` in prod (derive dropped, P2) — rebuild
    // the variants by match instead of copying. Behaviour-equal.
    let (s2, t2) = (
        match source {
            RuntimeId::Tezos => RuntimeId::Tezos,
            RuntimeId::Ethereum => RuntimeId::Ethereum,
        },
        match target {
            RuntimeId::Tezos => RuntimeId::Tezos,
            RuntimeId::Ethereum => RuntimeId::Ethereum,
        },
    );
    (convert(source, target, g1), convert(s2, t2, g2))
}
