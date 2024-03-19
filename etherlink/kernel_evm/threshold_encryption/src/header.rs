// SPDX-FileCopyrightText: 2023-2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

//! TPKE related structures.
//!
//! When kernel receives a blueprint it has to verify that:
//!     1. The payload (set of transactions) is the same as the one
//!        sequencer sent to the key holders;
//!     2. The decryption shares were actually provided by the key holders;
//!     3. Key holders have attested this payload and their decryption shares;
//!     4. There are enough attestations to proceed.
//!
//! In order to do that it has to verify a bunch of signatures,
//! which means that the according public keys have to be available.
//!
//! Once the verification is done (and successful) kernel has to write
//! the key shares and pre-combined keys to the storage so that the
//! TPKE precompile can later use them for decryption.

use std::collections::{BTreeMap, HashMap};

use primitive_types::H256;
use rlp::{DecoderError, RlpDecodable, RlpEncodable};
use sha3::{Digest, Keccak256};
use tezos_crypto_rs::{hash::Signature, PublicKeySignatureVerifier};
use tezos_ethereum::rlp_helpers;
use tezos_smart_rollup_encoding::public_key::PublicKey;
use tezos_smart_rollup_host::runtime::Runtime;

use crate::{
    error::TpkeError,
    store::{save_decryption_shares, save_pre_combined_key},
    TpkeDecryptionShares,
};

/// TPKE header is part of the extended blueprint that is
/// submitted to the inbox by the sequencer.
#[derive(Debug, RlpEncodable, RlpDecodable)]
pub struct TpkeHeader {
    /// Aggregated and validated (!) responses from key holders.
    pub attestations: Vec<TpkeAttestation>,
    /// Sequencer tries to combine/decrypt key shares in advance,
    /// for every encrypted bundle found in the blueprint.
    /// Expected 32-bytes ChaCha keys.
    pub pre_combined_keys: BundleAddressedMap,
}

#[derive(Debug, RlpEncodable, RlpDecodable)]
pub struct TpkeAttestation {
    /// Key holder ID (index as per DKG setup).
    pub key_holder_id: u8,
    /// Key holder provides decryption shares for all encrypted
    /// bundles found in the blueprint (except for invalid ones).
    /// Expected 48-bytes compressed G1 points.
    pub decryption_shares: BundleAddressedMap,
    /// Key holder's signature (attestation) that binds together:
    /// - List of transactions (payload)
    /// - Previous payload hash (payload)
    /// - Own decryption shares (share)
    pub signature: Vec<u8>,
}

#[derive(Debug)]
pub struct BundleAddressedMap(pub BTreeMap<H256, Vec<u8>>);

impl rlp::Encodable for BundleAddressedMap {
    fn rlp_append(&self, stream: &mut rlp::RlpStream) {
        stream.begin_list(self.0.len());
        for (bundle_hash, value) in self.0.iter() {
            stream.begin_list(2);
            rlp_helpers::append_h256(stream, *bundle_hash);
            stream.append_list(value);
        }
    }
}

impl rlp::Decodable for BundleAddressedMap {
    fn decode(decoder: &rlp::Rlp) -> Result<Self, rlp::DecoderError> {
        if !decoder.is_list() {
            return Err(DecoderError::RlpExpectedToBeList);
        }

        let mut inner = BTreeMap::new();
        for item_decoder in decoder.iter() {
            if !item_decoder.is_list() {
                return Err(DecoderError::RlpExpectedToBeList);
            }
            if !item_decoder.item_count()? != 2 {
                return Err(DecoderError::RlpIncorrectListLen);
            }

            let mut it = item_decoder.iter();

            let bundle_hash = rlp_helpers::decode_field_h256(
                &rlp_helpers::next(&mut it)?,
                "bundle hash",
            )?;
            let value = rlp_helpers::decode_list(&rlp_helpers::next(&mut it)?, "value")?;
            inner.insert(bundle_hash, value);
        }

        Ok(BundleAddressedMap(inner))
    }
}

impl TpkeAttestation {
    /// Verify TPKE share given the blueprint payload hash and
    /// according public key.
    ///
    /// Expected payload hash is SHA256 instance, consequently applied
    /// to every transaction in the blueprint, and finally to the previous
    /// payload hash.
    pub fn verify(
        &self,
        payload_hash: &[u8],
        public_key: &PublicKey,
    ) -> Result<(), TpkeError> {
        let mut hasher = Keccak256::new();
        hasher.update(payload_hash);

        for (bundle_hash, decryption_share) in self.decryption_shares.0.iter() {
            hasher.update(bundle_hash);
            hasher.update(decryption_share);
        }

        let msg = hasher.finalize();
        let sig = Signature::try_from(self.signature.as_slice())
            .map_err(|_| TpkeError::InvalidKeyHolderSignature(self.key_holder_id))?;

        if !public_key
            .verify_signature(&sig, &msg)
            .map_err(TpkeError::InvalidSignature)?
        {
            return Err(TpkeError::InvalidKeyHolderSignature(self.key_holder_id));
        }

        Ok(())
    }
}

impl TpkeHeader {
    /// Verify TPKE header given the blueprint payload hash,
    /// sequencer public key and TE committee.
    ///
    /// Expected payload hash is SHA256 instance, consequently applied
    /// to every transaction in the blueprint, and finally to the previous
    /// payload hash.
    pub fn verify(
        &self,
        payload_hash: &[u8],
        public_keys: &[PublicKey],
        quorum: usize,
    ) -> Result<(), TpkeError> {
        if self.attestations.len() < quorum {
            return Err(TpkeError::QuorumNotMet(self.attestations.len()));
        }

        for attestation in self.attestations.iter() {
            let public_key = public_keys
                .get(attestation.key_holder_id as usize)
                .ok_or_else(|| {
                    TpkeError::KeyHolderIndexOutOfBounds(attestation.key_holder_id)
                })?;
            attestation.verify(payload_hash, public_key)?;
        }

        Ok(())
    }

    /// Write decryption shares and pre-combined keys to the TPKE store.
    ///
    /// Once the respective blueprint is applied, the data can be overwritten.
    pub fn store(&self, host: &mut impl Runtime) -> Result<(), TpkeError> {
        let mut decryption_shares: HashMap<&H256, TpkeDecryptionShares> = HashMap::new();

        for attestation in self.attestations.iter() {
            for (bundle_hash, share) in attestation.decryption_shares.0.iter() {
                if !decryption_shares.contains_key(bundle_hash) {
                    decryption_shares.insert(
                        bundle_hash,
                        TpkeDecryptionShares::with_capacity(self.attestations.len()),
                    );
                }

                decryption_shares
                    .get_mut(bundle_hash)
                    .unwrap()
                    .push(attestation.key_holder_id, share.clone());
            }
        }

        for (bundle_hash, shares) in decryption_shares.into_iter() {
            save_decryption_shares(host, bundle_hash, shares)?;
        }

        for (bundle_hash, key) in self.pre_combined_keys.0.iter() {
            save_pre_combined_key(host, bundle_hash, key)?;
        }

        Ok(())
    }
}
