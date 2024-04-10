// SPDX-FileCopyrightText: 2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

#[derive(Debug, thiserror::Error)]
pub enum Error {
    #[error("Failed to decompress EC point (wrong subgroup or not on the curve)")]
    PointDecompression,
    #[error("Failed to deserialize EC point (wrong size or data)")]
    PointDeserialization,
    #[error("Ciphertext is invalid: {0}")]
    CipertextInvalid(&'static str),
    #[error("Decryption share is invalid: {0}")]
    DecryptionShareInvalid(&'static str),
    #[error("Signature is invalid: {0}")]
    SignatureInvalid(String),
    #[error("Decrypted transaction hash does not match the expected one")]
    TransactionHashMismatch,
    #[error("Decrypted key hash does not match the expected one")]
    KeyHashMismatch,
    #[error("Failed to apply ChaCha cipher")]
    ChaChaLoopError,
    #[error("Multiplicative inverse does not exist")]
    MultInverseNonExistent,
}
