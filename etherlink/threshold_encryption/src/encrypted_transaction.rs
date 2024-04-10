// SPDX-FileCopyrightText: 2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

use libsecp256k1::{Message, RecoveryId};
use rlp::{DecoderError, Encodable, RlpDecodable, RlpEncodable, RlpStream};

use crate::{
    ciphertext::Ciphertext,
    error::Error,
    helpers::{keccak_256, Bytes32},
};

/// EIP-2718
pub const ENCRYPTED_TX_TYPE: u8 = 0x7e;
pub const SIGNATURE_SIZE: usize = 1 + libsecp256k1::util::SIGNATURE_SIZE;

#[derive(Debug, Clone, RlpEncodable, RlpDecodable)]
pub struct EncryptedTransaction {
    ciphertext: Ciphertext,
    signature: Vec<u8>,
}

impl EncryptedTransaction {
    pub fn create_signed(ciphertext: Ciphertext, signing_key: &libsecp256k1::SecretKey) -> Self {
        let message = Message::parse(&ciphertext.hash());
        let (rs, v) = libsecp256k1::sign(&message, signing_key);
        let mut signature = rs.serialize().to_vec();
        signature.insert(0, v.into());
        Self {
            ciphertext,
            signature,
        }
    }

    pub fn verify_recover(&self) -> Result<libsecp256k1::PublicKey, Error> {
        if self.signature.len() != SIGNATURE_SIZE {
            return Err(Error::SignatureInvalid(format!(
                "Unexpected signature length"
            )));
        }
        let message = Message::parse(&self.ciphertext.hash());
        let recovery_id = RecoveryId::parse(self.signature[0])
            .map_err(|e| Error::SignatureInvalid(e.to_string()))?;
        let signature = libsecp256k1::Signature::parse_standard_slice(&self.signature[1..])
            .map_err(|e| Error::SignatureInvalid(e.to_string()))?;

        libsecp256k1::recover(&message, &signature, &recovery_id)
            .map_err(|e| Error::SignatureInvalid(e.to_string()))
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

    pub fn from_hex(e: String) -> Result<EncryptedTransaction, DecoderError> {
        let tx = hex::decode(e).or(Err(DecoderError::Custom("Couldn't parse hex value")))?;
        Self::from_bytes(&tx)
    }

    pub fn to_bytes(&self) -> Vec<u8> {
        let mut stream = RlpStream::new();
        stream.append_raw(&[ENCRYPTED_TX_TYPE], 1);
        self.rlp_append(&mut stream);
        stream.out().to_vec()
    }

    pub fn to_hex(&self) -> String {
        hex::encode(self.to_bytes())
    }
}
