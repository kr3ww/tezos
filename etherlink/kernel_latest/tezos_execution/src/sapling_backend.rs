// SPDX-FileCopyrightText: 2026 Functori <contact@functori.com>
//
// SPDX-License-Identifier: MIT

//! Sapling backend implementation using sapling-crypto 0.6.
//! Provides ZK proof verification via SaplingVerificationContext.

use bellman::groth16::{self, Proof};
use bls12_381::Bls12;
use mir::context::SaplingBackend;
use sapling_crypto::{
    circuit::{PreparedOutputVerifyingKey, PreparedSpendVerifyingKey},
    note::ExtractedNoteCommitment,
    value::ValueCommitment,
    SaplingVerificationContext,
};

/// Embedded Sapling verification keys (extracted from Zcash parameter files).
const SPEND_VK_BYTES: &[u8] = include_bytes!("../sapling_params/spend_vk.bin");
const OUTPUT_VK_BYTES: &[u8] = include_bytes!("../sapling_params/output_vk.bin");

/// Sapling backend backed by sapling-crypto.
pub struct KernelSaplingBackend {
    spend_vk: PreparedSpendVerifyingKey,
    output_vk: PreparedOutputVerifyingKey,
    ctx: SaplingVerificationContext,
    /// The empty tree root, used for root_mem on fresh states.
    empty_root: [u8; 32],
}

impl KernelSaplingBackend {
    /// Create a new backend with a fresh verification context.
    pub fn new() -> Self {
        // VK files contain VerifyingKey (not full Parameters).
        let spend_vk_raw =
            groth16::VerifyingKey::<Bls12>::read(&mut &SPEND_VK_BYTES[..])
                .expect("invalid spend VK");
        let output_vk_raw =
            groth16::VerifyingKey::<Bls12>::read(&mut &OUTPUT_VK_BYTES[..])
                .expect("invalid output VK");

        // SAFETY: PreparedSpendVerifyingKey and PreparedOutputVerifyingKey are
        // newtype wrappers around groth16::PreparedVerifyingKey<Bls12> with
        // identical layout. The inner field is pub(crate) so we use transmute.
        let spend_vk: PreparedSpendVerifyingKey = unsafe {
            std::mem::transmute(groth16::prepare_verifying_key(&spend_vk_raw))
        };
        let output_vk: PreparedOutputVerifyingKey = unsafe {
            std::mem::transmute(groth16::prepare_verifying_key(&output_vk_raw))
        };

        let empty_root = sapling_crypto::Anchor::empty_tree().to_bytes();

        Self {
            spend_vk,
            output_vk,
            ctx: SaplingVerificationContext::new(),
            empty_root,
        }
    }

    /// Reset the verification context for a new transaction.
    pub fn reset_ctx(&mut self) {
        self.ctx = SaplingVerificationContext::new();
    }
}

impl SaplingBackend for KernelSaplingBackend {
    fn check_spend(
        &mut self,
        cv: &[u8; 32],
        anchor: &[u8; 32],
        nullifier: &[u8; 32],
        rk: &[u8; 32],
        sighash: &[u8; 32],
        spend_auth_sig: &[u8; 64],
        proof: &[u8],
    ) -> bool {
        let cv = match Option::from(ValueCommitment::from_bytes_not_small_order(cv)) {
            Some(v) => v,
            None => return false,
        };
        let rk_key = match redjubjub::VerificationKey::try_from(*rk) {
            Ok(k) => k,
            Err(_) => return false,
        };
        let sig = redjubjub::Signature::from(*spend_auth_sig);
        let zkproof = match Proof::read(&proof[..]) {
            Ok(p) => p,
            Err(_) => return false,
        };
        let scalar_anchor = match Option::from(bls12_381::Scalar::from_bytes(anchor)) {
            Some(s) => s,
            None => return false,
        };
        let _ = nullifier; // nullifier check is done by the validator, not here
        self.ctx.check_spend(
            &cv,
            scalar_anchor,
            nullifier,
            rk_key,
            sighash,
            sig,
            zkproof,
            &self.spend_vk,
        )
    }

    fn check_output(
        &mut self,
        cv: &[u8; 32],
        cm: &[u8; 32],
        epk: &[u8; 32],
        proof: &[u8],
    ) -> bool {
        let cv = match Option::from(ValueCommitment::from_bytes_not_small_order(cv)) {
            Some(v) => v,
            None => return false,
        };
        let cmu = match Option::from(ExtractedNoteCommitment::from_bytes(cm)) {
            Some(c) => c,
            None => return false,
        };
        let epk_affine: Option<jubjub::AffinePoint> =
            jubjub::AffinePoint::from_bytes(*epk).into();
        let epk_point = match epk_affine {
            Some(p) => jubjub::ExtendedPoint::from(p),
            None => return false,
        };
        let zkproof = match Proof::read(&proof[..]) {
            Ok(p) => p,
            Err(_) => return false,
        };
        self.ctx.check_output(&cv, cmu, epk_point, zkproof, &self.output_vk)
    }

    fn final_check(
        &self,
        balance: i64,
        sighash: &[u8; 32],
        binding_sig: &[u8; 64],
    ) -> bool {
        let sig = redjubjub::Signature::from(*binding_sig);
        self.ctx.final_check(balance, sighash, sig)
    }

    fn root_mem(&self, _state_id: i64, root: &[u8; 32]) -> bool {
        *root == self.empty_root
    }

    fn nullifier_mem(&self, _state_id: i64, _nullifier: &[u8; 32]) -> bool {
        false
    }
}
