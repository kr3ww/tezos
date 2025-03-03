// Copyright (c) SimpleStaking, Viable Systems and Tezedge Contributors
// SPDX-CopyrightText: 2025 Functori <contact@functori.com>
// SPDX-CopyrightText: 2022-2024 Trilitech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

#[cfg(feature = "unstable-signing")]
use crate::blake2b;
#[cfg(feature = "unstable-signing")]
use crate::hash::FromBytesError;
use crate::hash::SecretKeySecp256k1;
use crate::hash::{PublicKeySecp256k1, Secp256k1Signature};
#[cfg(feature = "unstable-signing")]
use crate::Signer;
use crate::{CryptoError, PublicKeyDerivable, PublicKeySignatureVerifier};
#[cfg(feature = "unstable-signing")]
use std::convert::{TryFrom, TryInto};

use libsecp256k1;

#[cfg(feature = "unstable-signing")]
impl From<libsecp256k1::Error> for CryptoError {
    fn from(err: libsecp256k1::Error) -> CryptoError {
        CryptoError::AlgorithmError(format!("libsecp256k1::Error: {:?}", err))
    }
}

#[cfg(feature = "unstable-signing")]
impl TryFrom<&PublicKeySecp256k1> for libsecp256k1::PublicKey {
    type Error = CryptoError;
    fn try_from(pk: &PublicKeySecp256k1) -> Result<Self, Self::Error> {
        Ok(libsecp256k1::PublicKey::parse_slice(
            pk.as_ref(),
            Some(libsecp256k1::PublicKeyFormat::Compressed),
        )?)
    }
}

#[cfg(feature = "unstable-signing")]
impl TryFrom<&libsecp256k1::PublicKey> for PublicKeySecp256k1 {
    type Error = FromBytesError;
    fn try_from(pk: &libsecp256k1::PublicKey) -> Result<Self, Self::Error> {
        pk.serialize_compressed().to_vec().try_into()
    }
}

#[cfg(feature = "unstable-signing")]
impl TryFrom<&SecretKeySecp256k1> for libsecp256k1::SecretKey {
    type Error = CryptoError;
    fn try_from(sk: &SecretKeySecp256k1) -> Result<Self, Self::Error> {
        Ok(libsecp256k1::SecretKey::parse_slice(sk.as_ref())?)
    }
}

#[cfg(feature = "unstable-signing")]
impl TryFrom<&libsecp256k1::SecretKey> for SecretKeySecp256k1 {
    type Error = FromBytesError;
    fn try_from(sk: &libsecp256k1::SecretKey) -> Result<Self, Self::Error> {
        sk.serialize().to_vec().try_into()
    }
}

#[cfg(feature = "unstable-signing")]
impl TryFrom<&Secp256k1Signature> for libsecp256k1::Signature {
    type Error = CryptoError;
    fn try_from(sig: &Secp256k1Signature) -> Result<Self, Self::Error> {
        Ok(libsecp256k1::Signature::parse_standard_slice(sig.as_ref())?)
    }
}

#[cfg(feature = "unstable-signing")]
impl TryFrom<&libsecp256k1::Signature> for Secp256k1Signature {
    type Error = FromBytesError;
    fn try_from(sig: &libsecp256k1::Signature) -> Result<Self, Self::Error> {
        sig.serialize().to_vec().try_into()
    }
}

#[cfg(feature = "unstable-signing")]
/// Hash the bytes before converting it into a `libsecp256k1::Message`
fn msg_of_bytes(bytes: impl AsRef<[u8]>) -> Result<libsecp256k1::Message, CryptoError> {
    let payload = blake2b::digest_256(bytes.as_ref());
    Ok(libsecp256k1::Message::parse_slice(&payload)?)
}

#[cfg(feature = "unstable-signing")]
impl Signer for SecretKeySecp256k1 {
    type Signature = Secp256k1Signature;
    type Error = CryptoError;

    fn sign(&self, bytes: impl AsRef<[u8]>) -> Result<Secp256k1Signature, CryptoError> {
        let sk = self.try_into()?;
        let msg = msg_of_bytes(bytes)?;

        let (sig, _) = libsecp256k1::sign(&msg, &sk);
        Secp256k1Signature::try_from(&sig).map_err(|_| CryptoError::InvalidSignature)
    }
}

impl PublicKeyDerivable for SecretKeySecp256k1 {
    type PublicKey = PublicKeySecp256k1;
    type Error = CryptoError;

    fn derive_pk(&self) -> Result<PublicKeySecp256k1, CryptoError> {
        let sk = libsecp256k1::SecretKey::parse_slice(self.as_ref())
            .map_err(|e| CryptoError::AlgorithmError(format!("libsecp256k1::Error: {:?}", e)))?;
        let pk = libsecp256k1::PublicKey::from_secret_key(&sk);
        pk.serialize_compressed()
            .to_vec()
            .try_into()
            .map_err(|_| CryptoError::InvalidPublicKey)
    }
}

impl PublicKeySignatureVerifier for PublicKeySecp256k1 {
    type Signature = Secp256k1Signature;
    type Error = CryptoError;

    /// Verifies the correctness of `bytes` signed by Secp256k1 as the `signature`.
    fn verify_signature(
        &self,
        signature: &Self::Signature,
        bytes: &[u8],
    ) -> Result<bool, Self::Error> {
        let pk = libsecp256k1::PublicKey::parse_slice(
            &self.0,
            Some(libsecp256k1::PublicKeyFormat::Compressed),
        )
        .map_err(|_| CryptoError::InvalidPublicKey)?;
        let sig = libsecp256k1::Signature::parse_standard_slice(signature.as_ref())
            .map_err(|_| CryptoError::InvalidSignature)?;

        let payload = crate::blake2b::digest_256(bytes);

        let msg = libsecp256k1::Message::parse_slice(&payload)
            .map_err(|_| CryptoError::InvalidMessage)?;

        Ok(libsecp256k1::verify(&msg, &sig, &pk))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn can_verify_signature_is_true() {
        // sk: spsk1sheno8Jt8FoBEoamFoNBxUEpjEggNNpepTFc8cEoJBA9QjDJq
        let pk = PublicKeySecp256k1::from_base58_check(
            "sppk7a2WEfU54QzcQZ2EMjihtcxLeRtNTVxHw4FW2e8W5kEJ8ZargSb",
        )
        .unwrap();
        let sig = Secp256k1Signature::from_base58_check("spsig1QLf7cczTbt4UHFGQKUrB2pS3ZTu9wdXR29zKxVPQkhBaiLez6hRcM142ms7HagQa3vuPstvMtYq44y4x4RPcrLu76ZuQ7").unwrap();
        let msg = b"hello, test";

        let result = pk
            .verify_signature(&sig, msg)
            .expect("To perform verification");
        assert!(result);
    }

    #[test]
    fn can_verify_signature_is_false() {
        // sk: spsk1sheno8Jt8FoBEoamFoNBxUEpjEggNNpepTFc8cEoJBA9QjDJq
        let pk = PublicKeySecp256k1::from_base58_check(
            "sppk7a2WEfU54QzcQZ2EMjihtcxLeRtNTVxHw4FW2e8W5kEJ8ZargSb",
        )
        .unwrap();
        // Signature of `msg` by `spsk3A48fpDpqfFL5s6htBCJhA5c6a1PB63T6vr5qUpxG4AtTmtyxN`
        let sig = Secp256k1Signature::from_base58_check("spsig1U7wWym5ZcuKompzJUDPy8aygrkWSnRWESddASAt6DuG3KrsStwWss7H921jAkzEEXNu4HtgmoKXjLJprG1i7PQTJ8DqMq").unwrap();
        let msg = b"hello, test";

        let result = pk
            .verify_signature(&sig, msg)
            .expect("To perform verification");
        assert!(!result);
    }

    #[cfg(feature = "unstable-signing")]
    #[test]
    fn encoding_valid_public_key() {
        let base_b58_pk = "sppk7a2WEfU54QzcQZ2EMjihtcxLeRtNTVxHw4FW2e8W5kEJ8ZargSb";
        let base_pk = &PublicKeySecp256k1::from_base58_check(base_b58_pk).unwrap();

        let libsecp256k1_pk: libsecp256k1::PublicKey =
            base_pk.try_into().expect("To convert to libsecp256k1 PK");
        let pk = PublicKeySecp256k1::try_from(&libsecp256k1_pk).expect("To convert back to our PK");
        let b58_pk = pk.to_base58_check();
        assert_eq!(b58_pk, base_b58_pk);
    }

    #[cfg(feature = "unstable-signing")]
    #[test]
    fn encoding_wrong_public_key() {
        let pk = PublicKeySecp256k1::from_base58_check(
            "sppkBvnM37uUcjK12pmTQbAfiPhkhsC3VF9am2pAcFw48v4SyFgfREc",
        )
        .unwrap();
        assert!(matches!(
            libsecp256k1::PublicKey::try_from(&pk),
            Err(CryptoError::AlgorithmError(_))
        ));
    }

    #[cfg(feature = "unstable-signing")]
    // No wrong secret key
    #[test]
    fn encoding_valid_secret_key() {
        let base_b58_sk = "spsk1sheno8Jt8FoBEoamFoNBxUEpjEggNNpepTFc8cEoJBA9QjDJq";
        let base_sk = &SecretKeySecp256k1::from_base58_check(base_b58_sk).unwrap();

        let libsecp256k1_sk: libsecp256k1::SecretKey =
            base_sk.try_into().expect("To convert to libsecp256k1 SK");
        let sk = SecretKeySecp256k1::try_from(&libsecp256k1_sk).expect("To convert back to our SK");
        let b58_sk = sk.to_base58_check();
        assert_eq!(b58_sk, base_b58_sk);
    }

    #[cfg(feature = "unstable-signing")]
    // No wrong signature
    #[test]
    fn encoding_valid_signature() {
        let base_b58_sig = "spsig1U7wWym5ZcuKompzJUDPy8aygrkWSnRWESddASAt6DuG3KrsStwWss7H921jAkzEEXNu4HtgmoKXjLJprG1i7PQTJ8DqMq";
        let base_sig = &Secp256k1Signature::from_base58_check(base_b58_sig).unwrap();

        let libsecp256k1_sig: libsecp256k1::Signature =
            base_sig.try_into().expect("To convert to libsecp256k1 SIG");
        let sig =
            Secp256k1Signature::try_from(&libsecp256k1_sig).expect("To convert back to our SIG");
        let b58_sig = sig.to_base58_check();
        assert_eq!(b58_sig, base_b58_sig);
    }

    #[test]
    fn derive_pk() {
        let sk = SecretKeySecp256k1::from_base58_check(
            "spsk1sheno8Jt8FoBEoamFoNBxUEpjEggNNpepTFc8cEoJBA9QjDJq",
        )
        .unwrap();
        let expected_pk = PublicKeySecp256k1::from_base58_check(
            "sppk7a2WEfU54QzcQZ2EMjihtcxLeRtNTVxHw4FW2e8W5kEJ8ZargSb",
        )
        .unwrap();

        let pk = sk.derive_pk().expect("To derive public key");

        assert_eq!(pk, expected_pk);
    }

    #[cfg(feature = "unstable-signing")]
    #[test]
    fn sign_message() {
        let sk = SecretKeySecp256k1::from_base58_check(
            "spsk1sheno8Jt8FoBEoamFoNBxUEpjEggNNpepTFc8cEoJBA9QjDJq",
        )
        .unwrap();
        let pk = sk.derive_pk().unwrap();
        let msg = b"hello, test";

        let sig = sk.sign(msg).expect("To perform sign");

        let result = pk
            .verify_signature(&sig, msg)
            .expect("To perform verification");
        assert!(result);
    }
}
