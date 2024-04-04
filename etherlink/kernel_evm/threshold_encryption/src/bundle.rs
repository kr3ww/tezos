// SPDX-FileCopyrightText: 2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

use libsecp256k1::{recover, Message, PublicKey};
use primitive_types::H256;
use rlp::{Decodable, DecoderError, Encodable, RlpDecodable, RlpEncodable};
use tezos_ethereum::{
    rlp_helpers::{self, next},
    tx_common::SigError,
    tx_signature::{rlp_append_opt, rlp_decode_opt, TxSigError, TxSignature},
};

use crate::crypto::keccak256;

pub const TPKE_BUNDLE_TAG: u32 = 0;

#[derive(Debug, PartialEq, Clone)]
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

impl TryFrom<&[u8]> for TpkeBundle {
    type Error = DecoderError;

    fn try_from(value: &[u8]) -> Result<Self, Self::Error> {
        rlp::decode(value)
    }
}

impl Encodable for TpkeBundle {
    fn rlp_append(&self, stream: &mut rlp::RlpStream) {
        stream.begin_list(8);
        stream.append(&TPKE_BUNDLE_TAG);
        rlp_helpers::append_vec(stream, &self.encrypted_tx);
        stream.append(&self.encrypted_key);
        stream.append(&self.tx_hash);
        stream.append(&self.key_hash);
        rlp_append_opt(&self.signature, stream);
    }
}

impl Decodable for TpkeBundle {
    fn decode(decoder: &rlp::Rlp) -> Result<Self, DecoderError> {
        if !decoder.is_list() {
            return Err(DecoderError::RlpExpectedToBeList);
        }
        if decoder.item_count()? != 8 {
            return Err(DecoderError::RlpIncorrectListLen);
        }

        let mut it = decoder.iter();
        let tag: u32 = rlp_helpers::decode_field(&next(&mut it)?, "tag")?;
        if tag != TPKE_BUNDLE_TAG {
            return Err(DecoderError::Custom("Not an encrypted bundle"));
        }

        let encrypted_tx = rlp_helpers::decode_field(&next(&mut it)?, "encrypted_tx")?;
        let encrypted_key = rlp_helpers::decode_field(&next(&mut it)?, "encrypted_key")?;
        let tx_hash = rlp_helpers::decode_h256(&next(&mut it)?)?;
        let key_hash = rlp_helpers::decode_h256(&next(&mut it)?)?;
        let signature = rlp_decode_opt(&mut it)?;
        Ok(Self {
            encrypted_tx,
            encrypted_key,
            tx_hash,
            key_hash,
            signature,
        })
    }
}

#[cfg(test)]
mod tests {
    use crate::test_utils::{bundle_transaction, dummy_transaction, keygen};

    use super::TpkeBundle;

    #[test]
    fn test_bundle_codec() {
        let (_, sks) = keygen(4, 5, 7);
        let mpk = sks.public_keys().public_key();
        let tx = dummy_transaction();
        let chacha_key = [2u8; 32];
        let (bundle, _) = bundle_transaction(tx.clone(), &mpk, &chacha_key, false);

        let serialized = bundle.to_bytes();
        let deserialized = TpkeBundle::try_from(serialized.as_slice()).unwrap();
        assert_eq!(bundle, deserialized);
    }
}
