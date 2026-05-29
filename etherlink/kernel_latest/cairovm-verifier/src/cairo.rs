// SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>
//
// SPDX-License-Identifier: MIT

//! Real CairoVM proof verification (US1, T005) — our **own** glue over the
//! StarkWare Cairo verifier (`circuit-cairo-air` + `cairo-air`). It replicates
//! the (test-gated) `verify_cairo` helper from stwo-circuits and adds the
//! enshrined **GR-3 / D13** check: the verifier enforces OUR pinned security
//! profile instead of trusting the proof's own config. No TzEL code (D11).

use std::array;
use std::io::Read;

use cairo_air::flat_claims::FlatClaim;
use cairo_air::utils::get_verification_output;
use cairo_air::verifier::INTERACTION_POW_BITS;
use cairo_air::CairoProof;
use circuit_cairo_air::all_components::all_components;
use circuit_cairo_air::preprocessed_columns::PREPROCESSED_COLUMNS_ORDER;
use circuit_cairo_air::statement::MEMORY_VALUES_LIMBS;
use circuit_cairo_air::verify::{
    get_preprocessed_root, prepare_cairo_proof_for_circuit_verifier, verify_fixed_cairo_circuit,
    CairoVerifierConfig,
};
use circuits_stark_verifier::constraint_eval::CircuitEval;
use circuits_stark_verifier::empty_component::EmptyComponent;
use circuits_stark_verifier::proof::ProofConfig;
use stwo::core::fields::m31::M31;
use stwo::core::fields::qm31::QM31;
use stwo::core::vcs_lifted::blake2_merkle::Blake2sM31MerkleHasher;

use crate::{profile, ProfileId, ProgramHash, VerifiedStatement, VerifierParams, VerifyError};

type Hasher = Blake2sM31MerkleHasher;

/// Deserialize a Cairo proof from the stwo-cairo binary format (bzip2 + bincode 1.x),
/// byte-compatible with `cairo_air::utils::binary_serialize_to_file`. This is the v1
/// carriage encoding; how those bytes reach the runtime (inline vs DAL) is FR-019.
fn deserialize_proof(bytes: &[u8]) -> Result<CairoProof<Hasher>, VerifyError> {
    let mut raw = Vec::new();
    bzip2::read::BzDecoder::new(bytes)
        .read_to_end(&mut raw)
        .map_err(|_| VerifyError::Malformed)?;
    bincode::deserialize(&raw).map_err(|_| VerifyError::Malformed)
}

/// Byte-level verify entry (T005): deserialize the proof, then verify it under the
/// pinned `params` and bind it to `program_hash` (GR-2/GR-3 inside `verify_cairo_proof`).
pub fn verify_proof_bytes(
    program_hash: &ProgramHash,
    proof_bytes: &[u8],
    params: &VerifierParams,
) -> Result<VerifiedStatement, VerifyError> {
    let proof = deserialize_proof(proof_bytes)?;
    verify_cairo_proof(&proof, program_hash, params)
}

/// Inline-envelope verify entry (Model A, v1) — the canonical gateway path. The
/// request body is `[program_hash: 32 bytes] || [profile_id: u32 LE, 4 bytes] || [proof]`
/// (the proof rides in the operation; FR-019 Model A). The `profile_id` is the
/// consumer's choice from a *trusted* source (GR-7), resolved against the governed
/// registry (D13); unknown ids reject. Then verify the proof under that profile,
/// binding it to the carried program hash (GR-2/GR-3). Used by both gateway sides.
pub fn verify_envelope(body: &[u8]) -> Result<VerifiedStatement, VerifyError> {
    if body.len() < 36 {
        return Err(VerifyError::Malformed);
    }
    let mut program_hash = [0u8; 32];
    program_hash.copy_from_slice(&body[..32]);
    let profile_id = ProfileId(u32::from_le_bytes([body[32], body[33], body[34], body[35]]));
    let params = profile(profile_id).ok_or(VerifyError::UnknownProfile)?;
    verify_proof_bytes(&ProgramHash(program_hash), &body[36..], &params)
}

/// Compute the program identity a serialized proof commits to (blake2s of the program
/// memory section). Lets a consumer/test derive the hash to pin in the envelope (GR-2).
pub fn program_hash_of_proof(proof_bytes: &[u8]) -> Result<ProgramHash, VerifyError> {
    let proof = deserialize_proof(proof_bytes)?;
    let vo = get_verification_output(&proof.claim.public_data.public_memory);
    Ok(ProgramHash(vo.program_hash.to_bytes_be()))
}

/// DAL verify entry — **Model B (deferred, not v1)**: reassemble the proof blob from
/// DAL pages via `reader`, then verify it (GR-2/GR-3). A short/unavailable page →
/// `DalUnavailable` (clean revert). v1 carries the proof inline (Model A); this is the
/// off-blueprint path for when saturation requires it.
pub fn verify_proof_ref<R: crate::dal::DalPageReader>(
    reader: &mut R,
    program_hash: &ProgramHash,
    proof_ref: &crate::dal::DalProofRef,
    params: &VerifierParams,
) -> Result<VerifiedStatement, VerifyError> {
    let proof_bytes = crate::dal::reassemble_dal_proof(reader, proof_ref)?;
    verify_proof_bytes(program_hash, &proof_bytes, params)
}

/// Verify a deserialized Cairo proof under the pinned `params`.
///
/// The verification engine is `circuit_cairo_air::verify::verify_fixed_cairo_circuit`
/// (StarkWare). Our additions: **GR-3** (enforce the pinned security profile, not the
/// proof's own config — see lines below) and **GR-2** (program-hash binding from the
/// committed public output — implemented below).
pub fn verify_cairo_proof(
    cairo_proof: &CairoProof<Hasher>,
    expected_program_hash: &ProgramHash,
    params: &VerifierParams,
) -> Result<VerifiedStatement, VerifyError> {
    // ── GR-3 / D13: enforce OUR security budget; do NOT trust the proof's config ──
    let pcs = &cairo_proof.extended_stark_proof.proof.config;
    let f = &params.fri;
    if pcs.fri_config.n_queries != f.n_queries as usize
        || pcs.fri_config.log_blowup_factor != f.log_blowup_factor
        || pcs.pow_bits != f.pow_bits
        || pcs.fri_config.fold_step != f.fold_step
        || pcs.fri_config.log_last_layer_degree_bound != f.log_last_layer_degree_bound
    {
        return Err(VerifyError::ProfileMismatch);
    }

    // ── GR-2: bind program identity. The committed program's hash (blake2s of the
    //    program memory section) MUST equal the hash the consumer pinned — we do not
    //    trust a self-declared program. The program is part of the verified claim. ──
    let vo = get_verification_output(&cairo_proof.claim.public_data.public_memory);
    if vo.program_hash.to_bytes_be() != expected_program_hash.0 {
        return Err(VerifyError::ProgramMismatch);
    }

    // ── Replicated `verify_cairo` body (stwo-circuits cairo_air/src/test.rs) ──
    let FlatClaim {
        component_enable_bits,
        ..
    } = cairo_proof.claim.flatten_claim();

    let components: Vec<Box<dyn CircuitEval<QM31>>> = all_components::<QM31>()
        .into_iter()
        .zip(&component_enable_bits)
        .map(|((_name, component), &enable_bit)| {
            if enable_bit {
                component
            } else {
                Box::new(EmptyComponent {})
            }
        })
        .collect();

    let proof_config = ProofConfig::from_components(
        &components,
        PREPROCESSED_COLUMNS_ORDER.len(),
        &cairo_proof.extended_stark_proof.proof.config,
        INTERACTION_POW_BITS,
    );

    let (proof, public_data) = prepare_cairo_proof_for_circuit_verifier(cairo_proof, &proof_config);
    let (public_claim, outputs, program) = public_data.pack_into_u32s();

    let to_mem = |flat: Vec<u32>| -> Vec<[M31; MEMORY_VALUES_LIMBS]> {
        flat.chunks_exact(MEMORY_VALUES_LIMBS)
            .map(|chunk| array::from_fn(|i| M31::from_u32_unchecked(chunk[i])))
            .collect()
    };
    let outputs = to_mem(outputs);
    let program = to_mem(program);

    // ── FR-022 / GR-3 (F-3 closure): bind the trace-size cap to the pinned
    // profile, not to the proof's self-declared config. Without this an
    // adversarial prover could supply a proof with a different
    // `log_evaluation_domain_size` and drive the library's
    // `get_preprocessed_root` lookup to a different Merkle root — silent
    // soundness collapse. The full hash-pin of the canonical-verify-meta
    // blob (so the library itself can't be a trust hop) is the next
    // hardening step; binding to `params.lifting_log_size` closes the
    // prover-controlled-input hole. Also drops the `.unwrap()` panic
    // site (F-5) — the conversion now maps to `Malformed` instead.
    let proof_log_size = u32::try_from(proof_config.log_evaluation_domain_size())
        .map_err(|_| VerifyError::Malformed)?;
    if proof_log_size != params.lifting_log_size {
        return Err(VerifyError::ProfileMismatch);
    }

    let verifier_config = CairoVerifierConfig {
        preprocessed_root: get_preprocessed_root(params.lifting_log_size),
        proof_config,
        program,
        n_outputs: cairo_proof.claim.public_data.public_memory.output.len(),
    };

    verify_fixed_cairo_circuit(&verifier_config, proof, public_claim, outputs)
        .map_err(|_| VerifyError::Invalid)?;

    // FR-025: surface the verified public output (the program's emitted statement —
    // e.g. nullifiers/commitments/root/fee for a shielded pool), already attested.
    Ok(VerifiedStatement {
        program_hash: *expected_program_hash,
        public_output: vo.output.iter().map(|f| f.to_bytes_be()).collect(),
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::FriParams;
    use cairo_air::utils::binary_deserialize_from_file;
    use std::fs::File;

    /// The profile the `all_opcode_components` fixture was proven with
    /// (stwo-circuits cairo_air/src/test.rs: pow 26, blowup 2, n_queries 70, fold 3).
    fn fixture_params() -> VerifierParams {
        VerifierParams {
            fri: FriParams {
                n_queries: 70,
                log_blowup_factor: 2,
                pow_bits: 26,
                log_last_layer_degree_bound: 0,
                fold_step: 3,
            },
            lifting_log_size: 22,
        }
    }

    fn load_fixture() -> CairoProof<Hasher> {
        let path = concat!(
            env!("CARGO_MANIFEST_DIR"),
            "/tests/data/all_opcode_components_proof.bin"
        );
        let f = File::open(path).expect("open fixture proof");
        binary_deserialize_from_file(&f).expect("deserialize CairoProof")
    }

    /// The program hash the fixture proof actually commits to (GR-2 reference).
    fn fixture_program_hash(proof: &CairoProof<Hasher>) -> ProgramHash {
        let vo = get_verification_output(&proof.claim.public_data.public_memory);
        ProgramHash(vo.program_hash.to_bytes_be())
    }

    #[test]
    fn verifies_generic_cairo_proof_under_matching_profile_and_program() {
        let proof = load_fixture();
        let ph = fixture_program_hash(&proof);
        let stmt = verify_cairo_proof(&proof, &ph, &fixture_params()).expect("accept");
        // FR-025: the verified statement surfaces the program identity + public output.
        // (The all-opcode test program emits no output → the output is empty but is
        // still correctly surfaced — its length matches the proof's committed output.)
        assert_eq!(stmt.program_hash, ph);
        assert_eq!(
            stmt.public_output.len(),
            proof.claim.public_data.public_memory.output.len()
        );
    }

    #[test]
    fn gr3_rejects_proof_under_wrong_profile() {
        // The default profile (TzEL-96: n_queries 35) differs from the fixture (70):
        // GR-3 must reject before doing any STARK work.
        let proof = load_fixture();
        let ph = fixture_program_hash(&proof);
        assert_eq!(
            verify_cairo_proof(&proof, &ph, &VerifierParams::default()),
            Err(VerifyError::ProfileMismatch)
        );
    }

    #[test]
    fn gr2_rejects_wrong_program_hash() {
        // Right profile, but a program hash the proof does not commit to → reject.
        let proof = load_fixture();
        assert_eq!(
            verify_cairo_proof(&proof, &ProgramHash([0u8; 32]), &fixture_params()),
            Err(VerifyError::ProgramMismatch)
        );
    }

    /// A fake DAL serving the fixture proof bytes as fixed-size pages.
    struct FakeDal {
        slot: Vec<u8>,
        page_size: usize,
    }
    impl crate::dal::DalPageReader for FakeDal {
        fn reveal_dal_page(&mut self, _lvl: i32, _slot: u8, page_index: i16, buf: &mut [u8]) -> usize {
            let start = page_index as usize * self.page_size;
            if start >= self.slot.len() {
                return 0;
            }
            let end = (start + buf.len()).min(self.slot.len());
            buf[..end - start].copy_from_slice(&self.slot[start..end]);
            end - start
        }
    }

    fn fixture_as_dal(page_size: usize) -> (FakeDal, crate::dal::DalProofRef) {
        let raw = std::fs::read(concat!(
            env!("CARGO_MANIFEST_DIR"),
            "/tests/data/all_opcode_components_proof.bin"
        ))
        .expect("read fixture");
        let proof_len = raw.len();
        let slot_size = proof_len.div_ceil(page_size) * page_size;
        let mut slot = raw;
        slot.resize(slot_size, 0);
        let r = crate::dal::DalProofRef {
            published_level: 1,
            slot_index: 0,
            slot_size: slot_size as u64,
            page_size: page_size as u64,
            proof_len,
        };
        (FakeDal { slot, page_size }, r)
    }

    #[test]
    fn verifies_real_proof_fetched_from_dal() {
        // The real ~1.3 MB proof reassembled from DAL pages, then verified end-to-end.
        let ph = fixture_program_hash(&load_fixture());
        let (mut dal, r) = fixture_as_dal(4096);
        assert!(verify_proof_ref(&mut dal, &ph, &r, &fixture_params()).is_ok());
    }

    #[test]
    fn dal_unavailable_on_short_slot() {
        // Claim one more page than the DAL actually serves → DalUnavailable (clean revert).
        let ph = fixture_program_hash(&load_fixture());
        let (mut dal, mut r) = fixture_as_dal(4096);
        r.slot_size += r.page_size;
        assert_eq!(
            verify_proof_ref(&mut dal, &ph, &r, &fixture_params()),
            Err(VerifyError::DalUnavailable)
        );
    }

    /// The inline gateway envelope `[program_hash || profile_id(LE) || proof]`.
    fn fixture_envelope(profile_id: ProfileId) -> Vec<u8> {
        let raw = std::fs::read(concat!(
            env!("CARGO_MANIFEST_DIR"),
            "/tests/data/all_opcode_components_proof.bin"
        ))
        .expect("read fixture");
        let ph = fixture_program_hash(&load_fixture());
        let mut body = ph.0.to_vec();
        body.extend_from_slice(&profile_id.0.to_le_bytes());
        body.extend_from_slice(&raw);
        body
    }

    #[test]
    fn verify_envelope_accepts_real_proof_under_high_profile() {
        // The fixture proof sits at the HIGH (~166-bit) profile; selecting it → accept.
        // Full v1 inline gateway path end-to-end (parse + registry-resolve + verify).
        assert!(verify_envelope(&fixture_envelope(ProfileId::HIGH)).is_ok());
    }

    #[test]
    fn verify_envelope_rejects_under_default_profile() {
        // Same envelope under the DEFAULT (96-bit) profile → GR-3 ProfileMismatch.
        assert_eq!(
            verify_envelope(&fixture_envelope(ProfileId::DEFAULT)),
            Err(VerifyError::ProfileMismatch)
        );
    }

    #[test]
    fn verify_envelope_rejects_unknown_profile() {
        assert_eq!(
            verify_envelope(&fixture_envelope(ProfileId(99))),
            Err(VerifyError::UnknownProfile)
        );
    }

    #[test]
    fn verify_envelope_rejects_short_body() {
        assert_eq!(verify_envelope(&[1, 2, 3]), Err(VerifyError::Malformed));
    }
}
