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

// ===========================================================================
// NAC-GAS-2 — the responder bound and the F-0391 sentinel, at model level.
// ===========================================================================

/// Outcome of executing an inbound Michelson call on the Tezos side.
pub enum TezosOutcome {
    /// The gas tracker ran; success.
    Applied { consumed: u64 },
    /// The gas tracker ran; Michelson-level failure (maps to 4xx).
    FailedTracked { consumed: u64 },
    /// Failure BEFORE the tracker starts (early URL/entrypoint parsing) —
    /// the F-0391 path: no consumed figure exists.
    FailedEarly,
}

pub enum RStatus {
    Ok200,
    Err4xx,
}

/// **Current prod responder shape**: early errors ship the `u64::MAX`
/// sentinel in `X-Tezos-Gas-Consumed` (battle-test F-0391 / MR !21715
/// audit caveat).
#[check(terminates)]
#[requires(match outcome {
    TezosOutcome::Applied { consumed } => consumed@ <= limit@,
    TezosOutcome::FailedTracked { consumed } => consumed@ <= limit@,
    TezosOutcome::FailedEarly => true,
})]
#[ensures(match outcome {
    TezosOutcome::Applied { consumed }
        => result.1 == *consumed && result.0 == RStatus::Ok200,
    TezosOutcome::FailedTracked { consumed }
        => result.1 == *consumed && result.0 == RStatus::Err4xx,
    TezosOutcome::FailedEarly
        => result.1@ == u64::MAX@ && result.0 == RStatus::Err4xx,
})]
pub fn responder_current(outcome: &TezosOutcome, limit: u64) -> (RStatus, u64) {
    match outcome {
        TezosOutcome::Applied { consumed } => (RStatus::Ok200, *consumed),
        TezosOutcome::FailedTracked { consumed } => (RStatus::Err4xx, *consumed),
        TezosOutcome::FailedEarly => (RStatus::Err4xx, u64::MAX),
    }
}

/// **Fixed responder shape** (the NAC-GAS-2 acceptance criterion): an
/// early error charges at most the forwarded limit — conservative full
/// charge, but bounded.
#[check(terminates)]
#[requires(match outcome {
    TezosOutcome::Applied { consumed } => consumed@ <= limit@,
    TezosOutcome::FailedTracked { consumed } => consumed@ <= limit@,
    TezosOutcome::FailedEarly => true,
})]
// NAC-GAS-2, the bound itself: the header never exceeds the request's
// forwarded limit.
#[ensures(result.1@ <= limit@)]
#[ensures(match outcome {
    TezosOutcome::Applied { .. } => result.0 == RStatus::Ok200,
    _ => result.0 == RStatus::Err4xx,
})]
pub fn responder_fixed(outcome: &TezosOutcome, limit: u64) -> (RStatus, u64) {
    match outcome {
        TezosOutcome::Applied { consumed } => (RStatus::Ok200, *consumed),
        TezosOutcome::FailedTracked { consumed } => (RStatus::Err4xx, *consumed),
        TezosOutcome::FailedEarly => (RStatus::Err4xx, limit),
    }
}

/// What the EVM precompile frame observes after the gateway processes the
/// response.
pub enum GwResult {
    Success { left: u64 },
    /// The catchable operation-level revert — what a 4xx MUST become.
    Catchable { left: u64 },
    /// The frame is out of gas: the caller's catch logic never sees a
    /// clean revert for the callee.
    OutOfGas,
}

/// `classify_and_charge_crac_response` shape
/// (`runtime_gateway.rs:145`): the consumed header is converted and
/// charged **before** the status is classified — so an oversized header
/// flips the outcome to `OutOfGas` regardless of the status.
#[check(terminates)]
#[ensures({
    let charge = consumed_hdr@ / EVM_GAS_TO_MILLIGAS@;
    if charge > gas_forwarded@ {
        result == GwResult::OutOfGas
    } else {
        match status {
            RStatus::Ok200 => match result {
                GwResult::Success { left } => left@ == gas_forwarded@ - charge,
                _ => false,
            },
            RStatus::Err4xx => match result {
                GwResult::Catchable { left } => left@ == gas_forwarded@ - charge,
                _ => false,
            },
        }
    }
})]
pub fn gateway_classify(status: RStatus, consumed_hdr: u64, gas_forwarded: u64) -> GwResult {
    let charge = match convert(RuntimeId::Tezos, RuntimeId::Ethereum, consumed_hdr) {
        Some(c) => c,
        None => return GwResult::OutOfGas,
    };
    if charge > gas_forwarded {
        return GwResult::OutOfGas;
    }
    match status {
        RStatus::Ok200 => GwResult::Success {
            left: gas_forwarded - charge,
        },
        RStatus::Err4xx => GwResult::Catchable {
            left: gas_forwarded - charge,
        },
    }
}

/// Division by the gas ratio is monotone in the numerator (nudge).
#[logic]
#[requires(0 <= a && a <= b)]
#[ensures(a / EVM_GAS_TO_MILLIGAS@ <= b / EVM_GAS_TO_MILLIGAS@)]
pub fn lemma_div_ratio_mono(a: Int, b: Int) {}

/// **NAC-GAS-2, end to end (fixed shape)**: when the Tezos-side limit is
/// the outbound conversion of the forwarded EVM gas (the gateway's own
/// arithmetic) and the responder respects the bound, classification can
/// NEVER flip to `OutOfGas` — a failure stays a catchable revert, and a
/// success is charged within budget.
#[check(terminates)]
#[requires(gas_forwarded@ * EVM_GAS_TO_MILLIGAS@ <= u64::MAX@)]
#[requires(limit@ == gas_forwarded@ * EVM_GAS_TO_MILLIGAS@)]
#[requires(match outcome {
    TezosOutcome::Applied { consumed } => consumed@ <= limit@,
    TezosOutcome::FailedTracked { consumed } => consumed@ <= limit@,
    TezosOutcome::FailedEarly => true,
})]
#[ensures(match result {
    GwResult::OutOfGas => false,
    GwResult::Catchable { .. } => match outcome {
        TezosOutcome::Applied { .. } => false,
        _ => true,
    },
    GwResult::Success { .. } => match outcome {
        TezosOutcome::Applied { .. } => true,
        _ => false,
    },
})]
pub fn theorem_gas2_fixed_preserves_catchability(
    outcome: &TezosOutcome,
    limit: u64,
    gas_forwarded: u64,
) -> GwResult {
    let (status, hdr) = responder_fixed(outcome, limit);
    proof_assert!(lemma_div_ratio_mono(hdr@, limit@) == ());
    gateway_classify(status, hdr, gas_forwarded)
}

/// **F-0391, as a theorem**: with the CURRENT responder, an early Tezos
/// error (4xx, user-influenceable) plus the charge-before-classify order
/// yields `OutOfGas` at the precompile frame — the catchable revert is
/// lost — for every realistic budget (any forwarded gas below the
/// sentinel's converted value).
#[check(terminates)]
#[requires(gas_forwarded@ < u64::MAX@ / EVM_GAS_TO_MILLIGAS@)]
#[ensures(result == GwResult::OutOfGas)]
pub fn theorem_f0391_sentinel_loses_catchability(
    limit: u64,
    gas_forwarded: u64,
) -> GwResult {
    let (status, hdr) = responder_current(&TezosOutcome::FailedEarly, limit);
    gateway_classify(status, hdr, gas_forwarded)
}
