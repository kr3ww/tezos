// SPDX-FileCopyrightText: 2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

//! Encrypted transaction type.
//!
//!

use rlp::{DecoderError, Encodable, RlpDecodable, RlpEncodable, RlpStream};

use crate::{
    ciphertext::Ciphertext,
    error::ThresholdEncryptionError,
    helpers::{keccak_256, Bytes32},
    signature::Signature,
};

/// EIP-2718 encrypted transaction type
pub const ENCRYPTED_TX_TYPE: u8 = 0x7e;

#[derive(Debug, Clone, RlpEncodable, RlpDecodable)]
pub struct EncryptedTransaction {
    ciphertext: Ciphertext,
    signature: Signature,
}

impl EncryptedTransaction {
    pub fn create_signed(ciphertext: Ciphertext, signing_key: &libsecp256k1::SecretKey) -> Self {
        Self {
            signature: Signature::create(&ciphertext.hash(), signing_key),
            ciphertext,
        }
    }

    pub fn verify_recover(&self) -> Result<libsecp256k1::PublicKey, ThresholdEncryptionError> {
        self.signature
            .verify_recover(&self.ciphertext.hash())
            .map_err(ThresholdEncryptionError::SignatureInvalid)
    }

    pub fn hash(&self) -> Bytes32 {
        keccak_256(&self.to_bytes())
    }

    pub fn from_bytes(bytes: &[u8]) -> Result<EncryptedTransaction, DecoderError> {
        let tx_type = *bytes.first().ok_or(DecoderError::Custom("Empty bytes"))?;
        if tx_type == ENCRYPTED_TX_TYPE {
            rlp::decode(&bytes[1..])
        } else {
            Err(DecoderError::Custom("Unexpected transaction type"))
        }
    }

    pub fn to_bytes(&self) -> Vec<u8> {
        let mut stream = RlpStream::new();
        stream.append_raw(&[ENCRYPTED_TX_TYPE], 1);
        self.rlp_append(&mut stream);
        stream.out().to_vec()
    }

    pub fn from_hex(e: String) -> Result<EncryptedTransaction, DecoderError> {
        let tx = hex::decode(e).or(Err(DecoderError::Custom("Couldn't parse hex value")))?;
        Self::from_bytes(&tx)
    }

    pub fn to_hex(&self) -> String {
        hex::encode(self.to_bytes())
    }
}
