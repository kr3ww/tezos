// SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>
//
// SPDX-License-Identifier: MIT

//! CairoVM proof verifier (enshrined) — Tezos X.
//!
//! Our **own** STARK proof verifier built on Stwo / Circle-STARK. **No TzEL code
//! is imported** (research D11); TzEL is a read-only reference for the guardrails
//! GR-1..GR-6 (see `docs/cairovm-spec/specs/001-cairovm-runtime/spec.md`).
//!
//! Phase 1 (T001): types + a STUB `verify`. The real Stwo wrapper lands in
//! T002/T005 and MUST honour:
//!   - GR-2: the program hash is read from the **committed public output** of the
//!     proof, never assembled outside it.
//!   - GR-3: FRI/constraint checks run against a **pinned, runtime-validated**
//!     circuit-parameter root (FR-022).

use thiserror::Error;

pub mod cairo;
pub mod dal;
pub mod groth16;
pub use cairo::{
    program_hash_of_proof, verify_cairo_proof, verify_envelope, verify_proof_bytes,
    verify_proof_ref,
};
pub use dal::{DalPageReader, DalProofRef};
pub use groth16::{
    verify_snark_envelope, verify_snark_proof, SnarkVerifyingKey, SnarkWrapperId,
    SNARK_ENVELOPE_LEN,
};
// Sprint 3.2 back-compat re-exports. Deprecated — remove once downstream
// crates migrate to the `Snark`-prefixed names.
#[allow(deprecated)]
pub use groth16::{
    verify_moulinette_envelope, verify_moulinette_proof, MoulinetteId,
    MOULINETTE_ENVELOPE_LEN,
};
/// Deprecated alias kept for downstream callers — same type as `SnarkVerifyingKey`.
#[deprecated(note = "use SnarkVerifyingKey — renamed in Sprint 3.2")]
pub type MoulinetteVerifyingKey = groth16::SnarkVerifyingKey;

/// BLAKE digest of the Cairo program — its stable on-chain identity (FR-001).
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct ProgramHash(pub [u8; 32]);

/// The public statement a proof is verified against (FR-002).
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct PublicInputs(pub Vec<u8>);

/// A succinct STARK proof (Circle-STARK / Stwo).
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct StarkProof(pub Vec<u8>);

/// STARK/FRI **security budget** — Family B of the verifier config (research D12).
///
/// CONFIGURABLE, **not** hardcoded (FR-023). Chosen to hit a soundness target via
/// the conjectured-regime formula:
///   `security_bits ≈ n_queries * log2(blowup_factor) + pow_bits`.
/// This is the *chosen* part; the *derived* circuit fingerprint (Family A:
/// `preprocessed_root`, component layout, …) is pinned + runtime-validated (GR-3)
/// and lands with the canonical verify-meta in T005.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct FriParams {
    pub n_queries: u32,
    pub log_blowup_factor: u32,
    pub pow_bits: u32,
    pub log_last_layer_degree_bound: u32,
    pub fold_step: u32,
}

impl FriParams {
    /// Soundness in bits (conjectured regime). See D12 for the regime caveat.
    pub fn security_bits(&self) -> u32 {
        self.n_queries * self.log_blowup_factor + self.pow_bits
    }
}

/// The verifier's **configurable** parameters (research D12, FR-023).
///
/// `fri` is the on-chain-checked recursion level (TzEL "level 2"); the trace-size
/// cap `lifting_log_size` is the "universal-within-envelope" bound (D7). The
/// derived circuit fingerprint (Family A) is loaded + runtime-validated in T005.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct VerifierParams {
    pub fri: FriParams,
    /// log2 of the FRI evaluation domain of the program level (2^23 = 2^20 trace
    /// × 2^3 blowup) → trace cap 2^20.
    pub lifting_log_size: u32,
    // TODO(T005): Family A — pinned canonical circuit fingerprint
    // (preprocessed_root, component layout, output addresses), runtime-validated (GR-3).
}

impl Default for VerifierParams {
    /// Default = **TzEL's 96-bit (conjectured) profile**, re-justified in research
    /// D12 (code-checked `tzel:services/reprover/src/custom_circuit.rs:123-142`):
    /// the on-chain-checked level 2 is `pow_bits(26) + log_blowup(2)*n_queries(35)
    /// = 96 bits`; trace cap 2^20. Raising the target (96→128) or changing the
    /// soundness regime is a production knob, not a prototype blocker.
    fn default() -> Self {
        Self {
            fri: FriParams {
                n_queries: 35,
                log_blowup_factor: 2,
                pow_bits: 26,
                log_last_layer_degree_bound: 0,
                fold_step: 4,
            },
            lifting_log_size: 23,
        }
    }
}

/// Identifies a verification profile in the (future) governed registry (D13).
///
/// A profile = a vetted bundle (circuit fingerprint + security budget). The
/// consumer contract may select one when invoking the runtime; `None` → the
/// pinned default. v1 ships a single profile = [`ProfileId::DEFAULT`] (TzEL-96).
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct ProfileId(pub u32);

impl ProfileId {
    /// The pinned default profile (TzEL's 96-bit conjectured), used when a caller
    /// selects none.
    pub const DEFAULT: ProfileId = ProfileId(0);
    /// A higher-security profile (~166-bit conjectured: `pow26 + log_blowup(2)*q70`).
    pub const HIGH: ProfileId = ProfileId(1);
}

/// The governed registry of vetted verification profiles (D13). The consumer selects
/// one by id (from a *trusted* source — GR-7); unknown ids are rejected. v1 ships two
/// entries; adding a profile is a governed change. Each is comparable on soundness
/// bits at a fixed regime (D12), and all sit at/above the floor.
pub fn profile(id: ProfileId) -> Option<VerifierParams> {
    match id {
        // 0 — TzEL's 96-bit conjectured default (pow26 + log_blowup(2)*q35).
        ProfileId::DEFAULT => Some(VerifierParams::default()),
        // 1 — higher-security (~166-bit conjectured: pow26 + log_blowup(2)*q70).
        ProfileId::HIGH => Some(VerifierParams {
            fri: FriParams {
                n_queries: 70,
                log_blowup_factor: 2,
                pow_bits: 26,
                log_last_layer_degree_bound: 0,
                fold_step: 3,
            },
            lifting_log_size: 22,
        }),
        _ => None,
    }
}

/// Why a verification failed. A reject MUST map to a NAC revert (FR-004, SC-003).
#[derive(Debug, Error, PartialEq, Eq)]
pub enum VerifyError {
    #[error("malformed proof")]
    Malformed,
    #[error("program-hash mismatch")]
    ProgramMismatch,
    #[error("public-input (statement) mismatch")]
    StatementMismatch,
    #[error("proof rejected by constraint/FRI checks")]
    Invalid,
    #[error("unknown verification profile")]
    UnknownProfile,
    #[error("proof config does not match the pinned security profile")]
    ProfileMismatch,
    #[error("proof data unavailable on the DAL")]
    DalUnavailable,
}

/// The verified public statement surfaced on accept (FR-025).
///
/// A STARK proof attests a program's **public output** (Cairo: *public = output*) — e.g.
/// for a shielded pool: `{root, nullifiers, commitments, fee}`. The verifier returns it
/// (not just accept/reject) so a stateful consumer can act on it: consume nullifiers,
/// add commitments, check the root against its tree, enforce exactly-once (GR-5). The
/// values are already attested by the proof; this type merely *surfaces* them.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct VerifiedStatement {
    /// The attested program identity (equal to the caller-pinned hash — GR-2).
    pub program_hash: ProgramHash,
    /// The program's public output, one 32-byte field element per entry, in output order.
    pub public_output: Vec<[u8; 32]>,
}

/// Verify that `proof` attests program `program_hash` produced `public_inputs`.
///
/// Pure, stateless, deterministic (GR-5, FR-005): the same triple always yields
/// the same verdict, regardless of the calling runtime.
///
/// Byte-level verify entry: deserialize `proof` (stwo-cairo binary format) and verify
/// it under `params`, binding it to `program_hash`. Real Stwo Circle-STARK verification
/// (own impl, no TzEL code — D11) lives in [`cairo::verify_cairo_proof`], which enforces
/// GR-3 (pinned profile) and GR-2 (program-hash binding).
pub fn verify(
    program_hash: &ProgramHash,
    public_inputs: &PublicInputs,
    proof: &StarkProof,
    params: &VerifierParams,
) -> Result<VerifiedStatement, VerifyError> {
    let stmt = cairo::verify_proof_bytes(program_hash, &proof.0, params)?;
    // FR-005 / GR-4 — bind the caller's asserted statement to the proof's committed
    // public output (the attested source of truth). Reject statement substitution: a
    // proof valid for output X MUST NOT pass when the caller asserts X'. The wire
    // encoding is the flat 32-byte-per-felt concatenation in output order — the same
    // bytes the gateways return via `public_output.concat()`, so a consumer may either
    // assert its statement here or compare the returned `VerifiedStatement` itself.
    if public_inputs.0 != stmt.public_output.concat() {
        return Err(VerifyError::StatementMismatch);
    }
    Ok(stmt)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn verify_rejects_empty_bytes() {
        let p = VerifierParams::default();
        let r = verify(&ProgramHash([0; 32]), &PublicInputs(vec![]), &StarkProof(vec![]), &p);
        assert_eq!(r, Err(VerifyError::Malformed));
    }

    #[test]
    fn verify_rejects_garbage_bytes() {
        let p = VerifierParams::default();
        let r = verify(
            &ProgramHash([0; 32]),
            &PublicInputs(vec![]),
            &StarkProof(vec![1, 2, 3, 4]),
            &p,
        );
        assert_eq!(r, Err(VerifyError::Malformed));
    }

    #[test]
    fn verify_binds_the_asserted_statement() {
        // FR-005 / GR-4: the verdict depends on the asserted statement, not just the
        // program + proof. The all-opcode fixture commits an EMPTY public output, so
        // asserting a non-empty statement is a substitution and MUST reject, while
        // asserting the correct (empty) statement is accepted. Uses the HIGH profile
        // the fixture was proven at.
        let raw = std::fs::read(concat!(
            env!("CARGO_MANIFEST_DIR"),
            "/tests/data/all_opcode_components_proof.bin"
        ))
        .expect("read fixture");
        let ph = program_hash_of_proof(&raw).expect("program hash");
        let params = profile(ProfileId::HIGH).expect("HIGH profile");
        let proof = StarkProof(raw);

        // Wrong statement → reject (the proof verifies, but the asserted output differs).
        assert_eq!(
            verify(&ph, &PublicInputs(vec![7u8; 32]), &proof, &params),
            Err(VerifyError::StatementMismatch)
        );
        // Correct (empty) statement → accept; the surfaced output is empty.
        let stmt = verify(&ph, &PublicInputs(vec![]), &proof, &params).expect("accept");
        assert!(stmt.public_output.is_empty());
    }

    #[test]
    fn tzel_default_profile_is_96_bit() {
        // Re-justification of the default (D12): TzEL level-2 on-chain profile.
        assert_eq!(VerifierParams::default().fri.security_bits(), 96);
        assert_eq!(VerifierParams::default().lifting_log_size, 23);
    }
}
