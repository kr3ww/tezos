// SPDX-FileCopyrightText: 2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

//! Encrypted transaction.

use primitive_types::H256;
use rlp::{Decodable, Encodable, RlpDecodable, RlpEncodable};

use crate::{
    error::ThresholdEncryptionError,
    helpers::{chacha20_apply, keccak_256, Bytes32},
};

#[derive(Debug, Clone, PartialEq, Eq, RlpEncodable, RlpDecodable)]
/// Payload transaction encrypted with symmetric (ChaCha) cipher
pub struct EncryptedTransaction(pub Vec<u8>);

impl EncryptedTransaction {
    /// Encrypt transaction bytes using symmetric (ChaCha) key.
    /// Returns the transaction with the original (unencrypted) transaction hash.
    pub fn encrypt_with_key(
        tx_bytes: &[u8],
        key: &Bytes32,
    ) -> Result<(Self, H256), ThresholdEncryptionError> {
        let tx_hash = keccak_256(tx_bytes);
        let encrypted_tx = chacha20_apply(tx_bytes, key)
            .map_err(|_| ThresholdEncryptionError::TransactionEncryptionFailed(tx_hash.into()))?;
        Ok((Self(encrypted_tx), tx_hash.into()))
    }

    /// Decrypt transaction bytes using symmetric (ChaCha) key.
    ///
    /// Will fail if the result does not match the known tx hash.
    pub fn decrypt_checked(
        &self,
        key: &Bytes32,
        expected_tx_hash: &H256,
    ) -> Result<Vec<u8>, ThresholdEncryptionError> {
        let tx_bytes = chacha20_apply(&self.0, key)
            .map_err(|_| ThresholdEncryptionError::TransactionEncryptionFailed(*key))?;
        let tx_hash: H256 = keccak_256(&tx_bytes).into();
        if tx_hash != *expected_tx_hash {
            return Err(ThresholdEncryptionError::TransactionHashMismatch {
                actual: tx_hash,
                expected: *expected_tx_hash,
            });
        }
        Ok(tx_bytes)
    }
}

#[cfg(test)]
mod tests {
    use std::io::Read;

    use rlp::Encodable;

    use super::EncryptedTransaction;

    #[test]
    fn test_decrypt_tx() {
        let key = [2u8; 32];
        let tx_bytes = [1u8; 128];
        let (encrypted_tx, tx_hash) =
            EncryptedTransaction::encrypt_with_key(&tx_bytes, &key).unwrap();
        let res = encrypted_tx.decrypt_checked(&key, &tx_hash).unwrap();
        assert_eq!(tx_bytes.to_vec(), res);
    }

    #[test]
    fn test_encrypted_tx_codec() {
        let key = [2u8; 32];
        let tx_bytes = [1u8; 128];
        let (encrypted_tx, _tx_hash) =
            EncryptedTransaction::encrypt_with_key(&tx_bytes, &key).unwrap();
        let encoded: Vec<u8> = encrypted_tx.rlp_bytes().into();
        let decoded = rlp::decode::<EncryptedTransaction>(&encoded).unwrap();
        assert_eq!(encrypted_tx, decoded);
    }
}
