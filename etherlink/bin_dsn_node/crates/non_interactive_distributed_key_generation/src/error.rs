// SPDX-License-Identifier: INTERNET COMPUTER COMMUNITY SOURCE LICENSE v1.0

//! DISCLAIMER:
//!
//! Non-interactive DKG, whose implementation is the intellectual property of the DFINITY Foundation,
//! is distributed under the terms of the IC-1.0 license. You are not receiving the original Internet
//! Computer software. This is a derivative work of the code found under the
//! `https://github.com/dfinity/ic/blob/master/rs/crypto/internal/crypto_service_provider/src/threshold/ni_dkg/mod.rs`
//! directory.
//!
//! Please note:
//! - Modifications to the original software have been made.
//! - These modifications were implemented on April 29th, 2024.
//!
//! Refer to the IC-1.0 license for comprehensive details regarding your rights and obligations.
//!
//! END OF DISCLAIMER.

#[derive(Debug, thiserror::Error)]
pub enum ThresholdEncryptionError {
    #[error("G2 element deserialization failure")]
    G2DeserializationFailure,
    #[error("The public key is not on the curve")]
    PublicKeyNotOnCurve,
    #[error("Scalar element deserialization failure")]
    ScalarDeserializationError,
}
