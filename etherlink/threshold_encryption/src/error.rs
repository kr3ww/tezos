// SPDX-FileCopyrightText: 2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

//! Threshold encryption error type.

#[derive(Debug, thiserror::Error)]
pub enum ThresholdEncryptionError {
    #[error("Ciphertext is invalid: {0}")]
    CipertextInvalid(&'static str),
    #[error("Decryption share is invalid: {0}")]
    DecryptionShareInvalid(&'static str),
    #[error("Signature is invalid: {0}")]
    SignatureInvalid(libsecp256k1::Error),
    #[error("Decrypted transaction hash does not match the expected one")]
    TransactionHashMismatch,
    #[error("Decrypted key hash does not match the expected one")]
    KeyHashMismatch,
    #[error("Failed to encrypt transaction: ChaCha cipher has reached the end of a keystream")]
    TransactionEncryptionFailed,
    #[error("Failed to interpolate: multiplicative inverse does not exist")]
    InterpolationError,
    #[error("Not enough attestations")]
    QuorumNotMet,
    #[error("Unknown signing authority")]
    AuthorityUnknown,
    #[error("Same authority attested twice")]
    AuthorityDoubleAttested,
}
