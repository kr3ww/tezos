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
use crate::{CryptoError, PublicKeySignatureVerifier};
use ed25519_dalek::Signer;
use std::convert::{TryFrom, TryInto};
use thiserror::Error;
use zeroize::Zeroize;

use ed25519_dalek;

impl TryFrom<&PublicKeyEd25519> for ed25519_dalek::VerifyingKey {
    type Error = FromBytesError;

    fn try_from(source: &PublicKeyEd25519) -> Result<Self, Self::Error> {
        let bytes: [u8; ed25519_dalek::PUBLIC_KEY_LENGTH] = source
            .0
            .as_slice()
            .try_into()
            .map_err(|_| FromBytesError::InvalidSize)?;

        ed25519_dalek::VerifyingKey::from_bytes(&bytes).map_err(FromBytesError::Ed25519)
    }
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

impl SecretKeyEd25519 {
    pub fn sign<I>(&self, data: I) -> Result<Ed25519Signature, CryptoError>
    where
        I: AsRef<[u8]>,
    {
        let sk = self
            .0
            .as_slice()
            .try_into()
            .map(ed25519_dalek::SigningKey::from_bytes)
            .map_err(|_| CryptoError::InvalidKeySize {
                expected: ed25519_dalek::SECRET_KEY_LENGTH,
                actual: self.0.len(),
            })?;

        let payload = blake2b::digest_256(data.as_ref());
        let signature = sk.sign(&payload);
        Ok(Ed25519Signature(signature.to_bytes().to_vec()))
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
        let signature = signature
            .as_ref()
            .try_into()
            .map(ed25519_dalek::Signature::from_bytes)
            .map_err(|_| CryptoError::InvalidSignature)?;

        let pk = ed25519_dalek::VerifyingKey::try_from(self)
            .map_err(|_| CryptoError::InvalidPublicKey)?;

        let payload = blake2b::digest_256(bytes);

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
