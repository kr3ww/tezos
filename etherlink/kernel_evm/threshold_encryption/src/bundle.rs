// SPDX-FileCopyrightText: 2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

use libsecp256k1::Message;
use primitive_types::H256;
use rlp::{RlpDecodable, RlpEncodable};
use tezos_ethereum::{tx_common::SigError, tx_signature::TxSignature};

use crate::crypto::keccak256;

#[derive(Debug, PartialEq, Clone, RlpEncodable, RlpDecodable)]
pub struct TpkeBundle {
    pub encrypted_tx: Vec<u8>,
    pub encrypted_key: TpkeCiphertext,
    pub tx_hash: H256,
    pub key_hash: H256,
    pub signature: Option<TxSignature>,
}

#[derive(Debug, PartialEq, Clone, RlpEncodable, RlpDecodable)]
pub struct TpkeCiphertext {
    /// U: G1, compressed form
    pub u: Vec<u8>,
    /// V: encrypted payload
    pub v: Vec<u8>,
    /// W: G2, compressed form
    pub w: Vec<u8>,
}

// TODO: feature enabled? this is not used in the kernel
impl TpkeBundle {
    pub fn sign(&self, string_sk: String) -> Result<Self, SigError> {
        let to_sign = Self {
            signature: None,
            ..self.clone()
        };

        let msg = Message::parse(&to_sign.hash().0);
        let signature = TxSignature::sign(&msg, string_sk)?;

        Ok(Self {
            signature: Some(signature),
            ..self.clone()
        })
    }

    pub fn hash(&self) -> H256 {
        keccak256(rlp::encode(self).to_vec().as_slice())
    }
}
