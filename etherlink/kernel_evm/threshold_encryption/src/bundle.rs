// SPDX-FileCopyrightText: 2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

use libsecp256k1::{recover, Message, PublicKey};
use primitive_types::H256;
use rlp::{RlpDecodable, RlpEncodable};
use tezos_ethereum::{
    tx_common::SigError,
    tx_signature::{TxSigError, TxSignature},
};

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
    pub fn message(&self) -> Message {
        let to_sign = Self {
            signature: None,
            ..self.clone()
        };
        Message::parse(&to_sign.hash().0)
    }

    pub fn sign(&self, string_sk: String) -> Result<Self, SigError> {
        let signature = TxSignature::sign(&self.message(), string_sk)?;
        Ok(Self {
            signature: Some(signature),
            ..self.clone()
        })
    }

    pub fn verify_recover(&self) -> Result<PublicKey, SigError> {
        let (signature, recovery_id) = self
            .signature
            .as_ref()
            .ok_or(SigError::UnsignedTransactionError)?
            .signature()?;
        let message = self.message();
        let public_key = recover(&message, &signature, &recovery_id)
            .map_err(TxSigError::ECDSAError)?;
        Ok(public_key)
    }

    pub fn to_bytes(&self) -> Vec<u8> {
        rlp::encode(self).to_vec()
    }

    pub fn hash(&self) -> H256 {
        keccak256(&self.to_bytes())
    }
}
