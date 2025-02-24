// Copyright (c) SimpleStaking, Viable Systems and Tezedge Contributors
// SPDX-CopyrightText: 2025 Functori <contact@functori.com>
//
// SPDX-License-Identifier: MIT

use crate::base58::{FromBase58Check, FromBase58CheckError};
use crate::hash::{HashTrait, HashType};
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

impl SecretKey {
    /// Conversion from base58-encoding string (with prefix).
    pub fn from_b58check(data: &str) -> Result<Self, FromBase58CheckError> {
        let bytes = data.from_base58check()?;
        let sk = if bytes.starts_with(HashType::SecretKeyEd25519.base58check_prefix()) {
            Self::Ed25519(SecretKeyEd25519::from_b58check(data)?)
        } else if bytes.starts_with(HashType::SecretKeySecp256k1.base58check_prefix()) {
            Self::Secp256k1(SecretKeySecp256k1::from_b58check(data)?)
        } else if bytes.starts_with(HashType::SecretKeyP256.base58check_prefix()) {
            Self::P256(SecretKeyP256::from_b58check(data)?)
        } else if bytes.starts_with(HashType::SecretKeyBls.base58check_prefix()) {
            Self::Bls(SecretKeyBls::from_b58check(data)?)
        } else {
            return Err(FromBase58CheckError::InvalidBase58);
        };
        Ok(sk)
    }

    /// Conversion to base58-encoding string (with prefix).
    pub fn to_b58check(&self) -> String {
        match self {
            Self::Ed25519(edsk) => edsk.to_b58check(),
            Self::Secp256k1(spsk) => spsk.to_b58check(),
            Self::P256(p2sk) => p2sk.to_b58check(),
            Self::Bls(blsk) => blsk.to_b58check(),
        }
    }
}

#[cfg(test)]
mod test {
    use super::*;

    #[test]
    fn edsk_b58check() {
        let base_b58_sk = "edsk2n7744H628dTbv9cPA3ouZJfCndL5KqUw58v9jvxEz2CUyEjuv";
        let sk = SecretKey::from_b58check(base_b58_sk);
        assert!(matches!(sk, Ok(SecretKey::Ed25519(_))));

        let b58_sk = sk.unwrap().to_b58check();
        assert_eq!(b58_sk, base_b58_sk);
    }

    #[test]
    fn spsk_b58check() {
        let base_b58_sk = "spsk1sheno8Jt8FoBEoamFoNBxUEpjEggNNpepTFc8cEoJBA9QjDJq";
        let sk = SecretKey::from_b58check(base_b58_sk);
        assert!(matches!(sk, Ok(SecretKey::Secp256k1(_))));

        let b58_sk = sk.unwrap().to_b58check();
        assert_eq!(b58_sk, base_b58_sk);
    }

    #[test]
    fn p2sk_b58check() {
        let base_b58_sk = "p2sk2o1iwxijPVfzBQyFMPYdomJs1RMgKGQ88Y9WCn1YUosYistbQR";
        let sk = SecretKey::from_b58check(base_b58_sk);
        assert!(matches!(sk, Ok(SecretKey::P256(_))));

        let b58_sk = sk.unwrap().to_b58check();
        assert_eq!(b58_sk, base_b58_sk);
    }

    #[test]
    fn blsk_b58check() {
        let base_b58_sk = "BLsk2ZDHnJ3uJoK5knPmifTpewU6F2pQ3NDYPdcAzMKdvR8gTwnyhb";
        let sk = SecretKey::from_b58check(base_b58_sk);
        assert!(matches!(sk, Ok(SecretKey::Bls(_))));

        let b58_sk = sk.unwrap().to_b58check();
        assert_eq!(b58_sk, base_b58_sk);
    }
}
