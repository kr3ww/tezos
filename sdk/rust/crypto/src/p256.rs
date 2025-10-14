// Copyright (c) SimpleStaking, Viable Systems and Tezedge Contributors
// SPDX-CopyrightText: 2025 Functori <contact@functori.com>
// SPDX-CopyrightText: 2022-2024 Trilitech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

use crate::blake2b;
use crate::hash::FromBytesError;
use crate::hash::{P256Signature, PublicKeyP256, SecretKeyP256};
use crate::{CryptoError, PublicKeyDerivable, PublicKeySignatureVerifier, Signer};
use std::convert::{TryFrom, TryInto};

use p256;

const CRYPTO_KEY_SIZE: usize = 32;

impl From<p256::ecdsa::Error> for CryptoError {
    fn from(err: p256::ecdsa::Error) -> CryptoError {
        CryptoError::AlgorithmError(format!("libsecp256k1::Error: {:?}", err))
    }
}

impl TryFrom<&PublicKeyP256> for p256::ecdsa::VerifyingKey {
    type Error = CryptoError;
    fn try_from(pk: &PublicKeyP256) -> Result<Self, Self::Error> {
        Ok(p256::ecdsa::VerifyingKey::from_sec1_bytes(pk.as_ref())?)
    }
}

impl TryFrom<&p256::ecdsa::VerifyingKey> for PublicKeyP256 {
    type Error = FromBytesError;
    fn try_from(pk: &p256::ecdsa::VerifyingKey) -> Result<Self, Self::Error> {
        pk.to_encoded_point(true).as_bytes().try_into()
    }
}

impl TryFrom<&SecretKeyP256> for p256::ecdsa::SigningKey {
    type Error = CryptoError;
    fn try_from(sk: &SecretKeyP256) -> Result<Self, Self::Error> {
        Ok(p256::ecdsa::SigningKey::from_bytes(sk.as_ref())?)
    }
}

impl TryFrom<&p256::ecdsa::SigningKey> for SecretKeyP256 {
    type Error = FromBytesError;
    fn try_from(sk: &p256::ecdsa::SigningKey) -> Result<Self, Self::Error> {
        sk.to_bytes().as_slice().try_into()
    }
}

impl TryFrom<&P256Signature> for p256::ecdsa::Signature {
    type Error = CryptoError;
    fn try_from(sig: &P256Signature) -> Result<Self, Self::Error> {
        let r: [u8; 32] = sig.as_ref()[..32]
            .try_into()
            .map_err(|_| CryptoError::InvalidSignature)?;
        let s: [u8; 32] = sig.as_ref()[32..]
            .try_into()
            .map_err(|_| CryptoError::InvalidSignature)?;
        Ok(p256::ecdsa::Signature::from_scalars(r, s)?)
    }
}

impl TryFrom<&p256::ecdsa::Signature> for P256Signature {
    type Error = FromBytesError;
    fn try_from(sig: &p256::ecdsa::Signature) -> Result<Self, Self::Error> {
        sig.as_ref().try_into()
    }
}

use p256::ecdsa::signature::digest;

// By default p256 crate uses sha256 to get a 32-bit hash from input message.
// Here though, the input data is hashed using blake2b -
// So we need to use identity digest.
#[derive(Default, Clone)]
struct NoHash([u8; CRYPTO_KEY_SIZE]);

impl digest::Update for NoHash {
    fn update(&mut self, data: impl AsRef<[u8]>) {
        let data = data.as_ref();
        let end = std::cmp::min(data.len(), self.0.len());
        self.0[..end].copy_from_slice(&data[..end]);
    }
}

impl digest::FixedOutput for NoHash {
    type OutputSize = p256::elliptic_curve::consts::U32;

    fn finalize_into(
        self,
        out: &mut p256::elliptic_curve::generic_array::GenericArray<u8, Self::OutputSize>,
    ) {
        out.copy_from_slice(&self.0[..]);
    }

    fn finalize_into_reset(
        &mut self,
        out: &mut p256::elliptic_curve::generic_array::GenericArray<u8, Self::OutputSize>,
    ) {
        out.copy_from_slice(&self.0[..]);
    }
}

impl digest::Reset for NoHash {
    fn reset(&mut self) {}
}

impl digest::BlockInput for NoHash {
    type BlockSize = p256::elliptic_curve::consts::U32;
}

/// Hash the bytes before converting it into a `libsecp256k1::Message`
fn msg_of_bytes(bytes: impl AsRef<[u8]>) -> NoHash {
    use digest::Update;

    let payload = blake2b::digest_256(bytes.as_ref());
    NoHash::default().chain(payload)
}

impl Signer for SecretKeyP256 {
    type Signature = P256Signature;
    type Error = CryptoError;

    fn sign(&self, bytes: impl AsRef<[u8]>) -> Result<P256Signature, CryptoError> {
        use p256::ecdsa::signature::DigestSigner;

        let sk: p256::ecdsa::SigningKey = self.try_into()?;
        let msg = msg_of_bytes(bytes);

        let sig = sk.try_sign_digest(msg)?;
        P256Signature::try_from(&sig).map_err(|_| CryptoError::InvalidSignature)
    }
}

impl PublicKeyDerivable for SecretKeyP256 {
    type PublicKey = PublicKeyP256;
    type Error = CryptoError;

    fn derive_pk(&self) -> Result<PublicKeyP256, CryptoError> {
        let sk = self.try_into()?;
        let pk = p256::ecdsa::SigningKey::verifying_key(&sk);
        PublicKeyP256::try_from(&pk).map_err(|_| CryptoError::InvalidPublicKey)
    }
}

impl PublicKeySignatureVerifier for PublicKeyP256 {
    type Signature = P256Signature;
    type Error = CryptoError;

    /// Verifies the correctness of `bytes` signed by P256 as the `signature`.
    fn verify_signature(
        &self,
        signature: &Self::Signature,
        bytes: &[u8],
    ) -> Result<bool, Self::Error> {
        use p256::ecdsa::signature::DigestVerifier;

        let pk: p256::ecdsa::VerifyingKey = self.try_into()?;
        let sig: p256::ecdsa::Signature = signature.try_into()?;
        let msg = msg_of_bytes(bytes);

        Ok(pk.verify_digest(msg, &sig).map(|_| true).unwrap_or(false))
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::hash::HashTrait;

    #[test]
    fn can_verify_signature_is_true() {
        // sk: p2sk2bixvFTFTuw9HtD4ucuDsktZTcwRJ5V3gDsQauwE2VTuh6hBiP
        let tz3 =
            PublicKeyP256::from_b58check("p2pk65p7HKSGvkMdeK5yckM2nmi59oGNw4ksqdcvwxxF3AV3hopkfGS")
                .expect("decoding public key should work");
        let sig = P256Signature::from_base58_check(
            "p2sigefoF8vJvSshWmLL6NyX6QnQUyUhq76r3F3ST6mTNqeCFzosDQyaRanoZpm14eeakZhAJ3LdGHFE4z9cPv9yTWFqWM4j9A"
        ).expect("signature decoding should work");
        let msg = b"hello, message";
        let result = tz3
            .verify_signature(&sig, msg)
            .expect("To perform verification");
        assert!(result);
    }

    #[test]
    fn can_verify_signature_is_false() {
        // sk: p2sk2bixvFTFTuw9HtD4ucuDsktZTcwRJ5V3gDsQauwE2VTuh6hBiP
        let pk = PublicKeyP256::from_base58_check(
            "p2pk65p7HKSGvkMdeK5yckM2nmi59oGNw4ksqdcvwxxF3AV3hopkfGS",
        )
        .expect("decoding public key should work");
        // Signature of `msg` by `p2sk2o1iwxijPVfzBQyFMPYdomJs1RMgKGQ88Y9WCn1YUosYistbQR`
        let sig = P256Signature::from_base58_check(
            "p2sigPPwz7p7aufD7iKbypeZP5cqvtnjbzpV5LpGfcgV6iWfDoBN1RhfiA4d7kBwKY47pTn2J79n95WJ8qRHkxnCpgpap5a3Q6"
        ).expect("signature decoding should work");
        let msg = b"hello, message";

        let result = pk
            .verify_signature(&sig, msg)
            .expect("To perform verification");
        assert!(!result);
    }

    #[test]
    fn encoding_valid_public_key() {
        let base_b58_pk = "p2pk65WTDbmZz5VVUfokrfM3SN7DpbmyujdFyFmWwiVB98bicDPEcG9";
        let base_pk = &PublicKeyP256::from_base58_check(base_b58_pk).unwrap();

        let p256_pk: p256::ecdsa::VerifyingKey =
            base_pk.try_into().expect("To convert to p256::ecdsa PK");
        let pk = PublicKeyP256::try_from(&p256_pk).expect("To convert back to our PK");
        let b58_pk = pk.to_base58_check();
        assert_eq!(b58_pk, base_b58_pk);
    }

    #[test]
    fn encoding_wrong_public_key() {
        let pk = PublicKeyP256::from_base58_check(
            "p2pk6kjaiNG31FKqZwSnqmnpJEA8rwSs2hxztoCRpLXgYy5pv5PRNcY",
        )
        .unwrap();
        assert!(matches!(
            p256::ecdsa::VerifyingKey::try_from(&pk),
            Err(CryptoError::AlgorithmError(_))
        ));
    }

    // No wrong secret key
    #[test]
    fn encoding_valid_secret_key() {
        let base_b58_sk = "p2sk2o1iwxijPVfzBQyFMPYdomJs1RMgKGQ88Y9WCn1YUosYistbQR";
        let base_sk = &SecretKeyP256::from_base58_check(base_b58_sk).unwrap();

        let p256_sk: p256::ecdsa::SigningKey =
            base_sk.try_into().expect("To convert to libsecp256k1 SK");
        let sk = SecretKeyP256::try_from(&p256_sk).expect("To convert back to our SK");
        let b58_sk = sk.to_base58_check();
        assert_eq!(b58_sk, base_b58_sk);
    }

    // No wrong signature
    #[test]
    fn encoding_valid_signature() {
        let base_b58_sig = "p2sigN5Z7igJo13yNXLJMM8exLHKaA8kb3HJtr4tAmjKBge75ydGQgctKb3EGHJmRPoYBfEuF8zCHBmSRawZ9dcEKco1ckGMhe";
        let base_sig = &P256Signature::from_base58_check(base_b58_sig).unwrap();

        let p256_sig: p256::ecdsa::Signature =
            base_sig.try_into().expect("To convert to p256::ecdsa SIG");
        let sig = P256Signature::try_from(&p256_sig).expect("To convert back to our SIG");
        let b58_sig = sig.to_base58_check();
        assert_eq!(b58_sig, base_b58_sig);
    }

    #[test]
    fn derive_pk() {
        let sk = SecretKeyP256::from_base58_check(
            "p2sk2o1iwxijPVfzBQyFMPYdomJs1RMgKGQ88Y9WCn1YUosYistbQR",
        )
        .unwrap();
        let expected_pk = PublicKeyP256::from_base58_check(
            "p2pk65WTDbmZz5VVUfokrfM3SN7DpbmyujdFyFmWwiVB98bicDPEcG9",
        )
        .unwrap();

        let pk = sk.derive_pk().expect("To derive public key");

        assert_eq!(pk, expected_pk);
    }

    #[test]
    fn sign_message() {
        let sk = SecretKeyP256::from_base58_check(
            "p2sk2o1iwxijPVfzBQyFMPYdomJs1RMgKGQ88Y9WCn1YUosYistbQR",
        )
        .unwrap();
        let pk = sk.derive_pk().unwrap();
        let msg = b"hello, message";

        let sig = sk.sign(msg).expect("To perform sign");

        let result = pk
            .verify_signature(&sig, msg)
            .expect("To perform verification");
        assert!(result);
    }
}
