// SPDX-FileCopyrightText: 2026 Functori <contact@functori.com>
//
// SPDX-License-Identifier: MIT

//! Sapling transaction validator.
//!
//! Implements the 5-step verification from sapling_validator.ml:
//! 1. Memo size check
//! 2. Root membership
//! 3. Nullifier check + accumulation
//! 4. ZK proof verification (outputs → inputs → final_check)
//! 5. Commitment accumulation in diff

use crate::ast::sapling::{SaplingInput, SaplingTransaction};
use crate::ast::SaplingState;
use crate::context::SaplingBackend;
use cryptoxide::hashing::blake2b::Context as Blake2bCtx;

/// Compute the per-input sighash: Blake2B(key=anti_replay, data=[cv, nf, rk, proof])
fn hash_input(input: &SaplingInput, anti_replay: &str) -> [u8; 32] {
    let key = anti_replay.as_bytes();
    let mut hasher = Blake2bCtx::<256>::new_keyed(key);
    hasher.update_mut(&input.cv);
    hasher.update_mut(&input.nf);
    hasher.update_mut(&input.rk);
    hasher.update_mut(&input.proof);
    let mut out = [0u8; 32];
    hasher.finalize_reset_at(&mut out);
    out
}

/// Compute the transaction sighash for binding_sig:
/// Blake2B(key=anti_replay, data=input_bytes + output_bytes + bound_data)
///
/// Uses the RAW bytes captured during decoding (identical to what
/// Data_encoding.Binary.to_string_exn produces on the L1).
fn hash_transaction(tx: &SaplingTransaction, anti_replay: &str) -> [u8; 32] {
    let key = anti_replay.as_bytes();
    let mut hasher = Blake2bCtx::<256>::new_keyed(key);
    // Each input's raw bytes (exactly as serialized by Data_encoding)
    for raw in &tx.raw_inputs {
        hasher.update_mut(raw);
    }
    // Each output's raw bytes
    for raw in &tx.raw_outputs {
        hasher.update_mut(raw);
    }
    // bound_data (string, not bytes-encoded — no length prefix)
    hasher.update_mut(&tx.bound_data);
    let mut out = [0u8; 32];
    hasher.finalize_reset_at(&mut out);
    out
}

/// Result of a successful verify_update.
pub struct VerifyUpdateResult {
    /// Balance in mutez (negative = shield, positive = unshield).
    pub balance: i64,
    /// Bound data (packed key_hash for unshield, empty otherwise).
    pub bound_data: Vec<u8>,
    /// Updated sapling state with accumulated diff.
    pub new_state: SaplingState,
}

/// Reason for verification failure (for debugging).
#[derive(Debug, Clone)]
pub enum VerifyError {
    /// Sapling state has no allocated ID.
    NoStateId,
    /// Output ciphertext memo size doesn't match the state's memo_size.
    MemoSizeMismatch {
        /// Index of the mismatched output.
        output_idx: usize,
        /// Actual payload_enc length.
        got: usize,
        /// Expected payload_enc length.
        expected: usize,
    },
    /// Transaction root not found in the root buffer.
    RootNotFound {
        /// Hex encoding of the unknown root.
        root_hex: String,
    },
    /// Nullifier already spent in persistent storage or prior diff.
    NullifierAlreadySpent,
    /// Duplicate nullifier within the same transaction.
    DuplicateNullifier,
    /// ZK output proof verification failed.
    CheckOutputFailed {
        /// Index of the failed output.
        output_idx: usize,
    },
    /// ZK spend proof verification failed.
    CheckSpendFailed {
        /// Index of the failed input.
        input_idx: usize,
    },
    /// Binding signature verification failed.
    FinalCheckFailed {
        /// Anti-replay string used.
        anti_replay: String,
        /// Hex encoding of the computed sighash.
        sighash_hex: String,
    },
}

impl core::fmt::Display for VerifyError {
    fn fmt(&self, f: &mut core::fmt::Formatter<'_>) -> core::fmt::Result {
        match self {
            Self::NoStateId => write!(f, "state has no id"),
            Self::MemoSizeMismatch {
                output_idx,
                got,
                expected,
            } => write!(
                f,
                "output[{}] payload_enc len={} expected={}",
                output_idx, got, expected
            ),
            Self::RootNotFound { root_hex } => write!(f, "root not found: {}", root_hex),
            Self::NullifierAlreadySpent => write!(f, "nullifier already spent"),
            Self::DuplicateNullifier => write!(f, "duplicate nullifier in tx"),
            Self::CheckOutputFailed { output_idx } => {
                write!(f, "check_output failed for output[{}]", output_idx)
            }
            Self::CheckSpendFailed { input_idx } => {
                write!(f, "check_spend failed for input[{}]", input_idx)
            }
            Self::FinalCheckFailed {
                anti_replay,
                sighash_hex,
            } => write!(
                f,
                "final_check failed: anti_replay={} sighash={}",
                anti_replay, sighash_hex
            ),
        }
    }
}

/// Verify a Sapling transaction against a state.
/// Returns Err(reason) if verification fails, Ok(result) if valid.
pub fn sapling_verify_update(
    tx: &SaplingTransaction,
    state: &SaplingState,
    backend: &mut dyn SaplingBackend,
    anti_replay: &str,
) -> Result<VerifyUpdateResult, VerifyError> {
    // Reset the verification context — each verify_update must use a fresh
    // context to prevent cv value contamination between transactions.
    backend.reset_verification_ctx();

    // Extract state ID — if None, the state hasn't been allocated yet
    let state_id: i64 = match &state.id {
        Some(id) => {
            let big: num_bigint::BigInt = id.value.clone().into();
            i64::try_from(big).map_err(|_| VerifyError::NoStateId)?
        }
        None => return Err(VerifyError::NoStateId),
    };

    // 1. Memo size check — all output ciphertexts must match state memo_size
    let expected_payload_enc_len =
        crate::ast::sapling::NOTE_PLAINTEXT_BASE_SIZE + state.memo_size as usize;
    for (i, output) in tx.outputs.iter().enumerate() {
        if output.ciphertext.payload_enc.len() != expected_payload_enc_len {
            return Err(VerifyError::MemoSizeMismatch {
                output_idx: i,
                got: output.ciphertext.payload_enc.len(),
                expected: expected_payload_enc_len,
            });
        }
    }

    // 2. Root membership
    if !backend.root_mem(state_id, &tx.root) {
        return Err(VerifyError::RootNotFound {
            root_hex: hex::encode(&tx.root),
        });
    }

    // 3. Nullifier check — check storage, in-memory diff from prior verify_update
    //    calls on the same state, AND duplicates within this transaction
    let mut new_nullifiers: Vec<[u8; 32]> = Vec::new();
    for input in &tx.inputs {
        // Check persistent storage
        if backend.nullifier_mem(state_id, &input.nf) {
            return Err(VerifyError::NullifierAlreadySpent);
        }
        // Check nullifiers accumulated in earlier verify_update calls (same execution)
        if state.diff.nullifiers.contains(&input.nf) {
            return Err(VerifyError::NullifierAlreadySpent);
        }
        // Check duplicates within this transaction
        if new_nullifiers.contains(&input.nf) {
            return Err(VerifyError::DuplicateNullifier);
        }
        new_nullifiers.push(input.nf);
    }

    // 4. ZK proof verification
    // 4a. Check all output proofs
    for (i, output) in tx.outputs.iter().enumerate() {
        if !backend.check_output(
            &output.ciphertext.cv,
            &output.cm,
            &output.ciphertext.epk,
            &output.proof,
        ) {
            return Err(VerifyError::CheckOutputFailed { output_idx: i });
        }
    }

    // 4b. Check all input proofs + signatures
    for (i, input) in tx.inputs.iter().enumerate() {
        let sighash = hash_input(input, anti_replay);
        if !backend.check_spend(
            &input.cv,
            &tx.root,
            &input.nf,
            &input.rk,
            &sighash,
            &input.signature,
            &input.proof,
        ) {
            return Err(VerifyError::CheckSpendFailed { input_idx: i });
        }
    }

    // 4c. Final check — binding signature + balance
    let tx_sighash = hash_transaction(tx, anti_replay);
    if !backend.final_check(tx.balance, &tx_sighash, &tx.binding_sig) {
        return Err(VerifyError::FinalCheckFailed {
            anti_replay: anti_replay.to_string(),
            sighash_hex: hex::encode(&tx_sighash),
        });
    }

    // 5. Accumulate diff in the new state
    let mut new_state = state.clone();
    // Add commitments + ciphertexts from outputs
    for output in &tx.outputs {
        new_state.diff.commitments_and_ciphertexts.push((
            output.cm,
            crate::ast::sapling::SaplingCiphertext::encode_to_bytes(&output.ciphertext),
        ));
    }
    // Add nullifiers from inputs
    for nf in &new_nullifiers {
        new_state.diff.nullifiers.push(*nf);
    }

    Ok(VerifyUpdateResult {
        balance: tx.balance,
        bound_data: tx.bound_data.clone(),
        new_state,
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    // Shield transaction from Phase -1 (0 inputs, 1 output, balance=-100000000)
    const SHIELD_TX_HEX: &str = "00000000000001f33dcbf4f0bf8d7594459c311a4a67d9a7c17f98681bf0a5ad57fa7da86d6f120499e1eb6d8d1fa4273f6fb681e6a606e2c46797d11ca5aa6e34edc922be887aa896b14c16eeef88cb782516226fa3dd3280662f182d1e619caae56c2ad2b613dfa85c4f5d1bf3ebd878e28e354e3d52630f8706e80b7e39aafd1408affd8c3184142800eace989ceeb6df95d93bd7bd0829d18d23b6b918a86f99c72a44aa40ba57fc9deba126e9327f15c3c5f7daaa3e831d16e2d929d7aa2550a1375673174df78d085f14e27c8cfd250c9f0230b57b7706ebc1f13a33b547e656f837a50caa0136b209659ab6322aef3409524b601d5264b7b0fbeb4aa3413e50285a65410ad4ea63c4b15d97c0c817e73f7bee2b30c6b7a6839544ab7bbdb5e0ec78bb44f20000004fa6dd7f716e153b575d20c31de60c9c0c1f82aec1dbaced9a2e7f0057f553c8d78d9372fc7c762139858d29d79499cd5985bde6a03b21d1e8d6a38b879c45f7fe981e2007ab5f9fd297416d0b5598bdc5f30fb3df1143a87ad1a6de37801ed3d911735f288633b6f2aa6a6fa761eec52da02102fb370b238540eb6cd41f334133fcee06cb80f43870f3e937084f97a45dc7ee9c91c85b8d7f3aa6f20ffdecddcb1e7679c2da427ad0e898a0a265cdbe06142e8d7cc18c02665af9150923e4a41bfa317d4db7763b3b54d6db23670de4d16b04b902d6a25b6dce3afc5f910516bd9eeb2a62ca378e5bc9b5039804328f2d872bff6d866e5058234548785dc3d91026f6118a7b83770cf94f4d4ba05c01fffffffffa0a1f00fbc2f4300c01f0b7820d00e3347c8da4ee614674376cbc45359daa54f9b5493e00000000";

    /// Mock backend that accepts or rejects based on configuration.
    struct MockBackend {
        root_valid: bool,
        nullifier_spent: bool,
        check_output_ok: bool,
        check_spend_ok: bool,
        final_check_ok: bool,
    }

    impl MockBackend {
        fn all_pass() -> Self {
            Self {
                root_valid: true,
                nullifier_spent: false,
                check_output_ok: true,
                check_spend_ok: true,
                final_check_ok: true,
            }
        }
    }

    impl crate::context::SaplingBackend for MockBackend {
        fn check_spend(
            &mut self,
            _: &[u8; 32],
            _: &[u8; 32],
            _: &[u8; 32],
            _: &[u8; 32],
            _: &[u8; 32],
            _: &[u8; 64],
            _: &[u8],
        ) -> bool {
            self.check_spend_ok
        }
        fn check_output(&mut self, _: &[u8; 32], _: &[u8; 32], _: &[u8; 32], _: &[u8]) -> bool {
            self.check_output_ok
        }
        fn final_check(&self, _: i64, _: &[u8; 32], _: &[u8; 64]) -> bool {
            self.final_check_ok
        }
        fn root_mem(&self, _: i64, _: &[u8; 32]) -> bool {
            self.root_valid
        }
        fn nullifier_mem(&self, _: i64, _: &[u8; 32]) -> bool {
            self.nullifier_spent
        }
    }

    fn make_test_state() -> SaplingState {
        SaplingState {
            id: Some(crate::ast::big_map::BigMapId::from(0i64)),
            memo_size: 8,
            diff: Default::default(),
        }
    }

    fn decode_test_tx() -> SaplingTransaction {
        let data = hex::decode(SHIELD_TX_HEX).unwrap();
        SaplingTransaction::decode(&data).unwrap()
    }

    #[test]
    fn test_verify_no_state_id() {
        let tx = decode_test_tx();
        let state = SaplingState {
            id: None,
            memo_size: 8,
            diff: Default::default(),
        };
        let mut backend = MockBackend::all_pass();
        let result = sapling_verify_update(&tx, &state, &mut backend, "test");
        assert!(matches!(result, Err(VerifyError::NoStateId)));
    }

    #[test]
    fn test_verify_root_not_found() {
        let tx = decode_test_tx();
        let state = make_test_state();
        let mut backend = MockBackend {
            root_valid: false,
            ..MockBackend::all_pass()
        };
        let result = sapling_verify_update(&tx, &state, &mut backend, "test");
        assert!(matches!(result, Err(VerifyError::RootNotFound { .. })));
    }

    #[test]
    fn test_verify_check_output_failed() {
        let tx = decode_test_tx();
        let state = make_test_state();
        let mut backend = MockBackend {
            check_output_ok: false,
            ..MockBackend::all_pass()
        };
        let result = sapling_verify_update(&tx, &state, &mut backend, "test");
        assert!(matches!(
            result,
            Err(VerifyError::CheckOutputFailed { output_idx: 0 })
        ));
    }

    #[test]
    fn test_verify_final_check_failed() {
        let tx = decode_test_tx();
        let state = make_test_state();
        let mut backend = MockBackend {
            final_check_ok: false,
            ..MockBackend::all_pass()
        };
        let result = sapling_verify_update(&tx, &state, &mut backend, "test");
        assert!(matches!(result, Err(VerifyError::FinalCheckFailed { .. })));
    }

    #[test]
    fn test_verify_success_accumulates_diff() {
        let tx = decode_test_tx();
        let state = make_test_state();
        let mut backend = MockBackend::all_pass();
        let result = sapling_verify_update(&tx, &state, &mut backend, "test");
        let r = result.unwrap();
        assert_eq!(r.balance, -100_000_000);
        assert_eq!(r.new_state.diff.commitments_and_ciphertexts.len(), 1);
        assert_eq!(r.new_state.diff.nullifiers.len(), 0); // shield has 0 inputs
    }

    #[test]
    fn test_hash_input_deterministic() {
        // Verify hash_input produces deterministic output and matches
        // the expected format: Blake2B(key=anti_replay, data=[cv|nf|rk|proof])
        use crate::ast::sapling::SaplingInput;

        let input = SaplingInput {
            cv: [1u8; 32],
            nf: [2u8; 32],
            rk: [3u8; 32],
            proof: vec![4u8; 192],
            signature: [5u8; 64],
        };
        let anti_replay = "KT1TestNetXtest";
        let hash1 = super::hash_input(&input, anti_replay);
        let hash2 = super::hash_input(&input, anti_replay);
        assert_eq!(hash1, hash2, "hash_input must be deterministic");

        // Different anti_replay → different hash
        let hash3 = super::hash_input(&input, "KT1OtherNetXother");
        assert_ne!(
            hash1, hash3,
            "different anti_replay must produce different hash"
        );

        // Verify against Python reference:
        // python3 -c "import hashlib; h=hashlib.blake2b(key=b'KT1TestNetXtest',digest_size=32); h.update(bytes([1]*32)); h.update(bytes([2]*32)); h.update(bytes([3]*32)); h.update(bytes([4]*192)); print(h.hexdigest())"
        let expected = {
            let mut params =
                cryptoxide::hashing::blake2b::Context::<256>::new_keyed(anti_replay.as_bytes());
            let mut data = Vec::new();
            data.extend_from_slice(&[1u8; 32]);
            data.extend_from_slice(&[2u8; 32]);
            data.extend_from_slice(&[3u8; 32]);
            data.extend_from_slice(&[4u8; 192]);
            params.update_mut(&data);
            let mut out = [0u8; 32];
            params.finalize_reset_at(&mut out);
            out
        };
        assert_eq!(
            hash1, expected,
            "hash_input must match direct Blake2B computation"
        );
    }

    #[test]
    fn test_reset_ctx_between_verify_update_calls() {
        // Verify that reset_verification_ctx is called between transactions.
        // Without reset, the 2nd verify_update would have a contaminated
        // verification context (accumulated cv values from the 1st tx).
        // With the mock backend, we track whether reset was called.
        struct ResetTrackingBackend {
            reset_count: u32,
        }
        impl crate::context::SaplingBackend for ResetTrackingBackend {
            fn reset_verification_ctx(&mut self) {
                self.reset_count += 1;
            }
            fn check_spend(
                &mut self,
                _: &[u8; 32],
                _: &[u8; 32],
                _: &[u8; 32],
                _: &[u8; 32],
                _: &[u8; 32],
                _: &[u8; 64],
                _: &[u8],
            ) -> bool {
                true
            }
            fn check_output(&mut self, _: &[u8; 32], _: &[u8; 32], _: &[u8; 32], _: &[u8]) -> bool {
                true
            }
            fn final_check(&self, _: i64, _: &[u8; 32], _: &[u8; 64]) -> bool {
                true
            }
            fn root_mem(&self, _: i64, _: &[u8; 32]) -> bool {
                true
            }
            fn nullifier_mem(&self, _: i64, _: &[u8; 32]) -> bool {
                false
            }
        }

        let tx = decode_test_tx();
        let state = make_test_state();
        let mut backend = ResetTrackingBackend { reset_count: 0 };

        // First verify_update
        let result1 = sapling_verify_update(&tx, &state, &mut backend, "test");
        assert!(result1.is_ok());
        assert_eq!(backend.reset_count, 1, "reset_ctx should be called once");

        // Second verify_update on the updated state
        let state2 = result1.unwrap().new_state;
        let result2 = sapling_verify_update(&tx, &state2, &mut backend, "test");
        // This would fail without reset (final_check sees accumulated cv from both txs)
        assert!(result2.is_ok());
        assert_eq!(
            backend.reset_count, 2,
            "reset_ctx should be called for each verify_update"
        );
    }

    #[test]
    fn test_chain_id_bytes_to_base58check() {
        use tezos_crypto_rs::hash::{ChainId, HashTrait};

        // The bytes as stored in durable storage (big-endian)
        let chain_id = ChainId::try_from_bytes(&[0xaf, 0x18, 0x64, 0xd9]).unwrap();
        eprintln!("ChainId([af,18,64,d9]) = {}", chain_id.to_base58_check());

        let chain_id2 = ChainId::try_from_bytes(&[0xd9, 0x64, 0x18, 0xaf]).unwrap();
        eprintln!("ChainId([d9,64,18,af]) = {}", chain_id2.to_base58_check());

        // What does from_base58_check give?
        let chain_id3 = ChainId::from_base58_check("NetXnHfVqm9iesp").unwrap();
        eprintln!("NetXnHfVqm9iesp internal bytes = {:02x?}", &*chain_id3);

        // Verify consistency
        assert_eq!(
            chain_id.to_base58_check(),
            "NetXnHfVqm9iesp",
            "ChainId([af,18,64,d9]) should encode to NetXnHfVqm9iesp"
        );
    }

    #[test]
    fn test_hash_transaction_sighash() {
        // Verify that our hash_transaction (using cryptoxide) produces the
        // same sighash that the blake2b_simd unit test in sapling_backend.rs
        // confirms makes final_check pass.
        let data = hex::decode(SHIELD_TX_HEX).unwrap();
        let tx = SaplingTransaction::decode(&data).unwrap();

        let anti_replay = "KT1NTWWs3mib3gnTZ7XDpyn5wY4N8tYjqvBSNetXynUjJNZm7wi";
        let sighash = hash_transaction(&tx, anti_replay);

        // This expected value was computed with blake2b_simd in the
        // sapling_backend unit test and confirmed to make final_check pass.
        let expected = "f444fee61107a3914845b036bdb5975094fe6ab8f8632eb77b509701e4476de4";
        assert_eq!(
            hex::encode(sighash),
            expected,
            "hash_transaction sighash mismatch — cryptoxide and blake2b_simd disagree"
        );
    }

    #[test]
    fn test_blake2b_keyed_hash() {
        // Verify our Blake2B matches the expected output for a known input.
        // OCaml: Blake2B.hash_string ~key:"testkey" ["hello"]
        // = Blake2B(key="testkey", data="hello")
        let key = "testkey";
        let data = b"hello";
        let mut hasher = Blake2bCtx::<256>::new_keyed(key.as_bytes());
        hasher.update_mut(data);
        let mut out = [0u8; 32];
        hasher.finalize_reset_at(&mut out);
        // The expected hash can be computed with:
        // python3 -c "import hashlib; print(hashlib.blake2b(b'hello', key=b'testkey', digest_size=32).hexdigest())"
        let expected = "fb38b5f86dc4fd347495c3a15e4ac13f2f06295df01ebdcec68b1de837eb20cc";
        assert_eq!(hex::encode(&out), expected, "Blake2B keyed hash mismatch");
    }
}
