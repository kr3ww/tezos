// Copyright (c) SimpleStaking, Viable Systems and Tezedge Contributors
// SPDX-CopyrightText: 2025 Functori <contact@functori.com>
// SPDX-CopyrightText: 2022-2024 Trilitech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

use crate::blake2b;
use crate::hash::FromBytesError;
use crate::hash::{
    CryptoboxPublicKeyHash, Ed25519Signature, PublicKeyEd25519, SecretKeyEd25519, SeedEd25519,
};
use crate::{CryptoError, PublicKeyDerivable, PublicKeySignatureVerifier, Signer};
use std::convert::{TryFrom, TryInto};
use thiserror::Error;
use zeroize::Zeroize;

use ed25519_dalek;

impl TryFrom<&PublicKeyEd25519> for ed25519_dalek::VerifyingKey {
    type Error = FromBytesError;

    fn try_from(pk: &PublicKeyEd25519) -> Result<Self, Self::Error> {
        let pk: [u8; ed25519_dalek::PUBLIC_KEY_LENGTH] = pk
            .as_ref()
            .try_into()
            .map_err(|_| FromBytesError::InvalidSize)?;

        ed25519_dalek::VerifyingKey::from_bytes(&pk).map_err(FromBytesError::Ed25519)
    }
}

impl TryFrom<&ed25519_dalek::VerifyingKey> for PublicKeyEd25519 {
    type Error = FromBytesError;
    fn try_from(pk: &ed25519_dalek::VerifyingKey) -> Result<Self, Self::Error> {
        pk.to_bytes().to_vec().try_into()
    }
}

impl TryFrom<&SecretKeyEd25519> for ed25519_dalek::SigningKey {
    type Error = FromBytesError;
    fn try_from(sk: &SecretKeyEd25519) -> Result<Self, Self::Error> {
        let sk: [u8; ed25519_dalek::SECRET_KEY_LENGTH] = sk
            .as_ref()
            .try_into()
            .map_err(|_| FromBytesError::InvalidSize)?;

        Ok(ed25519_dalek::SigningKey::from_bytes(&sk))
    }
}

impl TryFrom<&ed25519_dalek::SigningKey> for SecretKeyEd25519 {
    type Error = FromBytesError;
    fn try_from(sk: &ed25519_dalek::SigningKey) -> Result<Self, Self::Error> {
        sk.to_bytes().to_vec().try_into()
    }
}

impl TryFrom<&Ed25519Signature> for ed25519_dalek::Signature {
    type Error = FromBytesError;
    fn try_from(sig: &Ed25519Signature) -> Result<Self, Self::Error> {
        let sig: [u8; ed25519_dalek::SIGNATURE_LENGTH] = sig
            .as_ref()
            .try_into()
            .map_err(|_| FromBytesError::InvalidSize)?;

        Ok(ed25519_dalek::Signature::from_bytes(&sig))
    }
}

impl TryFrom<&ed25519_dalek::Signature> for Ed25519Signature {
    type Error = FromBytesError;
    fn try_from(sig: &ed25519_dalek::Signature) -> Result<Self, Self::Error> {
        sig.to_bytes().to_vec().try_into()
    }
}

/// Hash the bytes before converting it into a `libsecp256k1::Message`
fn msg_of_bytes<I>(bytes: I) -> Vec<u8>
where
    I: AsRef<[u8]>,
{
    blake2b::digest_256(bytes.as_ref())
}

impl SeedEd25519 {
    pub fn keypair(self) -> Result<(PublicKeyEd25519, SecretKeyEd25519), CryptoError> {
        let mut v = self.0;
        let secret_key: ed25519_dalek::SecretKey =
            v.as_slice()
                .try_into()
                .map_err(|_| CryptoError::InvalidKeySize {
                    expected: ed25519_dalek::SECRET_KEY_LENGTH,
                    actual: v.len(),
                })?;
        v.zeroize();
        let sk = ed25519_dalek::SigningKey::from_bytes(&secret_key);
        let pk = sk.verifying_key();
        Ok((
            PublicKeyEd25519(pk.to_bytes().to_vec()),
            SecretKeyEd25519(sk.to_bytes().to_vec()),
        ))
    }
}

#[derive(Debug, Error)]
pub enum PublicKeyError {
    #[error("Error constructing hash: {0}")]
    HashError(#[from] FromBytesError),
    #[error("Blake2b digest error: {0}")]
    Blake2bError(#[from] blake2b::Blake2bError),
}

impl PublicKeyEd25519 {
    /// Generates public key hash for public key ed25519
    pub fn public_key_hash(&self) -> Result<CryptoboxPublicKeyHash, PublicKeyError> {
        CryptoboxPublicKeyHash::try_from(blake2b::digest_128(self.0.as_ref())).map_err(Into::into)
    }
}

impl Signer for SecretKeyEd25519 {
    type Signature = Ed25519Signature;
    type Error = CryptoError;

    fn sign(&self, data: impl AsRef<[u8]>) -> Result<Ed25519Signature, CryptoError> {
        use ed25519_dalek::Signer;
        let sk: ed25519_dalek::SigningKey =
            self.try_into().map_err(|e| CryptoError::InvalidKey {
                reason: format!("{}", e),
            })?;
        let payload = msg_of_bytes(data);
        let signature = sk.sign(&payload);

        Ok(Ed25519Signature(signature.to_bytes().to_vec()))
    }
}

impl PublicKeyDerivable for SecretKeyEd25519 {
    type PublicKey = PublicKeyEd25519;
    type Error = CryptoError;

    fn derive_pk(&self) -> Result<PublicKeyEd25519, CryptoError> {
        let sk = self.try_into().map_err(|e| CryptoError::InvalidKey {
            reason: format!("{}", e),
        })?;
        let pk = ed25519_dalek::SigningKey::verifying_key(&sk);
        PublicKeyEd25519::try_from(&pk).map_err(|_| CryptoError::InvalidPublicKey)
    }
}

impl PublicKeySignatureVerifier for PublicKeyEd25519 {
    type Signature = Ed25519Signature;
    type Error = CryptoError;

    /// Verifies the correctness of `bytes` signed by Ed25519 as the `signature`.
    fn verify_signature(
        &self,
        signature: &Self::Signature,
        bytes: &[u8],
    ) -> Result<bool, Self::Error> {
        let signature: ed25519_dalek::Signature = signature
            .try_into()
            .map_err(|_| CryptoError::InvalidSignature)?;
        let pk: ed25519_dalek::VerifyingKey =
            self.try_into().map_err(|_| CryptoError::InvalidPublicKey)?;
        let payload = msg_of_bytes(bytes);

        pk.verify_strict(&payload, &signature)
            .map_err(CryptoError::Ed25519)?;

        Ok(true)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::signature::Signature;

    #[test]
    fn test_ed255519_signature_verification() {
        let pk = PublicKeyEd25519::from_base58_check(
            "edpkuAwxKwdJK9r9Ersa185YqxPBNNZc6iFKCn8ifibHiPhztvf2NZ",
        )
        .unwrap();
        let sig = Signature::from_base58_check(
            "sigsZwFnCnHBdmBcD763TUFZL5wCLXBDmAwPMyGY5edWe1B8XQQBv4X83RHkkrScVkAEKmU3CYg3cLH8Gja24LfDRyR23raX"
        ).unwrap().try_into().unwrap();
        let msg = hex::decode("b718d2420ad9498466bbfddf864f02f8a9a526a8585cf2e38ffac60e7a86f022cb0242acd44d3628255bf4b90d0737911193bf2e98064b9b237017d9b0b5fb53af478196f6bc99e43e7009e6")
            .unwrap();

        let result = pk.verify_signature(&sig, &msg).unwrap();
        assert!(result);
    }

    #[test]
    fn can_verify_signature_is_true() {
        // sk: edsk2n7744H628dTbv9cPA3ouZJfCndL5KqUw58v9jvxEz2CUyEjuv
        let pk = PublicKeyEd25519::from_base58_check(
            "edpkvS7Va3LuLvSdJrmL7NE2Qu3rRB14gKdHbz31dJg5kv5UMSKX9p",
        )
        .unwrap();
        let sig = Ed25519Signature::from_base58_check("edsigtj9crQE1cEBZrvaL4vns1qzP1ab2g7X2uUAiK1oNPYWzp61onrjgrZq4B1Spio7yDgxvKfNskwHH3jjAj9Ypv3nM1L6YXQ").unwrap();
        let msg = b"hello, message";

        let result = pk
            .verify_signature(&sig, msg)
            .expect("To perform verification");
        assert!(result);
    }

    #[test]
    fn can_verify_signature_is_false() {
        // sk: edsk2n7744H628dTbv9cPA3ouZJfCndL5KqUw58v9jvxEz2CUyEjuv
        let pk = PublicKeyEd25519::from_base58_check(
            "edpkvS7Va3LuLvSdJrmL7NE2Qu3rRB14gKdHbz31dJg5kv5UMSKX9p",
        )
        .unwrap();
        // Signature of `msg` by `edsk3gXGuvZhne8Sx7WfJQ8mDrJB9nika9daszJ5AxPZE1JaN8XRka`
        let sig = Ed25519Signature::from_base58_check("edsigtoXzcD9TLSGzVajJuXD4Hci27R8xJueWgqk8spSyoxLTTUkpzGhu4nZjMmf7qfVr6iLY68A7iJXRaZXvYRC1gAJEewJNYj").unwrap();
        let msg = b"hello, message";

        let result = pk.verify_signature(&sig, msg);
        assert!(result.is_err());
    }

    #[test]
    fn encoding_valid_public_key() {
        let base_b58_pk = "edpkvMYeGam1QgG9DJyZTRC37iCBd6KncfUTFHQx1tH3cJeoLqj6Fq";
        let base_pk = &PublicKeyEd25519::from_base58_check(base_b58_pk).unwrap();

        let ed25519_pk: ed25519_dalek::VerifyingKey =
            base_pk.try_into().expect("To convert to ed25519_dalek PK");
        let pk = PublicKeyEd25519::try_from(&ed25519_pk).expect("To convert back to our PK");
        let b58_pk = pk.to_base58_check();
        assert_eq!(b58_pk, base_b58_pk);
    }

    #[test]
    fn encoding_wrong_public_key() {
        let pk = PublicKeyEd25519::from_base58_check(
            "edpkuxCs5H3DTEy6Mi2cD6gVNWtsDjFbaXvviizNCMw566tbLJz4rk",
        )
        .unwrap();
        assert!(matches!(
            ed25519_dalek::VerifyingKey::try_from(&pk),
            Err(FromBytesError::Ed25519(_))
        ));
    }

    // No wrong secret key
    #[test]
    fn encoding_valid_secret_key() {
        let base_b58_sk = "edsk3vxBauzj8SStARdWXzgYbLSnG8ca4jncCY5G4a5WmWUbq6fGCA";
        let base_sk = &SecretKeyEd25519::from_base58_check(base_b58_sk).unwrap();

        let p256_sk: ed25519_dalek::SigningKey =
            base_sk.try_into().expect("To convert to ed25519_dalek SK");
        let sk = SecretKeyEd25519::try_from(&p256_sk).expect("To convert back to our SK");
        let b58_sk = sk.to_base58_check();
        assert_eq!(b58_sk, base_b58_sk);
    }

    // No wrong signature
    #[test]
    fn encoding_valid_signature() {
        let base_b58_sig = "edsigu5rBRmgQmvtGszJHuvCyE1CNmLTu6k8rvDuDZjtu5CuzPZMpKDD3BSeKdXPLVDD3aopUE6ZHtdgHkyQhCcnbxGA4RW2uTm";
        let base_sig = &Ed25519Signature::from_base58_check(base_b58_sig).unwrap();

        let p256_sig: ed25519_dalek::Signature = base_sig
            .try_into()
            .expect("To convert to ed25519_dalek SIG");
        let sig = Ed25519Signature::try_from(&p256_sig).expect("To convert back to our SIG");
        let b58_sig = sig.to_base58_check();
        assert_eq!(b58_sig, base_b58_sig);
    }

    #[test]
    fn derive_pk() {
        let sk = SecretKeyEd25519::from_base58_check(
            "edsk2n7744H628dTbv9cPA3ouZJfCndL5KqUw58v9jvxEz2CUyEjuv",
        )
        .unwrap();
        let expected_pk = PublicKeyEd25519::from_base58_check(
            "edpkvS7Va3LuLvSdJrmL7NE2Qu3rRB14gKdHbz31dJg5kv5UMSKX9p",
        )
        .unwrap();

        let pk = sk.derive_pk().expect("To derive public key");

        assert_eq!(pk, expected_pk);
    }

    use proptest::prelude::*;
    proptest! {
        #[test]
        fn test_ed255519_signature_verification_roundtrip(seed in any::<[u8; 32]>(), message in any::<Vec<u8>>()) {
            let seed = super::SeedEd25519(seed.to_vec());

            let (pk, sk) = seed.keypair().unwrap();

            let sig = sk.sign(&message).unwrap();

            let result = pk.verify_signature(&sig, &message).unwrap();
            assert!(result);
        }
    }
}
