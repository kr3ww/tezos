// SPDX-FileCopyrightText: 2023-2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

use primitive_types::H160;
use rlp::{RlpDecodable, RlpEncodable};
use tezos_crypto_rs::hash::PublicKeySecp256k1;
use tezos_smart_rollup_encoding::public_key::PublicKey;

#[derive(Debug, RlpEncodable, RlpDecodable)]
pub struct TpkeCommittee {
    pub attestation_quorum: u8,
    pub decryption_threshold: u8,
    pub verifying_keys: Vec<TpkeVerifyingKey>,
    pub token_contract: H160,
}

#[derive(Clone, Debug, RlpEncodable, RlpDecodable)]
pub struct TpkeVerifyingKey(pub Vec<u8>);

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
