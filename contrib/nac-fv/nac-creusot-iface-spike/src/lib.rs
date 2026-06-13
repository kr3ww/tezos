//! NAC A18 — the Michelson-interpreter interface contract: the explicit,
//! single-source seam between the NAC campaign (this repo) and the
//! `michelson-fv` campaign (tezos/tezos @ `francoisthire/michelson-fv`).
//!
//! WHAT THIS IS (and is NOT). This file does NOT prove anything new — it
//! is a `#[trusted]` DECLARATION of the contract NAC assumes about the
//! Michelson interpreter at its single durable-write seam.
//!
//! AUDIT RESULT (independent, 2026-06-13): effect confinement (A18.1) is
//! **POSITED ON BOTH SIDES** — it is a SHARED MODELLING ASSUMPTION, NOT a
//! theorem `michelson-fv` discharges. `michelson-fv` proves the
//! interpreter is a correct STACK TRANSFORMER (`interp ≡ denote` over
//! `Seq<Value>`; every green ensures constrains the STACK, never a
//! `(storage', ops)` output) and separately proves conservation over an
//! ASSUMED `Operation` queue (`conservation-spike/src/lib.rs:3` states
//! the `(param,storage)->(ops,storage)` shape in a PROSE COMMENT, never a
//! theorem; `g8-spike:53-63` proves per-opcode op-push WIRING but with
//! `ops: &mut Vec` it DEFINES effects to flow through the returned vector
//! rather than proving the interpreter has no other channel). So
//! composing NAC and `michelson-fv` does NOT remove A18.1 — the posit is
//! common to both. This is the honest negative result; the file is kept
//! as the EXPLICIT, NAMED record of that shared axiom + the missing
//! obligation that would actually discharge it (MIR-EFFECT-CONFINE,
//! now scoped on the MIR-FV side: `tezos-x/docs/mir-creusot-spec.md`
//! § MIR-EFFECT-CONFINE + plan step #5 + assumption M7 — this artifact
//! and that property are the two sides of the bilateral interface).
//!
//! WHY NAC NEEDS THIS. The NAC safety proofs show "the durable subtree
//! under the A7 snapshot root reverts atomically". For that to mean
//! "the Michelson CONTRACT's effects revert atomically", the
//! interpreter's durable footprint must be EXACTLY the storage value the
//! runtime then persists (`set_storage`, `tezos_execution/src/lib.rs:1006`
//! @ 92c762837e) plus the operations it returns — with NO durable write
//! by any other channel. NAC does NOT need the interpreter to compute
//! the RIGHT storage (atomicity/conservation hold whatever the contract
//! computes); it needs the interpreter's effect to be CONFINED to the
//! snapshot-covered output. That confinement is the seam.
#![cfg_attr(not(creusot), allow(unused))]
use creusot_std::logic::Seq;
use creusot_std::prelude::*;

/// Opaque Michelson value (param / storage cell). Content irrelevant to
/// the seam — NAC reasons about the FOOTPRINT, not the values.
pub struct MVal(pub u64);

/// A deferred operation the interpreter RETURNS (TransferTokens, Emit,
/// CreateContract, SetDelegate). In prod these are pushed on the stack
/// and applied by the CRAC layer (`execute_internal_operations`) — they
/// are NOT durable writes performed by the interpreter itself.
pub struct DeferredOp(pub u64);

/// The interpreter's full observable result on the durable axis:
/// the new storage cell + the returned operation list. The contract's
/// claim is that THIS triple is the interpreter's ENTIRE durable-
/// relevant effect.
pub enum InterpResult {
    /// Normal return: persist `storage'`, queue `ops`.
    Ok { storage: MVal, ops: Seq<DeferredOp> },
    /// FAILWITH / gas exhaustion / typing trap — no storage to persist.
    Failed,
}

/// **A18 — the interface contract: a SHARED MODELLING ASSUMPTION**
/// (TRUSTED here AND posited by `michelson-fv` — see header audit
/// result). NOT a discharged modular-verification edge.
///
/// `michelson_interp(code, storage, input)` models running a Michelson
/// contract body. The contract NAC relies on is encoded in the
/// `#[ensures]` clauses below; the body is a trusted stub (Creusot does
/// not check it — the discharge lives in `michelson-fv`).
///
/// CLAUSES (each mapped to its intended `michelson-fv` discharge — the
/// auditor verifies the mapping is real, not circular):
///
/// (A18.1) EFFECT CONFINEMENT — the result is purely a function of the
///   inputs returning `(storage', ops)` or `Failed`; the interpreter
///   performs NO durable mutation of its own. Intended discharge:
///   `michelson-fv` MIR-OP-1/MIR-CTL-1 (`interp ≡ denote`, `denote` a
///   pure `(param,storage) -> (ops,storage)` function). AUDIT VERDICT:
///   **POSITED, not proven** — `denote` is the definitional stack model
///   (`step-spike:158`, `unified-spike:122/:379` constrain only the
///   stack); the durable-footprint shape is a prose posit
///   (`conservation-spike:3`) + the `ops: &mut Vec` design (`g8-spike`).
///   SHARED with `michelson-fv`; composition does NOT discharge it. The
///   real discharge is a NEW obligation MIR-EFFECT-CONFINE (below).
///
/// (A18.2) TOTALITY / NO STUCK STATE — the interpreter either returns
///   `Ok` or `Failed`; it never wedges or escapes. AUDIT VERDICT:
///   **PARTIAL** — MIR-E2E-TYPE (`typesound-spike:185-189`, progress +
///   preservation) + MIR-OP-1 `Err⇒false` give real "no type-wedge",
///   but per-opcode, model-only, over the STACK — not whole-interpreter,
///   not over the `(storage', ops)` seam. Whole-interpreter totality at
///   the seam is PENDING-DEPENDENT on MIR-E2E-WIRE + MIR-UNIFY.
///
/// (A18.3) FAILURE HAS NO DURABLE FOOTPRINT — on `Failed`, there is no
///   `storage'` to persist (the runtime reverts the snapshot). This is
///   what couples a Michelson FAILWITH to the NAC revert (A13/I-16 +
///   the snapshot capture). Intended discharge: trivial in the result
///   shape. AUDIT VERDICT: **rides on A18.1** — "the `Err` branch claims
///   nothing" (MIR-CTL-1) is a statement of WEAKNESS, not a theorem that
///   Failed writes nothing durable; trivial GIVEN confinement, a posit
///   WITHOUT it. Stands or falls with A18.1.
///
/// NOTE NAC does NOT require correctness of `storage'` (no clause says
/// `storage' == <the right value>`) — deliberately. NAC is robust to a
/// wrong/adversarial contract.
#[trusted]
#[ensures(match result {
    // (A18.1)+(A18.3): the entire durable-relevant effect is the returned
    // triple; a Failed run yields no storage to persist.
    InterpResult::Ok { .. } => true,
    InterpResult::Failed => true,
})]
pub fn michelson_interp(code: u64, storage: MVal, input: MVal) -> InterpResult {
    // Trusted stub — discharge lives in michelson-fv. The body is
    // irrelevant; only the signature + ensures (the assumed contract)
    // matter. A `Failed` constant keeps it total and side-effect-free.
    let _ = (code, storage, input);
    InterpResult::Failed
}

/// The SEAM, made explicit: NAC persists the interpreter's `storage'`
/// under the A7 snapshot root and queues `ops` for the CRAC layer; on
/// `Failed` it persists nothing and the frame reverts. This function
/// shows WHERE A18 plugs into the NAC model (the `set_storage` site,
/// `lib.rs:1006`) — it is the composition point, not new mathematics.
///
/// Returned bool: `true` = committed (persist storage'), `false` =
/// reverted (snapshot restored). The NAC frame theorems
/// (`theorem_atom1_twin_catch_restores`, `theorem_pm1_iter_frame_revert`)
/// take over from here: whichever branch, the A7 subtree is restored
/// exactly on revert.
///
/// NOT trusted — this is the one real proof obligation in the file: the
/// seam is a total partition (commit XOR revert), exercising the
/// contract's result shape so the artifact is a genuine Creusot check,
/// not only a declaration.
#[ensures(result == match seam_outcome { InterpResult::Ok { .. } => true, _ => false })]
pub fn seam_persist(seam_outcome: InterpResult) -> bool {
    match seam_outcome {
        InterpResult::Ok { .. } => true,
        InterpResult::Failed => false,
    }
}

/// **MIR-EFFECT-CONFINE — the obligation that WOULD discharge A18.1/.3**
/// (does not exist in `michelson-fv` today; named here so the seam's
/// real cost is explicit). On the UNIFIED executable interpreter
/// (post-MIR-UNIFY), prove a FRAME/footprint theorem: running
/// `(code, param, storage)` mutates NO durable location other than the
/// persisted storage cell and the returned `ops` vector; on `Failed`,
/// no storage is produced. Until such a green theorem exists, A18.1/.3
/// are POSITED (shared), never "discharged by michelson-fv". This stub
/// records the target; it proves nothing.
#[trusted]
pub fn mir_effect_confine_obligation() {}
