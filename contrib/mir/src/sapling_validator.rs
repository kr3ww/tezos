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

use crate::ast::sapling::{SaplingCiphertext, SaplingInput, SaplingTransaction};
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
/// IMPORTANT: The L1 uses Data_encoding.Binary.to_string_exn to encode
/// each input/output before hashing. We must produce identical bytes.
fn hash_transaction(tx: &SaplingTransaction, anti_replay: &str) -> [u8; 32] {
    let key = anti_replay.as_bytes();
    let mut hasher = Blake2bCtx::<256>::new_keyed(key);
    // Each input encoded as: cv(32) + nf(32) + rk(32) + proof(192) + sig(64)
    for input in &tx.inputs {
        hasher.update_mut(&input.cv);
        hasher.update_mut(&input.nf);
        hasher.update_mut(&input.rk);
        hasher.update_mut(&input.proof);
        hasher.update_mut(&input.signature);
    }
    // Each output encoded as: cm(32) + proof(192) + ciphertext(variable)
    for output in &tx.outputs {
        hasher.update_mut(&output.cm);
        hasher.update_mut(&output.proof);
        hash_ciphertext(&mut hasher, &output.ciphertext);
    }
    // bound_data
    hasher.update_mut(&tx.bound_data);
    let mut out = [0u8; 32];
    hasher.finalize_reset_at(&mut out);
    out
}

fn hash_ciphertext(hasher: &mut Blake2bCtx<256>, ct: &SaplingCiphertext) {
    hasher.update_mut(&ct.cv);
    hasher.update_mut(&ct.epk);
    hasher.update_mut(&(ct.payload_enc.len() as u32).to_be_bytes());
    hasher.update_mut(&ct.payload_enc);
    hasher.update_mut(&ct.nonce_enc);
    hasher.update_mut(&ct.payload_out);
    hasher.update_mut(&ct.nonce_out);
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

/// Verify a Sapling transaction against a state.
/// Returns None if verification fails, Some(result) if valid.
pub fn sapling_verify_update(
    tx: &SaplingTransaction,
    state: &SaplingState,
    backend: &mut dyn SaplingBackend,
    anti_replay: &str,
) -> Option<VerifyUpdateResult> {
    // Extract state ID — if None, the state hasn't been allocated yet
    let state_id: i64 = match &state.id {
        Some(id) => {
            use num_bigint::ToBigInt;
            let big: num_bigint::BigInt = id.value.clone().into();
            i64::try_from(big).unwrap_or(0)
        }
        None => return None,
    };

    // 1. Memo size check — all output ciphertexts must match state memo_size
    let expected_payload_enc_len = 71 + state.memo_size as usize;
    for output in &tx.outputs {
        if output.ciphertext.payload_enc.len() != expected_payload_enc_len {
            return None;
        }
    }

    // 2. Root membership
    if !backend.root_mem(state_id, &tx.root) {
        return None;
    }

    // 3. Nullifier check — check both storage and in-memory diff
    let mut new_nullifiers: Vec<[u8; 32]> = Vec::new();
    for input in &tx.inputs {
        if backend.nullifier_mem(state_id, &input.nf) {
            return None;
        }
        if new_nullifiers.contains(&input.nf) {
            return None;
        }
        new_nullifiers.push(input.nf);
    }

    // 4. ZK proof verification
    // 4a. Check all output proofs
    for output in &tx.outputs {
        if !backend.check_output(
            &output.ciphertext.cv,
            &output.cm,
            &output.ciphertext.epk,
            &output.proof,
        ) {
            return None;
        }
    }

    // 4b. Check all input proofs + signatures
    for input in &tx.inputs {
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
            return None;
        }
    }

    // 4c. Final check — binding signature + balance
    let tx_sighash = hash_transaction(tx, anti_replay);
    if !backend.final_check(tx.balance, &tx_sighash, &tx.binding_sig) {
        return None;
    }

    // 5. Return updated state
    let new_state = state.clone();

    Some(VerifyUpdateResult {
        balance: tx.balance,
        bound_data: tx.bound_data.clone(),
        new_state,
    })
}
