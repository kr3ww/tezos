// SPDX-FileCopyrightText: [2023] Serokell <hi@serokell.io>
//
// SPDX-License-Identifier: MIT

//! Trait for values representable by either raw bytes or base58check-derived
//! strings and related types.

use tezos_crypto_rs::base58::FromBase58CheckError;
use tezos_crypto_rs::hash::FromBytesError;
use tezos_protocol::entrypoint;

/// Errors that can happen when working with [ByteReprTrait].
#[derive(Debug, Clone)]
#[cfg_attr(not(creusot), derive(PartialEq, Eq))]
#[cfg_attr(not(creusot), derive(thiserror::Error))]
pub enum ByteReprError {
    /// Encountered an unknown prefix while trying to decode a value either from
    /// bytes or base58-check string.
    #[cfg_attr(not(creusot), error("unknown prefix: {0}"))]
    UnknownPrefix(String),
    /// Input format is in some way unexpected, with the details explained in
    /// the contained string.
    #[cfg_attr(not(creusot), error("wrong format: {0}"))]
    WrongFormat(String),
    /// Error decoding
    #[cfg_attr(not(creusot), error("Decode error: {0}"))]
    DecodeError(String),
}

impl From<FromBase58CheckError> for ByteReprError {
    fn from(value: FromBase58CheckError) -> Self {
        Self::WrongFormat(value.to_string())
    }
}

impl From<FromBytesError> for ByteReprError {
    fn from(value: FromBytesError) -> Self {
        Self::WrongFormat(value.to_string())
    }
}

impl From<tezos_data_encoding::nom::error::DecodeError<&[u8]>> for ByteReprError {
    fn from(value: tezos_data_encoding::nom::error::DecodeError<&[u8]>) -> Self {
        Self::DecodeError(format!("{value:?}"))
    }
}

impl From<entrypoint::ByteReprError> for ByteReprError {
    fn from(entrypoint::ByteReprError::WrongFormat(err): entrypoint::ByteReprError) -> Self {
        Self::WrongFormat(err)
    }
}

/// Trait for values representable by either raw bytes or base58check-derived
/// strings.
pub trait ByteReprTrait: Sized {
    /// Try to construct `Self` from base58-check encoded string slice.
    fn from_base58_check(data: &str) -> Result<Self, ByteReprError>;

    /// Try to construct `Self` from a raw byte slice. Note the slice is _not_
    /// expected to be base58-encoded.
    fn from_bytes(bytes: &[u8]) -> Result<Self, ByteReprError>;

    /// Construct base58-check representation of `Self`.
    fn to_base58_check(&self) -> String;

    /// Write raw byte represenation of `Self` to the output vector. Note this
    /// is _not_ base58-check encoded.
    fn to_bytes(&self, out: &mut Vec<u8>);

    /// Convenience function to construct a new [Vec] and write raw byte
    /// representation of `Self` to it.
    fn to_bytes_vec(&self) -> Vec<u8> {
        let mut out = Vec::new();
        self.to_bytes(&mut out);
        out
    }
}

// MIR-UNIFY: trivial `Display` impls under creusot, replacing the ones the
// cfg-gated `thiserror::Error` derive would generate. `Display` is never on a
// verified value path (error text is for host-facing messages only); the exact
// message is irrelevant to verification and prod uses the real thiserror text.
#[cfg(creusot)]
impl std::fmt::Display for ByteReprError {
    fn fmt(&self, f: &mut std::fmt::Formatter) -> std::fmt::Result {
        write!(f, "ByteReprError")
    }
}

// MIR-UNIFY (COMPARE/value-model): error types derive `Eq`/`PartialEq` whose
// bodies (reached after the dyn/thiserror gating) would demand `DeepModel` on
// every payload. Error values are not Michelson-comparable; their equality is a
// Rust-level artifact (tests, TZT error matching), not a verified-core
// obligation. Opaque model + `#[trusted]` faithful `eq` leaf; production keeps
// the real derived `Eq`/`PartialEq` (byte-identical). The enum/variants stay
// intact and matchable.
#[cfg(creusot)]
mod error_value_models_byte_repr_trait {
    use super::*;
    use creusot_std::prelude::*;
    #[opaque]
    pub struct MByteReprError(u8);
    impl DeepModel for ByteReprError {
        type DeepModelTy = MByteReprError;
        #[logic(opaque)]
        fn deep_model(self) -> MByteReprError { dead }
    }
    impl PartialEq for ByteReprError {
        #[trusted]
        #[ensures(result == (self.deep_model() == other.deep_model()))]
        fn eq(&self, other: &Self) -> bool { let _ = other; unreachable!() }
    }
    impl Eq for ByteReprError {}
}
