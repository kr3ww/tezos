// SPDX-FileCopyrightText: 2023-2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

use rlp::{RlpDecodable, RlpEncodable};
use tezos_crypto_rs::hash::PublicKeySecp256k1;
use tezos_smart_rollup_encoding::public_key::PublicKey;

#[derive(Debug, RlpEncodable, RlpDecodable)]
pub struct TpkeCommittee {
    pub attestation_quorum: u8,
    pub decryption_threshold: u8,
    pub verifying_keys: Vec<TpkeVerifyingKey>,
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

    pub fn num_dsh_combinations(&self) -> u64 {
        let n = self.verifying_keys.len() as u64;
        let k = self.decryption_threshold as u64;
        debug_assert!(k < n);
        (1..n).product::<u64>() / ((1..k).product::<u64>() * (1..n - k).product::<u64>())
    }

    pub fn size(&self) -> usize {
        self.verifying_keys.len()
    }

    pub fn threshold(&self) -> usize {
        self.decryption_threshold as usize
    }
}
