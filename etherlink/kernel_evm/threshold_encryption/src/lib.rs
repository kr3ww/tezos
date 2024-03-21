// SPDX-FileCopyrightText: 2023-2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

pub mod bundle;
pub mod crypto;
pub mod error;
pub mod header;
pub mod store;

use blsttc::G1Affine;
use crypto::g1_parse_compressed;
use primitive_types::H256;
use rlp::{RlpDecodable, RlpEncodable};
use tezos_crypto_rs::hash::PublicKeySecp256k1;
use tezos_smart_rollup_encoding::public_key::PublicKey;

#[derive(Debug, PartialEq, Clone, RlpEncodable, RlpDecodable)]
pub struct TpkeBundle {
    pub encrypted_tx: Vec<u8>,
    pub encrypted_key: TpkeCiphertext,
    pub tx_hash: H256,
    pub key_hash: H256,
    pub signature: Vec<u8>,
}

/// Ciphertext (U, V, W)
#[derive(Debug, PartialEq, Clone, RlpEncodable, RlpDecodable)]
pub struct TpkeCiphertext {
    /// U: G1, compressed form
    pub u: Vec<u8>,
    /// V: encrypted payload
    pub v: Vec<u8>,
    /// W: G2, compressed form
    pub w: Vec<u8>,
}

#[derive(Debug, RlpEncodable, RlpDecodable)]
pub struct TpkeCommittee {
    pub attestation_quorum: u8,
    pub decryption_threshold: u8,
    pub verifying_keys: Vec<TpkeVerifyingKey>,
}

#[derive(Clone, Debug, RlpEncodable, RlpDecodable)]
pub struct TpkeVerifyingKey(pub Vec<u8>);

#[derive(Debug, RlpDecodable, RlpEncodable)]
pub struct TpkeDecryptionShare {
    pub key_holder_id: u8,
    pub decryption_share: Vec<u8>,
}

#[derive(Debug, RlpDecodable, RlpEncodable)]
pub struct TpkeDecryptionShares(pub Vec<TpkeDecryptionShare>);

impl Into<PublicKey> for TpkeVerifyingKey {
    fn into(self) -> PublicKey {
        PublicKey::Secp256k1(PublicKeySecp256k1(self.0))
    }
}

impl TpkeCommittee {
    pub fn public_keys(&self) -> Vec<PublicKey> {
        self.verifying_keys
            .iter()
            .cloned()
            .map(Into::into)
            .collect()
    }
}

impl TpkeDecryptionShares {
    pub fn with_capacity(capacity: usize) -> Self {
        Self(Vec::with_capacity(capacity))
    }

    pub fn push(&mut self, key_holder_id: u8, decryption_share: Vec<u8>) {
        self.0.push(TpkeDecryptionShare {
            key_holder_id,
            decryption_share,
        })
    }

    pub fn parse(&self) -> Vec<(u8, G1Affine)> {
        let mut res = Vec::with_capacity(self.0.len());
        for dsh in self.0.iter() {
            if let Some(g1) = g1_parse_compressed(&dsh.decryption_share) {
                res.push((dsh.key_holder_id, g1))
            }
        }
        res
    }
}
