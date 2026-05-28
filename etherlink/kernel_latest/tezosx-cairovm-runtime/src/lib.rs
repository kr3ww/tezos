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
    verify, ProfileId, ProgramHash, PublicInputs, StarkProof, VerifiedStatement, VerifierParams,
    VerifyError,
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
}
