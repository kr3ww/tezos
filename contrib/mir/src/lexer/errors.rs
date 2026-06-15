// SPDX-FileCopyrightText: [2023] Serokell <hi@serokell.io>
//
// SPDX-License-Identifier: MIT

//! Errors possible during the lexing stage.

/// Unknown primitive error
#[derive(Debug, Clone)]
#[cfg_attr(not(creusot), derive(PartialEq, Eq))]
#[cfg_attr(not(creusot), derive(thiserror::Error))]
#[cfg_attr(not(creusot), error("unknown primitive: {0}"))]
pub struct PrimError(pub String);

/// Errors possible during the lexing stage.
#[derive(Debug, Clone, Default)]
#[cfg_attr(not(creusot), derive(PartialEq))]
#[cfg_attr(not(creusot), derive(thiserror::Error))]
pub enum LexerError {
    /// Unrecognized token.
    #[cfg_attr(not(creusot), error("unknown token"))]
    #[default]
    UnknownToken,
    /// Parsing of a numeric literal failed. This shouldn't generally happen
    /// except when parsing tzt.
    #[cfg_attr(not(creusot), error("parsing of numeric literal {0} failed"))]
    NumericLiteral(String),
    /// Parsing of a timestamp literal failed.
    #[cfg_attr(not(creusot), error("parsing of timestamp literal {0} failed"))]
    TimestampLiteral(String),
    /// Found a forbidden character in a string literal.
    #[cfg_attr(not(creusot), error("forbidden character found in string literal \"{0}\""))]
    ForbiddenCharacterIn(String),
    /// Found an undefined escape sequence in a string literal.
    #[cfg_attr(not(creusot), error("undefined escape sequence: \"\\{0}\""))]
    UndefinedEscape(char),
    /// Unknown primitive.
    #[cfg_attr(not(creusot), error(transparent))]
    PrimError(#[cfg_attr(not(creusot), from)] PrimError),
    /// Invalid hexadecimal sequence in a byte literal.
    #[cfg_attr(not(creusot), error("invalid hex sequence: {0}"))]
    InvalidHex(#[cfg_attr(not(creusot), from)] hex::FromHexError),
    /// A token matched the annotation regex, but couldn't be converted to an [Annotation].
    #[cfg_attr(not(creusot), error("invalid annotation: {0}"))]
    InvalidAnnotation(String),
    /// An annotation token exceeds L1's 255-byte limit.
    #[cfg_attr(not(creusot), error("annotation exceeds 255 bytes (was {length}): {annotation}"))]
    OversizedAnnotation {
        /// The offending annotation token, including its leading sigil.
        annotation: String,
        /// The annotation's length in bytes.
        length: usize,
    },
}

// MIR-UNIFY: manual `From` impls replacing the thiserror `#[from]`-generated
// ones under creusot. The `thiserror::Error` derive is cfg-gated out under
// the verification build because its generated `std::error::Error::source`
// returns `Option<&dyn std::error::Error>`, a `dyn` type creusot's front-end
// forbids. The enum/variants and these `From` edges stay intact and
// matchable; prod uses the original thiserror-generated `From`/`Error` impls.
#[cfg(creusot)]
impl From<PrimError> for LexerError {
    fn from(e: PrimError) -> Self {
        LexerError::PrimError(e)
    }
}
#[cfg(creusot)]
impl From<hex::FromHexError> for LexerError {
    fn from(e: hex::FromHexError) -> Self {
        LexerError::InvalidHex(e)
    }
}

// MIR-UNIFY: trivial `Display` impls under creusot, replacing the ones the
// cfg-gated `thiserror::Error` derive would generate. `Display` is never on a
// verified value path (error text is for host-facing messages only); the exact
// message is irrelevant to verification and prod uses the real thiserror text.
#[cfg(creusot)]
impl std::fmt::Display for PrimError {
    fn fmt(&self, f: &mut std::fmt::Formatter) -> std::fmt::Result {
        write!(f, "PrimError")
    }
}
#[cfg(creusot)]
impl std::fmt::Display for LexerError {
    fn fmt(&self, f: &mut std::fmt::Formatter) -> std::fmt::Result {
        write!(f, "LexerError")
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
mod error_value_models_errors {
    use super::*;
    use creusot_std::prelude::*;
    #[opaque]
    pub struct MPrimError(u8);
    impl DeepModel for PrimError {
        type DeepModelTy = MPrimError;
        #[logic(opaque)]
        fn deep_model(self) -> MPrimError { dead }
    }
    impl PartialEq for PrimError {
        #[trusted]
        #[ensures(result == (self.deep_model() == other.deep_model()))]
        fn eq(&self, other: &Self) -> bool { let _ = other; unreachable!() }
    }
    impl Eq for PrimError {}
    #[opaque]
    pub struct MLexerError(u8);
    impl DeepModel for LexerError {
        type DeepModelTy = MLexerError;
        #[logic(opaque)]
        fn deep_model(self) -> MLexerError { dead }
    }
    impl PartialEq for LexerError {
        #[trusted]
        #[ensures(result == (self.deep_model() == other.deep_model()))]
        fn eq(&self, other: &Self) -> bool { let _ = other; unreachable!() }
    }
    impl Eq for LexerError {}
}
