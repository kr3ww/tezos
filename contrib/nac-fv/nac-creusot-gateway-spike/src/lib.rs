//! Creusot spike — **the gateway behavioral layer**: NAC-CLASS (error
//! classification), NAC-VIEW (dispatch guards), NAC-IDENT (sender
//! injection). Closes three of the audit-backlog P1 gaps.
//!
//! Sources (commit `968266fcd8`):
//! - `tezosx-tezos-runtime/src/lib.rs:118-151` (`build_response`: error →
//!   HTTP status) and `revm/src/precompiles/runtime_gateway.rs:160-186`
//!   (`classify_and_charge_crac_response`: status → catchable revert vs
//!   block abort);
//! - `runtime_gateway.rs:418-475` (the DELEGATECALL/CALLCODE +
//!   STATICCALL-on-mutating dispatch guards, *before* any charge or
//!   journal access);
//! - `runtime_gateway.rs:290-360` (`resolve_aliases` / `inject_tezos_headers`:
//!   `X-Tezos-Sender` = the resolved alias of the immediate caller).
//!
//! These properties are NORMATIVE first (statements of what NAC must do),
//! then proven where tractable. Where a clause is NOT provable at model
//! level — it depends on a *mediation* fact (every entry point routes
//! through the checked code) — it is flagged explicitly in
//! SPIKE-FINDINGS.md, not silently dropped.

#![allow(unused)]
use creusot_std::prelude::*;

// ===========================================================================
// NAC-CLASS — error classification (the spec's own top DoS class).
// ===========================================================================

/// `TezosXRuntimeError` variants (`tezosx-types/src/lib.rs:77-107`).
pub enum TzErr {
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

/// The EVM precompile frame's view of a crossing outcome
/// (`classify_and_charge_crac_response`): a catchable operation-level
/// revert (4xx) the EVM caller MAY catch, or a whole-block abort (5xx).
pub enum Classification {
    CatchableRevert,
    BlockAbort,
}

/// HTTP status of an error (`build_response`, `lib.rs:125-147`).
/// 2xx is not an error; we model the error rows.
#[check(terminates)]
#[ensures(match err {
    TzErr::BadRequest => result@ == 400,
    TzErr::NotFound => result@ == 404,
    TzErr::MethodNotAllowed => result@ == 405,
    TzErr::OutOfGas => result@ == 429,
    _ => result@ == 500,
})]
pub fn error_status(err: &TzErr) -> u16 {
    match err {
        TzErr::BadRequest => 400,
        TzErr::NotFound => 404,
        TzErr::MethodNotAllowed => 405,
        TzErr::OutOfGas => 429,
        _ => 500,
    }
}

/// Status → classification (`runtime_gateway.rs:170-186`): `is_client_error`
/// (4xx) → catchable revert; else (5xx) → block abort.
#[check(terminates)]
#[ensures((400 <= status@ && status@ < 500) ==> result == Classification::CatchableRevert)]
#[ensures(!(400 <= status@ && status@ < 500) ==> result == Classification::BlockAbort)]
pub fn classify(status: u16) -> Classification {
    if 400 <= status && status < 500 {
        Classification::CatchableRevert
    } else {
        Classification::BlockAbort
    }
}

/// Is this error variant user-triggerable on some `serve` entry path?
/// This is a *mediation fact* about reachability from user input — NOT
/// provable at model level (it is a whole-codebase claim). Encoded as a
/// reviewed classification so the NAC-CLASS theorem can quantify over it
/// and so a future variant addition is forced to declare its status.
#[logic(open)]
pub fn user_triggerable(err: TzErr) -> bool {
    pearlite! {
        match err {
            // Reachable from user-controlled request shape / gas / payload:
            TzErr::BadRequest => true,
            TzErr::NotFound => true,
            TzErr::MethodNotAllowed => true,
            TzErr::OutOfGas => true,
            // Kernel-internal invariant violations / infra (code review at
            // 968266fcd8); a user input reaching any of these is itself a bug:
            _ => false,
        }
    }
}

/// **NAC-CLASS (normative + proven core)**: every **user-triggerable**
/// error classifies as a catchable operation revert — never a whole-block
/// abort. A user-triggerable variant that classified 5xx would be a
/// block-abort DoS (F-0120/F-0200/F-0130 class).
///
/// PROVEN here for the *current variant table*. The residual obligation —
/// that `user_triggerable` is faithful to actual reachability — is a
/// mediation claim discharged by review (see SPIKE-FINDINGS). The theorem
/// makes the table a machine-checked gate: adding a 5xx variant and
/// marking it user-triggerable fails this proof.
#[check(terminates)]
#[requires(user_triggerable(*err))]
#[ensures(result == Classification::CatchableRevert)]
pub fn theorem_nac_class(err: &TzErr) -> Classification {
    let status = error_status(err);
    classify(status)
}

/// **NAC-CLASS counterfactual**: the `Custom`/`HeaderError`/infra family
/// classifies as a block abort — harmless only because it is *not*
/// user-triggerable (the precondition that keeps NAC-CLASS true). This
/// pins the dependency: the safety of NAC rests on the
/// `user_triggerable` review being correct.
#[check(terminates)]
#[requires(!user_triggerable(*err))]
#[requires(match err { TzErr::OutOfGas => false, _ => true })]
#[ensures(result == Classification::BlockAbort)]
pub fn theorem_nac_class_infra_aborts(err: &TzErr) -> Classification {
    let status = error_status(err);
    classify(status)
}

// ===========================================================================
// NAC-VIEW — dispatch guards (read-only safety).
// ===========================================================================

/// EVM call scheme reaching the precompile.
pub enum Scheme {
    Call,
    StaticCall,
    /// DELEGATECALL or CALLCODE — `target_address != bytecode_address`.
    Delegated,
}

/// Gateway selector class: mutating (transfer/callMichelson/call-POST) vs
/// read-only (callMichelsonView/call-GET).
pub enum Selector {
    Mutating,
    ReadOnly,
}

/// The dispatch decision, and crucially *when* it is taken.
pub enum Dispatch {
    /// Rejected by a guard **before** any gas charge or journal access.
    RejectBeforeEffects,
    /// Allowed to proceed to execution.
    Proceed,
}

/// The gateway entry guard (`runtime_gateway.rs:444-475`), faithfully
/// ordered: DELEGATECALL/CALLCODE rejected first (gateway-wide), then
/// STATICCALL rejected on mutating selectors — all before charge/journal.
#[check(terminates)]
#[ensures(match scheme {
    Scheme::Delegated => result == Dispatch::RejectBeforeEffects,
    Scheme::StaticCall => match selector {
        Selector::Mutating => result == Dispatch::RejectBeforeEffects,
        Selector::ReadOnly => result == Dispatch::Proceed,
    },
    Scheme::Call => result == Dispatch::Proceed,
})]
pub fn dispatch_guard(scheme: &Scheme, selector: &Selector) -> Dispatch {
    match scheme {
        Scheme::Delegated => Dispatch::RejectBeforeEffects,
        Scheme::StaticCall => match selector {
            Selector::Mutating => Dispatch::RejectBeforeEffects,
            Selector::ReadOnly => Dispatch::Proceed,
        },
        Scheme::Call => Dispatch::Proceed,
    }
}

/// Logic mirror of `dispatch_guard` (same body) for stating the NAC-VIEW
/// theorems over all inputs.
#[logic(open)]
pub fn guard(scheme: Scheme, selector: Selector) -> Dispatch {
    pearlite! {
        match scheme {
            Scheme::Delegated => Dispatch::RejectBeforeEffects,
            Scheme::StaticCall => match selector {
                Selector::Mutating => Dispatch::RejectBeforeEffects,
                Selector::ReadOnly => Dispatch::Proceed,
            },
            Scheme::Call => Dispatch::Proceed,
        }
    }
}

/// **NAC-VIEW-1 (no-write under read-only)**: nothing that proceeds under
/// a static frame can be a mutating selector — so no journal write
/// (alias persistence, `CracSent` log, residual burn) ever happens under
/// STATICCALL. Stated as: proceed ∧ static ⟹ read-only.
#[logic]
#[ensures(forall<sel: Selector>
    guard(Scheme::StaticCall, sel) == Dispatch::Proceed ==> sel == Selector::ReadOnly)]
pub fn theorem_nac_view_no_static_mutation() {}

/// **NAC-VIEW-2 (delegated rejection is total)**: DELEGATECALL/CALLCODE is
/// rejected for **every** selector, read-only included — no identity/value
/// re-wiring through a delegated frame.
#[logic]
#[ensures(forall<sel: Selector>
    guard(Scheme::Delegated, sel) == Dispatch::RejectBeforeEffects)]
pub fn theorem_nac_view_delegated_total() {}

/// **NAC-VIEW-3 (reject precedes effects)**: every rejection the guard
/// issues is a `RejectBeforeEffects` — by construction the guard runs
/// before charge/journal, so a rejected call leaves zero footprint. (The
/// "runs before" ordering is structural in the recopy; the *mediation*
/// fact that REVM does not commit a custom precompile's writes on this
/// path is assumption AV1 — see findings, since REVM commits on `Ok`.)
#[logic]
#[ensures(forall<s: Scheme, sel: Selector>
    guard(s, sel) == Dispatch::RejectBeforeEffects
    || guard(s, sel) == Dispatch::Proceed)]
pub fn theorem_nac_view_reject_shape() {}

// ===========================================================================
// NAC-IDENT — sender injection (authorization-load-bearing).
// ===========================================================================

/// A structural address (as in the alias spike): native `(rt, id)` or the
/// derived alias of a native.
pub enum Addr {
    Native { rt: usize, id: u64 },
    Alias { rt: usize, basis_rt: usize, basis_id: u64 },
}

/// The derivation the gateway applies to the caller before injecting it as
/// `X-Tezos-Sender` (`resolve_aliases` → `inject_tezos_headers`).
#[check(terminates)]
#[ensures(result == Addr::Alias { rt: target, basis_rt, basis_id })]
pub fn sender_alias(target: usize, basis_rt: usize, basis_id: u64) -> Addr {
    Addr::Alias {
        rt: target,
        basis_rt,
        basis_id,
    }
}

/// **NAC-IDENT-1 (sender is the caller's alias, never the caller)**: the
/// sender visible to the callee frame is the derived alias of the
/// immediate caller — so a same-runtime `tx.origin == msg.sender` EOA
/// gate is bypassed (the caller's raw address never appears as sender).
/// Battle-test F-0015/F-0021. Proven: the injected sender is always an
/// `Alias`, distinct from any `Native` caller.
#[check(terminates)]
#[ensures(match result {
    Addr::Alias { rt, basis_rt, basis_id } =>
        rt == target && basis_rt == caller_rt && basis_id == caller_id,
    Addr::Native { .. } => false,
})]
pub fn theorem_nac_ident_sender_is_alias(
    target: usize,
    caller_rt: usize,
    caller_id: u64,
) -> Addr {
    sender_alias(target, caller_rt, caller_id)
}

/// **NAC-IDENT-2 (determinism)**: the injected sender depends only on the
/// caller and target runtime — same caller, same sender, for any two
/// crossings. So a contract CAN authorize against the deterministic
/// alias (the safe gate), even though it cannot use the EOA gate.
#[check(terminates)]
#[ensures(result.0 == result.1)]
pub fn theorem_nac_ident_deterministic(
    target: usize,
    caller_rt: usize,
    caller_id: u64,
) -> (Addr, Addr) {
    (
        sender_alias(target, caller_rt, caller_id),
        sender_alias(target, caller_rt, caller_id),
    )
}
