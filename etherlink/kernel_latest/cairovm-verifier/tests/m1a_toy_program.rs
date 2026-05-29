// SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>
// SPDX-License-Identifier: MIT
//
// M1a — pipeline-of-one test.
//
// Loads a stwo-cairo proof we generated ourselves (from
// shielded-pool-cairo/src/m1a_toy.cairo) and verifies it through the kernel
// verifier crate. This is the first time we exercise the full
//   our Cairo source → cairo-compile → run_and_prove → cairovm-verifier
// chain on a program WE wrote, end-to-end. Until this lands, the only fixture
// we trusted was stwo-cairo's own `all_opcode_components_proof.bin`.
//
// The toy program writes the felt 42 to the output segment. Verification must:
// 1. Accept the proof under the matching pinned params (GR-3),
// 2. Bind it to the program hash blake2s'd from its committed memory (GR-2),
// 3. Surface the public output `[42]` via VerifiedStatement (FR-025).

use cairo_air::utils::binary_deserialize_from_file;
use cairo_air::CairoProof;
use cairovm_verifier::{
    verify_cairo_proof, FriParams, ProgramHash, VerifierParams, VerifyError,
};
use cairo_air::utils::get_verification_output;
use std::fs::File;
use stwo::core::vcs_lifted::blake2_merkle::Blake2sM31MerkleHasher;

type Hasher = Blake2sM31MerkleHasher;

const FIXTURE: &str = concat!(
    env!("CARGO_MANIFEST_DIR"),
    "/../shielded-pool-cairo/tests/data/m1a_toy_proof.bin"
);

fn load() -> CairoProof<Hasher> {
    let f = File::open(FIXTURE).expect("open m1a toy fixture");
    binary_deserialize_from_file(&f).expect("deserialize CairoProof")
}

fn program_hash(p: &CairoProof<Hasher>) -> ProgramHash {
    let vo = get_verification_output(&p.claim.public_data.public_memory);
    ProgramHash(vo.program_hash.to_bytes_be())
}

/// Params m1a_toy_proof.bin was generated with — sourced from
/// shielded-pool-cairo/src/m1a_params.json. Match the existing
/// all_opcode_components fixture's profile (log_blowup_factor=2,
/// n_queries=70, fold_step=3, lifting_log_size=22). The verifier rejects
/// proofs whose pcs_config has `lifting_log_size: None`, and a smaller
/// lifting with blowup=1 + canonical preprocessed_trace runs out of
/// precomputed twiddles for the constraint-poly domains — so we mirror
/// the fixture's working set verbatim.
///
/// NB: the verifier enforces GR-3 strictly; a drift here surfaces as
/// ProfileMismatch.
fn m1a_params() -> VerifierParams {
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

#[test]
fn verifies_our_first_homegrown_proof() {
    let proof = load();
    let ph = program_hash(&proof);
    let stmt = verify_cairo_proof(&proof, &ph, &m1a_params()).expect("accept");

    // FR-025: the verified statement surfaces program identity + public output.
    assert_eq!(stmt.program_hash, ph);

    // Our toy program writes the felts 0..100 in order to the output segment.
    // The verifier returns the public output as big-endian 32-byte felts.
    assert_eq!(stmt.public_output.len(), 100, "expected 100 output felts");
    for i in 0..100u32 {
        let mut expected = [0u8; 32];
        expected[28..32].copy_from_slice(&i.to_be_bytes());
        assert_eq!(stmt.public_output[i as usize], expected, "felt {i} mismatch");
    }
}

#[test]
fn gr2_rejects_wrong_program_hash() {
    // Right params, wrong program — must reject without doing any STARK work.
    let proof = load();
    assert_eq!(
        verify_cairo_proof(&proof, &ProgramHash([0u8; 32]), &m1a_params()),
        Err(VerifyError::ProgramMismatch)
    );
}
