// SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>
//
// SPDX-License-Identifier: MIT

//! CairoVM service runtime — Tezos X (research D9 option C).
//!
//! A **stateless** verification service reached by host `cairovm`: inherent
//! `host()` / `serve`, **no `RuntimeId` variant, no account/alias/value** (D9).
//! Guardrail GR-5: holds no state; exactly-once (nullifiers) is the consumer's
//! responsibility, not the verifier's.
//!
//! Phase 1 (T001): skeleton. T007/T009 wire the real `serve(host, journal,
//! request)` into `RegistryImpl` and parse the `VerifyRequest` envelope; T008
//! adds DAL-default / inline-small proof intake (FR-019 revised); the gateway
//! service-host branch (M1, T010/T011) enforces amount == 0 and ignores sender.

use cairovm_verifier::{
    verify, verify_moulinette_envelope, ProfileId, ProgramHash, PublicInputs, StarkProof,
    VerifiedStatement, VerifierParams, VerifyError,
};

/// The concrete CairoVM service runtime (D9 option C — a concrete type, not a
/// `RuntimeId` peer). Stateless: profiles are resolved per call against the governed
/// registry (D13), nothing is held on the runtime.
#[derive(Default)]
pub struct CairoVMRuntime;

impl CairoVMRuntime {
    /// The host string this runtime answers to (gateway service-host branch).
    pub fn host(&self) -> &'static str {
        "cairovm"
    }

    /// Resolve a consumer-selected `profile` to its pinned params via the governed
    /// registry (D13, GR-7). The profile comes from a *trusted* source (default or the
    /// consumer's trusted code), never from the prover. `None` → `DEFAULT`; an id
    /// outside the registry → `UnknownProfile`.
    fn resolve_profile(&self, profile: Option<ProfileId>) -> Result<VerifierParams, VerifyError> {
        cairovm_verifier::profile(profile.unwrap_or(ProfileId::DEFAULT))
            .ok_or(VerifyError::UnknownProfile)
    }

    /// Render an accept/reject verdict for a parsed verify request.
    ///
    /// `profile` is the consumer-selected profile (D13); `None` → pinned default.
    /// The value/sender guardrails (require `X-TEZOS-AMOUNT == 0`, ignore
    /// `X-TEZOS-SENDER`) are enforced by the gateway service-host branch
    /// (T010/T011), not here.
    pub fn verify_request(
        &self,
        program_hash: &ProgramHash,
        public_inputs: &PublicInputs,
        proof: &StarkProof,
        profile: Option<ProfileId>,
    ) -> Result<VerifiedStatement, VerifyError> {
        let params = self.resolve_profile(profile)?;
        verify(program_hash, public_inputs, proof, &params)
    }

    /// Verify a moulinette (Groth16-BN254) envelope.
    ///
    /// The moulinette path is the EVM-native cheap-on-chain alternative to the
    /// STARK verifier (research D3): an off-chain "moulinette" reshapes a Stwo
    /// Cairo proof into a Groth16-BN254 proof whose single public input is the
    /// MiMC digest of the program memory (the program identity, GR-2). Use
    /// cases where the EVM consumer wants a small constant-size proof
    /// (~388 bytes) + a fast on-chain verify (~ms vs STARK's tens of ms).
    ///
    /// The enshrined path (this method) is the architectural counterpart of
    /// the smart-contract `moulinette-verifier.sol`: same algorithm, reached
    /// from both EVM and Michelson via the existing NAC gateway service-host
    /// branch, with a single pinned VK (canonical moulinette circuit). v1
    /// ships `MoulinetteId::DEFAULT`; adding a registered VK is a governed
    /// change.
    ///
    /// Envelope: `[program_digest: 32B][moulinette_id: u32 LE][proof: 388B]`.
    /// Stateless (GR-5): same triple → same verdict. Carries no value, ignores
    /// the sender (enforced by the gateway, like the STARK side — GR-7).
    pub fn verify_moulinette_request(
        &self,
        body: &[u8],
    ) -> Result<VerifiedStatement, VerifyError> {
        verify_moulinette_envelope(body)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn host_is_cairovm() {
        assert_eq!(CairoVMRuntime::default().host(), "cairovm");
    }

    #[test]
    fn default_profile_reaches_verification() {
        // `None` resolves to the pinned default profile, then reaches deserialization;
        // garbage bytes therefore fail as Malformed (not UnknownProfile).
        let rt = CairoVMRuntime::default();
        let r = rt.verify_request(
            &ProgramHash([0; 32]),
            &PublicInputs(vec![1]),
            &StarkProof(vec![1]),
            None,
        );
        assert_eq!(r, Err(VerifyError::Malformed));
    }

    #[test]
    fn unknown_profile_rejected_before_verification() {
        // An unknown profile is rejected at resolution, before any deserialization.
        let rt = CairoVMRuntime::default();
        let r = rt.verify_request(
            &ProgramHash([0; 32]),
            &PublicInputs(vec![1]),
            &StarkProof(vec![1]),
            Some(ProfileId(99)),
        );
        assert_eq!(r, Err(VerifyError::UnknownProfile));
    }

    #[test]
    fn moulinette_rejects_short_body() {
        // Any non-420-byte body is Malformed (no panics on adversarial input).
        let rt = CairoVMRuntime::default();
        assert_eq!(
            rt.verify_moulinette_request(&[]),
            Err(VerifyError::Malformed)
        );
        assert_eq!(
            rt.verify_moulinette_request(&[0u8; 419]),
            Err(VerifyError::Malformed)
        );
    }
}
