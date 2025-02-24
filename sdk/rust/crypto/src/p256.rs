// Copyright (c) SimpleStaking, Viable Systems and Tezedge Contributors
// SPDX-CopyrightText: 2025 Functori <contact@functori.com>
// SPDX-CopyrightText: 2022-2024 Trilitech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

use crate::blake2b;
use crate::hash::{P256Signature, PublicKeyP256};
use crate::{CryptoError, PublicKeySignatureVerifier};

use p256;

const CRYPTO_KEY_SIZE: usize = 32;

impl PublicKeySignatureVerifier for PublicKeyP256 {
    type Signature = P256Signature;
    type Error = CryptoError;

    /// Verifies the correctness of `bytes` signed by P256 as the `signature`.
    fn verify_signature(
        &self,
        signature: &Self::Signature,
        bytes: &[u8],
    ) -> Result<bool, Self::Error> {
        use p256::{
            ecdsa::signature::{
                digest::{FixedOutput, Reset, Update},
                DigestVerifier,
            },
            elliptic_curve::consts::U32,
        };

        let bytes = blake2b::digest_256(bytes);

        // By default p256 crate uses sha256 to get a 32-bit hash from input message.
        // Here though, the input data is hashed using blake2b -
        // So we need to use identity digest.
        #[derive(Default, Clone)]
        struct NoHash([u8; CRYPTO_KEY_SIZE]);

        impl Update for NoHash {
            fn update(&mut self, data: impl AsRef<[u8]>) {
                let data = data.as_ref();
                let end = std::cmp::min(data.len(), self.0.len());
                self.0[..end].copy_from_slice(&data[..end]);
            }
        }

        impl FixedOutput for NoHash {
            type OutputSize = U32;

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

        impl Reset for NoHash {
            fn reset(&mut self) {}
        }

        let pk = p256::ecdsa::VerifyingKey::from_sec1_bytes(&self.0)
            .map_err(|_| CryptoError::InvalidPublicKey)?;
        let r: [u8; 32] = signature.as_ref()[..32]
            .try_into()
            .map_err(|_| CryptoError::InvalidSignature)?;
        let s: [u8; 32] = signature.as_ref()[32..]
            .try_into()
            .map_err(|_| CryptoError::InvalidSignature)?;
        let sig = p256::ecdsa::Signature::from_scalars(r, s)
            .map_err(|_| CryptoError::InvalidSignature)?;
        Ok(pk
            .verify_digest(NoHash::default().chain(bytes), &sig)
            .map(|_| true)
            .unwrap_or(false))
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
}
