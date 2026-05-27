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

use crate::{ProgramHash, VerifierParams, VerifyError};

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
) -> Result<(), VerifyError> {
    let proof = deserialize_proof(proof_bytes)?;
    verify_cairo_proof(&proof, program_hash, params)
}

/// Verify a deserialized Cairo proof under the pinned `params`.
///
/// The verification engine is `circuit_cairo_air::verify::verify_fixed_cairo_circuit`
/// (StarkWare). Our additions: GR-3 (enforce the pinned security profile, not the
/// proof's own config). GR-2 (program-hash binding) is a TODO below.
pub fn verify_cairo_proof(
    cairo_proof: &CairoProof<Hasher>,
    expected_program_hash: &ProgramHash,
    params: &VerifierParams,
) -> Result<(), VerifyError> {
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

    let verifier_config = CairoVerifierConfig {
        preprocessed_root: get_preprocessed_root(
            proof_config.log_evaluation_domain_size().try_into().unwrap(),
        ),
        proof_config,
        program,
        n_outputs: cairo_proof.claim.public_data.public_memory.output.len(),
    };

    verify_fixed_cairo_circuit(&verifier_config, proof, public_claim, outputs)
        .map_err(|_| VerifyError::Invalid)?;
    Ok(())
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
        assert_eq!(verify_cairo_proof(&proof, &ph, &fixture_params()), Ok(()));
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
}
