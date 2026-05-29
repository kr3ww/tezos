// SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>
// SPDX-License-Identifier: MIT
//
// M1b.0 — shielded-op pool primitives, verified via STARK direct path.
//
// Builds on M1a (pipeline-of-one). The Cairo program now implements the
// shielded-pool primitives the design doc § "Pool primitives" / § "The
// Cairo program (shape, not implementation)" calls for, with the M1
// stubs in place:
//
//   ✓ Commitment construction (cm = Pedersen-chain(value, randomness, owner))
//   ✓ Nullifier derivation    (nf = Pedersen(spend_key, cm))
//   ✓ Merkle membership stub  (depth-4 path → expected_root)
//   ✓ Value balance           (cm_value = new_value + fee)
//   ✓ Range checks (compile-time constants for M1b; runtime range_check is M1b+)
//   ✗ Spend-binding via WOTS+ → stubbed to spend_key == STUB_SPEND_KEY (M4)
//
// Public output layout, ordered for the future Michelson pool contract:
//   [0] expected_root
//   [1] nullifier
//   [2] new_commitment
//   [3] fee (= 10, the deterministic constant FEE in shielded_op.cairo)
//
// The STARK-direct verification path is what M1b.0 exercises. The Groth16
// moulinette wrap for this same program is M1b.1 — its trusted setup is
// expensive (~1h12m, 16-32 GB RAM) and the moulinette gateway pipeline is
// already validated by `groth16_moulinette_runs_on_tezosx_evm` in
// `revm/src/lib.rs` against the all_opcode_components fixture; nothing
// architecturally new is learned by re-running setup for this specific
// program. Documented in shielded-pool-cairo/README.md.

use cairo_air::utils::binary_deserialize_from_file;
use cairo_air::utils::get_verification_output;
use cairo_air::CairoProof;
use cairovm_verifier::{
    verify_cairo_proof, FriParams, ProgramHash, VerifierParams, VerifyError,
};
use std::fs::File;
use stwo::core::vcs_lifted::blake2_merkle::Blake2sM31MerkleHasher;

type Hasher = Blake2sM31MerkleHasher;

const FIXTURE: &str = concat!(
    env!("CARGO_MANIFEST_DIR"),
    "/../shielded-pool-cairo/tests/data/shielded_op_proof.bin"
);

fn load() -> CairoProof<Hasher> {
    let f = File::open(FIXTURE).expect("open shielded-op fixture");
    binary_deserialize_from_file(&f).expect("deserialize CairoProof")
}

fn program_hash(p: &CairoProof<Hasher>) -> ProgramHash {
    let vo = get_verification_output(&p.claim.public_data.public_memory);
    ProgramHash(vo.program_hash.to_bytes_be())
}

/// Same proving profile we calibrated for M1a (see m1a_toy_program.rs):
/// Blake2sM31 channel, log_blowup_factor=2, n_queries=70, fold_step=3,
/// lifting_log_size=22, preprocessed_trace=canonical_small,
/// store_polynomials_coefficients + include_all_preprocessed_columns = true.
///
/// The shielded-op program uses the same `m1a_params.json`.
fn m1b_params() -> VerifierParams {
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

/// The fee constant in shielded_op.cairo. Pinned here so the test catches
/// drift between the Cairo program and what the verifier surfaces.
const EXPECTED_FEE: u32 = 10;

#[test]
fn shielded_op_proof_verifies_under_m1b_params() {
    let proof = load();
    let ph = program_hash(&proof);
    let stmt = verify_cairo_proof(&proof, &ph, &m1b_params()).expect("accept");

    // FR-025 — program identity surfaced.
    assert_eq!(stmt.program_hash, ph);

    // Public output is exactly 4 felts in the order the pool will decode:
    // [expected_root, nullifier, new_commitment, fee].
    assert_eq!(
        stmt.public_output.len(),
        4,
        "shielded_op writes exactly 4 felts to output"
    );

    // The fee is a compile-time constant in the Cairo program (FEE = 10);
    // pin it so a drift between the Cairo source and the Michelson pool's
    // decode order is caught.
    let mut expected_fee = [0u8; 32];
    expected_fee[28..32].copy_from_slice(&EXPECTED_FEE.to_be_bytes());
    assert_eq!(
        stmt.public_output[3], expected_fee,
        "felt[3] should be FEE = 10"
    );

    // The first three felts are derived from Pedersen hashes of compile-time
    // constants — they're deterministic but we don't pin their exact values
    // in M1b.0. Their well-formedness is checked here (non-zero, distinct).
    assert_ne!(
        stmt.public_output[0], [0u8; 32],
        "expected_root should be non-zero (it's a Pedersen-chain)"
    );
    assert_ne!(
        stmt.public_output[1], [0u8; 32],
        "nullifier should be non-zero"
    );
    assert_ne!(
        stmt.public_output[2], [0u8; 32],
        "new_commitment should be non-zero"
    );
    assert_ne!(
        stmt.public_output[0], stmt.public_output[1],
        "root and nullifier must differ"
    );
    assert_ne!(
        stmt.public_output[1], stmt.public_output[2],
        "nullifier and new_commitment must differ"
    );
}

#[test]
fn shielded_op_proof_rejects_wrong_program_hash() {
    // GR-2: a different program-hash must reject before any STARK work.
    let proof = load();
    assert_eq!(
        verify_cairo_proof(&proof, &ProgramHash([0u8; 32]), &m1b_params()),
        Err(VerifyError::ProgramMismatch)
    );
}

#[test]
fn shielded_op_proof_distinct_from_m1a_toy() {
    // Sanity: the shielded-op program-hash differs from the m1a toy program-hash.
    // Without this we'd just be checking a copy of the toy.
    let m1b_ph = program_hash(&load());

    let m1a_path = concat!(
        env!("CARGO_MANIFEST_DIR"),
        "/../shielded-pool-cairo/tests/data/m1a_toy_proof.bin"
    );
    let m1a_proof: CairoProof<Hasher> = {
        let f = File::open(m1a_path).expect("open m1a fixture");
        binary_deserialize_from_file(&f).expect("deserialize m1a CairoProof")
    };
    let m1a_ph = program_hash(&m1a_proof);

    assert_ne!(
        m1b_ph, m1a_ph,
        "shielded-op and m1a_toy must have distinct program hashes"
    );
}
