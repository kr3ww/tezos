// SPDX-FileCopyrightText: 2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

//! Threshold encryption error type.

use primitive_types::H256;
use tezos_ethereum::transaction::TransactionType;

use crate::helpers::Bytes32;

#[derive(Debug, thiserror::Error)]
pub enum ThresholdEncryptionError {
    #[error("Ciphertext is invalid: {0}")]
    CiphertextInvalid(&'static str),
    #[error("Decryption share is invalid: {0}")]
    DecryptionShareInvalid(&'static str),
    #[error("Decrypted transaction hash {actual} does not match the expected one {expected}")]
    TransactionHashMismatch { expected: H256, actual: H256 },
    #[error(
        "Decrypted key hash {actual} does not match the expected one {expected} (tx {tx_hash})"
    )]
    KeyHashMismatch {
        expected: H256,
        actual: H256,
        tx_hash: H256,
    },
    #[error(
        "Failed to encrypt transaction: ChaCha cipher has reached the end of a keystream: {0:?})"
    )]
    TransactionEncryptionFailed(Bytes32),
}

/// Errors that can be obtained when converting a [tezos_etherum::transaction::TransactionCommon]
/// into a [TransactionPayload]
#[derive(PartialEq, Debug, thiserror::Error)]
pub enum EncryptedPayloadError {
    /// Ethereum transaction to be converted in a [EncryptedPayload] is not a bundled transaction
    #[error("Not a bundled transaction: {0:?}")]
    WrongTransactionType(TransactionType),

    /// Ethereum transaction to be converted in a [EncryptedPayload] has no bundle field set
    #[error("Bundle field is not set")]
    BundleFieldNotSet,

    /// Bundle field of an Ethereum transaction is not correctly encoded
    #[error("Bundle field is not correctly encoded")]
    BundleFieldDecodingError(rlp::DecoderError),

    ///Calldata length is not a multiple of 32 bytes
    #[error("Transaction calldata is {0} which is not a multiple of 32 bytes")]
    UnexpectedCalldataLength(usize),
}

impl From<rlp::DecoderError> for EncryptedPayloadError {
    fn from(value: rlp::DecoderError) -> Self {
        EncryptedPayloadError::BundleFieldDecodingError(value)
    }
}
