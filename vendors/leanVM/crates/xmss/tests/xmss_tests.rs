use rand::{Rng, SeedableRng, rngs::StdRng};
use xmss::*;

fn test_message() -> Message {
    std::array::from_fn(|i| (i * 3 + 7) as u8)
}

#[test]
fn keygen_sign_verify() {
    let seed: [u8; 32] = std::array::from_fn(|i| i as u8);
    let message = test_message();

    for leaf_index in [0u32, 1234, u32::MAX] {
        let (sk, pk) = key_gen_from_seed(seed, leaf_index.saturating_sub(1), leaf_index.saturating_add(2)).unwrap();
        let sig = sign(&sk, &message, leaf_index).unwrap();
        verify(&pk, &message, &sig).unwrap();
        assert_eq!(sign(&sk, &message, leaf_index).unwrap(), sig);
    }
}

#[test]
fn serialize_deserialize_and_size() {
    let seed: [u8; 32] = std::array::from_fn(|i| i as u8);
    let message = test_message();
    let leaf_index = 110;

    let (sk, pk) = key_gen_from_seed(seed, 100, 115).unwrap();
    let sig = sign(&sk, &message, leaf_index).unwrap();

    let public_key_bytes = bincode::serialize(&pk).unwrap();
    assert_eq!(public_key_bytes.len(), PUB_KEY_SIZE);
    let decoded_public_key: XmssPublicKey = bincode::deserialize(&public_key_bytes).unwrap();
    assert_eq!(pk, decoded_public_key);

    let signature_bytes = bincode::serialize(&sig).unwrap();
    assert_eq!(signature_bytes.len(), SIG_SIZE);
    let decoded_signature: XmssSignature = bincode::deserialize(&signature_bytes).unwrap();
    assert_eq!(sig, decoded_signature);

    verify(&decoded_public_key, &message, &decoded_signature).unwrap();
}

#[test]
fn deterministic_keygen_and_range_separation() {
    let seed = [3u8; 32];
    let (_, pk) = key_gen_from_seed(seed, 50, 60).unwrap();
    let (_, same_seed_and_range) = key_gen_from_seed(seed, 50, 60).unwrap();
    assert_eq!(pk, same_seed_and_range);
    // A different range changes the filler/real split, hence the root.
    let (_, longer_range) = key_gen_from_seed(seed, 50, 61).unwrap();
    assert_ne!(pk.merkle_root, longer_range.merkle_root);
}

#[test]
fn tweak_separates_hash_domains() {
    let pp = [7u8; PUBLIC_PARAM_LEN];
    let x = [1u8; DIGEST_LEN];
    let base = tweak_hash(&pp, TWEAK_TYPE_CHAIN, 3, 5, &x);
    // Different type, position, index, or public parameter: different hash.
    assert_ne!(base, tweak_hash(&pp, TWEAK_TYPE_MERKLE, 3, 5, &x));
    assert_ne!(base, tweak_hash(&pp, TWEAK_TYPE_CHAIN, 4, 5, &x));
    assert_ne!(base, tweak_hash(&pp, TWEAK_TYPE_CHAIN, 3, 6, &x));
    assert_ne!(base, tweak_hash(&[8u8; PUBLIC_PARAM_LEN], TWEAK_TYPE_CHAIN, 3, 5, &x));
    // Standard BLAKE2s binds the exact payload length.
    let mut extended = [0u8; STATE_LEN];
    extended[..DIGEST_LEN].copy_from_slice(&x);
    assert_ne!(base, tweak_hash(&pp, TWEAK_TYPE_CHAIN, 3, 5, &extended));
}

/// The multi-block WOTS public-key hash is standard BLAKE2s of `tweak | pp |
/// payload`, assembled independently here and streamed in unrelated chunks.
#[test]
fn multi_block_tweak_hash_is_standard_blake2s() {
    let pp = [9u8; PUBLIC_PARAM_LEN];
    let payload = [5u8; V * DIGEST_LEN];
    let mut input = Vec::new();
    input.extend_from_slice(&make_tweak(TWEAK_TYPE_WOTS_PK, 0, 42));
    input.extend_from_slice(&pp);
    input.extend_from_slice(&payload);

    let mut hasher = primitives::hash::Hasher::new();
    for chunk in input.chunks(37) {
        hasher.update(chunk);
    }
    let expected = hasher.finalize();
    assert_eq!(expected, primitives::hash::hash(&input));
    assert_eq!(
        tweak_hash(&pp, TWEAK_TYPE_WOTS_PK, 0, 42, &payload),
        expected[..DIGEST_LEN]
    );
}

#[test]
fn tampered_signatures_rejected() {
    let seed = [9u8; 32];
    let message = test_message();
    let leaf_index = 7;
    let (sk, pk) = key_gen_from_seed(seed, 0, 15).unwrap();
    let sig = sign(&sk, &message, leaf_index).unwrap();
    verify(&pk, &message, &sig).unwrap();

    let mut bad_message = message;
    bad_message[0] ^= 1;
    assert!(verify(&pk, &bad_message, &sig).is_err());

    let mut wrong_leaf_index = sig.clone();
    wrong_leaf_index.leaf_index = leaf_index + 1;
    assert!(verify(&pk, &message, &wrong_leaf_index).is_err());

    let mut bad_chain_tip = sig.clone();
    bad_chain_tip.wots_signature.chain_tips[5][0] ^= 1;
    assert!(verify(&pk, &message, &bad_chain_tip).is_err());

    let mut bad_randomness = sig.clone();
    bad_randomness.wots_signature.randomness[0] ^= 1;
    assert!(verify(&pk, &message, &bad_randomness).is_err());

    let mut bad_merkle_path = sig.clone();
    bad_merkle_path.merkle_proof[10][3] ^= 1;
    assert_eq!(
        verify(&pk, &message, &bad_merkle_path),
        Err(XmssVerifyError::InvalidMerklePath)
    );

    assert_eq!(sign(&sk, &message, 16), Err(XmssSignError::LeafIndexOutOfRange));
}

/// Detect changes to the encoding predicate through its grinding cost.
#[test]
#[ignore]
fn encoding_grinding_bits() {
    let n = 200;
    let pp = [0u8; PUBLIC_PARAM_LEN];
    let mut total_iters = 0u64;
    for i in 0..n {
        let mut rng = StdRng::seed_from_u64(i as u64);
        let message: Message = rng.random();
        let (_, _, num_iters) = find_randomness_for_wots_encoding(&message, i as u32, &pp, &rng.random()).unwrap();
        total_iters += num_iters;
    }
    let bits = (total_iters as f64 / n as f64).log2();
    println!("Average grinding bits: {bits:.1}");
    assert!((13.5..15.5).contains(&bits), "grinding cost moved: {bits:.2} bits");
}

/// A reloaded secret key must sign exactly as the original does, so that
/// persisting one is a real alternative to regenerating it.
#[test]
fn secret_key_survives_a_round_trip() {
    let seed: [u8; 32] = std::array::from_fn(|i| (i * 11) as u8);
    let (sk, pk) = key_gen_from_seed(seed, 40, 45).unwrap();
    let reloaded: XmssSecretKey = bincode::deserialize(&bincode::serialize(&sk).unwrap()).unwrap();

    assert_eq!(reloaded.public_key(), pk);
    assert_eq!(reloaded.leaf_index_range(), 40..=45);
    let message = test_message();
    for leaf_index in [40, 43, 45] {
        let sig = sign(&reloaded, &message, leaf_index as u32).unwrap();
        verify(&pk, &message, &sig).unwrap();
    }
    assert_eq!(sign(&reloaded, &message, 46), Err(XmssSignError::LeafIndexOutOfRange));
}

/// The SSZ encoding is the container's fields concatenated, in declaration
/// order. Assembled independently here, so a reordered or resized field cannot
/// be mirrored by the impl.
#[test]
fn ssz_layout_is_exact() {
    let seed: [u8; 32] = std::array::from_fn(|i| (i * 5 + 1) as u8);
    let message = test_message();
    let leaf_index = 300;
    let (sk, pk) = key_gen_from_seed(seed, 290, 310).unwrap();
    let sig = sign(&sk, &message, leaf_index).unwrap();

    let mut expected_pk = Vec::new();
    expected_pk.extend_from_slice(&pk.merkle_root);
    expected_pk.extend_from_slice(&pk.public_param);
    assert_eq!(expected_pk.len(), PUB_KEY_SSZ_LEN);
    assert_eq!(pk.as_ssz_bytes(), expected_pk);
    assert_eq!(expected_pk, pk.flatten());

    let mut expected_sig = Vec::new();
    for chain_tip in &sig.wots_signature.chain_tips {
        expected_sig.extend_from_slice(chain_tip);
    }
    expected_sig.extend_from_slice(&sig.wots_signature.randomness);
    for neighbour in &sig.merkle_proof {
        expected_sig.extend_from_slice(neighbour);
    }
    expected_sig.extend_from_slice(&leaf_index.to_le_bytes());
    assert_eq!(expected_sig.len(), SIGNATURE_SSZ_LEN);
    assert_eq!(sig.as_ssz_bytes(), expected_sig);

    // Round trip, and the decoded pair still verifies.
    let decoded_pk = XmssPublicKey::from_ssz_bytes(&expected_pk).unwrap();
    let decoded_sig = XmssSignature::from_ssz_bytes(&expected_sig).unwrap();
    assert_eq!(decoded_pk, pk);
    assert_eq!(decoded_sig, sig);
    verify(&decoded_pk, &message, &decoded_sig).unwrap();
}

/// A fixed-length container rejects any other length, and only that.
#[test]
fn ssz_rejects_wrong_lengths() {
    for len in [0, PUB_KEY_SSZ_LEN - 1, PUB_KEY_SSZ_LEN + 1] {
        assert!(matches!(
            XmssPublicKey::from_ssz_bytes(&vec![0u8; len]),
            Err(DecodeError::InvalidByteLength { .. })
        ));
    }
    for len in [0, SIGNATURE_SSZ_LEN - 1, SIGNATURE_SSZ_LEN + 1] {
        assert!(matches!(
            XmssSignature::from_ssz_bytes(&vec![0u8; len]),
            Err(DecodeError::InvalidByteLength { .. })
        ));
    }
    // Every byte string of the right length is a well-formed encoding.
    XmssPublicKey::from_ssz_bytes(&[0xab; PUB_KEY_SSZ_LEN]).unwrap();
    XmssSignature::from_ssz_bytes(&[0xcd; SIGNATURE_SSZ_LEN]).unwrap();
}

/// `prepare` only warms a cache, so it must change no signature, and a later
/// leaf index in a different bottom subtree must still evict what it left behind.
#[test]
fn prepare_warms_without_changing_signatures() {
    let seed = [21u8; 32];
    let message = test_message();
    let (sk, pk) = key_gen_from_seed(seed, 0, 255).unwrap();

    // 0 and 200 are far enough apart to land in different bottom subtrees.
    sk.prepare(200).unwrap();
    let after_prepare = sign(&sk, &message, 200).unwrap();
    verify(&pk, &message, &after_prepare).unwrap();

    let fresh = sign(&sk, &message, 200).unwrap();
    assert_eq!(after_prepare, fresh);

    // A miss on the warmed subtree rebuilds rather than reusing it.
    sk.prepare(0).unwrap();
    let other = sign(&sk, &message, 0).unwrap();
    verify(&pk, &message, &other).unwrap();

    assert_eq!(sk.prepare(256), Err(XmssSignError::LeafIndexOutOfRange));
}

/// The rng entry point must forward `(seed, leaf_index_start, leaf_index_end)` in that
/// order, and draw a fresh seed on every call.
#[test]
fn key_gen_draws_a_usable_seed() {
    let mut rng = StdRng::seed_from_u64(99);
    let message = test_message();
    let (sk, pk) = key_gen(&mut rng, 70, 80).unwrap();
    assert_eq!(sk.leaf_index_range(), 70..=80);
    let sig = sign(&sk, &message, 75).unwrap();
    verify(&pk, &message, &sig).unwrap();

    // A fresh draw is a different key.
    let (_, other) = key_gen(&mut rng, 70, 80).unwrap();
    assert_ne!(pk, other);

    assert_eq!(key_gen(&mut rng, 80, 70).unwrap_err(), XmssKeyGenError::InvalidRange);
}

/// Wall-clock cost of the three algorithms, and the sizes they move. Key
/// generation and the secret key both scale with the leaf-index range, so the sweep
/// is over that; signing is reported both on a cache hit and on a miss.
///
/// cargo test --release -p xmss --test xmss_tests -- key_gen_sign_verify_bench --ignored --nocapture
#[test]
#[ignore = "manual release benchmark"]
fn key_gen_sign_verify_bench() {
    fn timed<T>(iterations: usize, mut run: impl FnMut(usize) -> T) -> f64 {
        let start = std::time::Instant::now();
        for i in 0..iterations {
            std::hint::black_box(run(i));
        }
        start.elapsed().as_secs_f64() / iterations as f64
    }

    println!("public key {PUB_KEY_SIZE} B, message {MESSAGE_LEN} B, signature {SIG_SIZE} B");
    println!("  log R   key_gen      sign warm    sign cold    verify      secret key");

    let message = test_message();
    for log_range in [8, 12, 16, 20] {
        let range = 1u32 << log_range;
        let iterations = std::cmp::max(1, 1 << (16usize.saturating_sub(log_range)));
        let key_gen_time = timed(iterations, |i| key_gen_from_seed([i as u8; 32], 0, range - 1).unwrap());

        let (sk, pk) = key_gen_from_seed([0; 32], 0, range - 1).unwrap();
        // One bottom subtree covers 2^split_level leaf indices: consecutive indices hit
        // the cache, indices a subtree apart rebuild it every time.
        let split = primitives::log2_ceil_usize(range as usize).div_ceil(2);
        let warm = timed(16, |i| sign(&sk, &message, i as LeafIndex).unwrap());
        let cold = timed(8, |i| sign(&sk, &message, (i as LeafIndex) << split).unwrap());

        let signature = sign(&sk, &message, 0).unwrap();
        let verify_time = timed(256, |_| verify(&pk, &message, &signature).unwrap());
        let secret_key_len = bincode::serialize(&sk).unwrap().len();

        println!(
            "  {log_range:>5}   {:>7.2} ms   {:>7.3} ms  {:>7.3} ms  {:>7.3} ms  {secret_key_len:>7} B",
            key_gen_time * 1e3,
            warm * 1e3,
            cold * 1e3,
            verify_time * 1e3,
        );
    }
}
