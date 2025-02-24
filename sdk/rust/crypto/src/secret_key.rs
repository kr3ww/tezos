// Copyright (c) SimpleStaking, Viable Systems and Tezedge Contributors
// SPDX-CopyrightText: 2025 Functori <contact@functori.com>
//
// SPDX-License-Identifier: MIT

use crate::hash::{SecretKeyBls, SecretKeyEd25519, SecretKeyP256, SecretKeySecp256k1};
use std::fmt::Display;

/// Secret Key of Layer1.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum SecretKey {
    /// Tz1 - secret key
    Ed25519(SecretKeyEd25519),
    /// Tz2 - secret key
    Secp256k1(SecretKeySecp256k1),
    /// Tz3 - secret key
    P256(SecretKeyP256),
    /// Tz4 - secret key
    Bls(SecretKeyBls),
}

impl Display for SecretKey {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            Self::Ed25519(edsk) => write!(f, "{}", edsk),
            Self::Secp256k1(spsk) => write!(f, "{}", spsk),
            Self::P256(p2sk) => write!(f, "{}", p2sk),
            Self::Bls(blsk) => write!(f, "{}", blsk),
        }
    }
}
