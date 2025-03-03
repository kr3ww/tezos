// Copyright (c) SimpleStaking, Viable Systems and Tezedge Contributors
// SPDX-CopyrightText: 2025 Functori <contact@functori.com>
//
// SPDX-License-Identifier: MIT

use crate::base58::{FromBase58Check, FromBase58CheckError};
use crate::hash::{HashTrait, HashType};
use crate::hash::{SecretKeyBls, SecretKeyEd25519, SecretKeyP256, SecretKeySecp256k1};
use crate::public_key::PublicKey;
use crate::signature::Signature;
use crate::{CryptoError, PublicKeyDerivable, Signer};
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

impl Signer for SecretKey {
    type Signature = Signature;
    type Error = CryptoError;

    fn sign(&self, bytes: impl AsRef<[u8]>) -> Result<Signature, CryptoError> {
        match self {
            Self::Ed25519(edsk) => edsk.sign(bytes).map(Signature::Ed25519),
            #[cfg(feature = "unstable-signing")]
            Self::Secp256k1(spsk) => spsk.sign(bytes).map(Signature::Secp256k1),
            #[cfg(not(feature = "unstable-signing"))]
            Self::Secp256k1(_) => Err(CryptoError::Unsupported(
                "unstable-signing feature disabled, secp256k1 signing not supported",
            )),
            Self::P256(p2sk) => p2sk.sign(bytes).map(Signature::P256),
            #[cfg(feature = "bls")]
            Self::Bls(blsk) => blsk.sign(bytes).map(Signature::Bls),
            #[cfg(not(feature = "bls"))]
            Self::Bls(_) => Err(CryptoError::Unsupported(
                "bls feature disabled, bls signing not supported",
            )),
        }
    }
}

impl PublicKeyDerivable for SecretKey {
    type PublicKey = PublicKey;
    type Error = CryptoError;

    fn derive_pk(&self) -> Result<PublicKey, CryptoError> {
        match self {
            Self::Ed25519(edsk) => edsk.derive_pk().map(PublicKey::Ed25519),
            Self::Secp256k1(spsk) => spsk.derive_pk().map(PublicKey::Secp256k1),
            Self::P256(p2sk) => p2sk.derive_pk().map(PublicKey::P256),
            #[cfg(feature = "bls")]
            Self::Bls(blsk) => blsk.derive_pk().map(PublicKey::Bls),
            #[cfg(not(feature = "bls"))]
            Self::Bls(_) => Err(CryptoError::Unsupported(
                "bls feature disabled, bls public key deriving not supported",
            )),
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

    #[test]
    fn edsk_pk_deriving() {
        let sk = SecretKey::from_b58check("edsk2n7744H628dTbv9cPA3ouZJfCndL5KqUw58v9jvxEz2CUyEjuv")
            .unwrap();
        let expected_pk =
            PublicKey::from_b58check("edpkvS7Va3LuLvSdJrmL7NE2Qu3rRB14gKdHbz31dJg5kv5UMSKX9p")
                .unwrap();

        let pk = sk.derive_pk().expect("To derive public key");
        assert_eq!(pk, expected_pk);
    }

    #[test]
    fn spsk_pk_deriving() {
        let sk = SecretKey::from_b58check("spsk1sheno8Jt8FoBEoamFoNBxUEpjEggNNpepTFc8cEoJBA9QjDJq")
            .unwrap();
        let expected_pk =
            PublicKey::from_b58check("sppk7a2WEfU54QzcQZ2EMjihtcxLeRtNTVxHw4FW2e8W5kEJ8ZargSb")
                .unwrap();

        let pk = sk.derive_pk().expect("To derive public key");
        assert_eq!(pk, expected_pk);
    }

    #[test]
    fn p2sk_pk_deriving() {
        let sk = SecretKey::from_b58check("p2sk2o1iwxijPVfzBQyFMPYdomJs1RMgKGQ88Y9WCn1YUosYistbQR")
            .unwrap();
        let expected_pk =
            PublicKey::from_b58check("p2pk65WTDbmZz5VVUfokrfM3SN7DpbmyujdFyFmWwiVB98bicDPEcG9")
                .unwrap();

        let pk = sk.derive_pk().expect("To derive public key");
        assert_eq!(pk, expected_pk);
    }

    #[cfg(feature = "bls")]
    #[test]
    fn blsk_pk_deriving() {
        let sk = SecretKey::from_b58check("BLsk2ZDHnJ3uJoK5knPmifTpewU6F2pQ3NDYPdcAzMKdvR8gTwnyhb")
            .unwrap();
        let expected_pk = PublicKey::from_b58check(
            "BLpk1xAmxnnAhA2FVsJktTQZima1swXn22TDGgBywT5buxuuqHyKvja9SBfsyrpWaM5m9EKxaxJ6",
        )
        .unwrap();

        let pk = sk.derive_pk().expect("To derive public key");
        assert_eq!(pk, expected_pk);
    }

    use crate::PublicKeySignatureVerifier;

    #[test]
    fn edsk_signing() {
        let sk = SecretKey::from_b58check("edsk2n7744H628dTbv9cPA3ouZJfCndL5KqUw58v9jvxEz2CUyEjuv")
            .unwrap();
        let msg = b"Test message";

        let sig = sk.sign(msg).expect("To perform signing");

        let pk = PublicKey::from_b58check("edpkvS7Va3LuLvSdJrmL7NE2Qu3rRB14gKdHbz31dJg5kv5UMSKX9p")
            .unwrap();
        let result = pk
            .verify_signature(&sig, msg)
            .expect("To perform verification");
        assert!(result);
    }

    #[cfg(feature = "unstable-signing")]
    #[test]
    fn spsk_signing() {
        let sk = SecretKey::from_b58check("spsk1sheno8Jt8FoBEoamFoNBxUEpjEggNNpepTFc8cEoJBA9QjDJq")
            .unwrap();
        let msg = b"Test message";

        let sig = sk.sign(msg).expect("To perform signing");

        let pk =
            PublicKey::from_b58check("sppk7a2WEfU54QzcQZ2EMjihtcxLeRtNTVxHw4FW2e8W5kEJ8ZargSb")
                .unwrap();
        let result = pk
            .verify_signature(&sig, msg)
            .expect("To perform verification");
        assert!(result);
    }

    #[test]
    fn p2sk_signing() {
        let sk = SecretKey::from_b58check("p2sk2o1iwxijPVfzBQyFMPYdomJs1RMgKGQ88Y9WCn1YUosYistbQR")
            .unwrap();
        let msg = b"Test message";

        let sig = sk.sign(msg).expect("To perform signing");

        let pk =
            PublicKey::from_b58check("p2pk65WTDbmZz5VVUfokrfM3SN7DpbmyujdFyFmWwiVB98bicDPEcG9")
                .unwrap();
        let result = pk
            .verify_signature(&sig, msg)
            .expect("To perform verification");
        assert!(result);
    }

    #[cfg(feature = "bls")]
    #[test]
    fn blsk_signing() {
        let sk = SecretKey::from_b58check("BLsk2ZDHnJ3uJoK5knPmifTpewU6F2pQ3NDYPdcAzMKdvR8gTwnyhb")
            .unwrap();
        let msg = b"Test message";

        let sig = sk.sign(msg).expect("To perform signing");

        let pk = PublicKey::from_b58check(
            "BLpk1xAmxnnAhA2FVsJktTQZima1swXn22TDGgBywT5buxuuqHyKvja9SBfsyrpWaM5m9EKxaxJ6",
        )
        .unwrap();
        let result = pk
            .verify_signature(&sig, msg)
            .expect("To perform verification");
        assert!(result);
    }
}
