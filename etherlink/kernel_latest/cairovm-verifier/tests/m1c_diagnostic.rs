// Diagnostic test: inspect the structure of our Cairo 1+ proof vs the M1b
// proof to find what's different.

use cairo_air::utils::binary_deserialize_from_file;
use cairo_air::utils::get_verification_output;
use cairo_air::CairoProof;
use std::fs::File;
use stwo::core::vcs_lifted::blake2_merkle::Blake2sM31MerkleHasher;

type Hasher = Blake2sM31MerkleHasher;

#[test]
fn diagnostic_compare_m1b_and_cairo1_proofs() {
    let m1c_path = concat!(
        env!("CARGO_MANIFEST_DIR"),
        "/../shielded-pool-cairo/scarb/target/shielded_op_cairo1_proof.bin"
    );
    let m1b_path = concat!(
        env!("CARGO_MANIFEST_DIR"),
        "/../shielded-pool-cairo/tests/data/shielded_op_proof.bin"
    );

    let m1c_proof: CairoProof<Hasher> = {
        let f = File::open(m1c_path).expect("open m1c");
        binary_deserialize_from_file(&f).expect("deserialize m1c")
    };
    let m1b_proof: CairoProof<Hasher> = {
        let f = File::open(m1b_path).expect("open m1b");
        binary_deserialize_from_file(&f).expect("deserialize m1b")
    };

    let m1c_vo = get_verification_output(&m1c_proof.claim.public_data.public_memory);
    let m1b_vo = get_verification_output(&m1b_proof.claim.public_data.public_memory);

    eprintln!("=== M1b (Cairo0 shielded_op) ===");
    eprintln!("  program_hash: 0x{}", hex::encode(m1b_vo.program_hash.to_bytes_be()));
    eprintln!("  program_len:  {}", m1b_proof.claim.public_data.public_memory.program.len());
    eprintln!("  output_len:   {}", m1b_proof.claim.public_data.public_memory.output.len());
    eprintln!("  output:       {:?}", m1b_proof.claim.public_data.public_memory.output.iter().take(8).collect::<Vec<_>>());

    eprintln!();
    eprintln!("=== M1c (Cairo 1+ shielded_op via #[executable]) ===");
    eprintln!("  program_hash: 0x{}", hex::encode(m1c_vo.program_hash.to_bytes_be()));
    eprintln!("  program_len:  {}", m1c_proof.claim.public_data.public_memory.program.len());
    eprintln!("  output_len:   {}", m1c_proof.claim.public_data.public_memory.output.len());
    eprintln!("  output:       {:?}", m1c_proof.claim.public_data.public_memory.output.iter().take(8).collect::<Vec<_>>());

    eprintln!();
    eprintln!("=== Component enable bits ===");
    let m1b_claim = m1b_proof.claim.flatten_claim();
    let m1c_claim = m1c_proof.claim.flatten_claim();
    eprintln!("  M1b enable bits len: {}", m1b_claim.component_enable_bits.len());
    eprintln!("  M1c enable bits len: {}", m1c_claim.component_enable_bits.len());
    let m1b_enabled: Vec<usize> = m1b_claim.component_enable_bits.iter().enumerate().filter_map(|(i, &b)| b.then_some(i)).collect();
    let m1c_enabled: Vec<usize> = m1c_claim.component_enable_bits.iter().enumerate().filter_map(|(i, &b)| b.then_some(i)).collect();
    eprintln!("  M1b enabled idx: {:?}", m1b_enabled);
    eprintln!("  M1c enabled idx: {:?}", m1c_enabled);
    let diff_m1b_only: Vec<_> = m1b_enabled.iter().filter(|i| !m1c_enabled.contains(i)).collect();
    let diff_m1c_only: Vec<_> = m1c_enabled.iter().filter(|i| !m1b_enabled.contains(i)).collect();
    eprintln!("  Only-in-M1b:   {:?}", diff_m1b_only);
    eprintln!("  Only-in-M1c:   {:?}", diff_m1c_only);
}
