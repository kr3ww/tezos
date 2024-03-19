// SPDX-FileCopyrightText: 2023-2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

use chacha20::cipher::errors::LoopError;
use primitive_types::H256;
use rlp::DecoderError;
use tezos_crypto_rs::{blake2b::Blake2bError, CryptoError};
use tezos_smart_rollup_host::{path::PathError, runtime::RuntimeError};

#[derive(Debug, thiserror::Error)]
pub enum TpkeError {
    #[error(transparent)]
    Runtime(#[from] RuntimeError),
    #[error(transparent)]
    RlpDecode(#[from] DecoderError),
    #[error(transparent)]
    StorePath(#[from] PathError),
    #[error(transparent)]
    Blake2b(#[from] Blake2bError),
    #[error("No decryption shares provided for the payload {0}")]
    NoSymKeyShares(H256),
    #[error("Failed to decode calldata: {0}")]
    AbiDecode(&'static str),
    #[error("Invalid encrypted key length: {0}")]
    InvalidEncryptedSymKeyLen(usize),
    #[error("Failed to decode bundled (inner) tx: {0}")]
    BundledTransactionDecode(#[source] DecoderError),
    #[error("Failed to decrypt bundled (inner) tx: {0}")]
    BundledTransactionDecrypt(LoopError),
    #[error("Failed to decode decryption shares: {0}")]
    DecryptionSharesDecode(#[source] DecoderError),
    #[error("Invalid pre-combined key length: {0}")]
    InvalidPreCombinedKeyLen(usize),
    #[error("No pre-combined key provided for bundle: {0}")]
    NoPreCombinedKey(H256),
    #[error("Key holders committee is not initialized for epoch {0}")]
    CommitteeNotInitialized(u32),
    #[error("Failed to decode committee: {0}")]
    CommitteeDecode(#[source] DecoderError),
    #[error("Invalid signature: {0}")]
    InvalidSignature(#[source] CryptoError),
    #[error("Invalid key holder #{0} signature")]
    InvalidKeyHolderSignature(u8),
    #[error("Missing key holder #{0} verifying key")]
    KeyHolderIndexOutOfBounds(u8),
    #[error("Quorum not met: {0} attestations provided")]
    QuorumNotMet(usize),
}

impl TpkeError {
    pub fn is_bundler_fault(&self) -> bool {
        matches!(
            self,
            Self::AbiDecode(_)
                | Self::InvalidEncryptedSymKeyLen(_)
                | Self::BundledTransactionDecode(_)
                | Self::BundledTransactionDecrypt(_)
        )
    }

    pub fn is_sequencer_fault(&self) -> bool {
        matches!(
            self,
            Self::NoSymKeyShares(_)
                | Self::NoPreCombinedKey(_)
                | Self::InvalidPreCombinedKeyLen(_)
        )
    }
}
