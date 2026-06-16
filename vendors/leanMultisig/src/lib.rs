use backend::*;

pub use backend::ProofError;
pub use rec_aggregation::{AggregatedXMSS, AggregationTopology, xmss_aggregate, xmss_verify_aggregation};
pub use xmss::{MESSAGE_LEN_FE, XmssPublicKey, XmssSecretKey, XmssSignature, xmss_key_gen, xmss_sign, xmss_verify};

pub type F = KoalaBear;

/// Call once before proving. Compiles the aggregation program and precomputes DFT twiddles.
pub fn setup_prover() {
    rec_aggregation::init_aggregation_bytecode();
    precompute_dft_twiddles::<F>(1 << 24);
}

/// Call once before verifying (not needed if `setup_prover` was already called).
pub fn setup_verifier() {
    rec_aggregation::init_aggregation_bytecode();
}

/// Canonical little-endian bytes of the compiled recursive-aggregation
/// bytecode's Poseidon hash. This value is folded into the verifier's
/// Fiat–Shamir transcript (see `verify_execution`), so every node must agree
/// on it bit-for-bit, on every architecture and build — otherwise they would
/// disagree on an otherwise-valid aggregate. Exposed for determinism tests.
/// `setup_verifier` (or `setup_prover`) must have run first, or
/// `get_aggregation_bytecode` panics.
pub fn aggregation_bytecode_hash_bytes() -> [u8; 32] {
    use backend::PrimeField32;
    let hash = rec_aggregation::get_aggregation_bytecode().hash;
    // DIGEST field elements, 4 canonical bytes each = 32 bytes.
    assert_eq!(hash.len(), 8, "unexpected digest length");
    let mut out = [0u8; 32];
    for (i, f) in hash.iter().enumerate() {
        out[i * 4..i * 4 + 4].copy_from_slice(&f.as_canonical_u32().to_le_bytes());
    }
    out
}
