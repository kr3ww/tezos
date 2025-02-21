// Copyright (c) SimpleStaking, Viable Systems and Tezedge Contributors
// SPDX-CopyrightText: 2025 Functori <contact@functori.com>
// SPDX-CopyrightText: 2022-2024 Trilitech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

use crate::hash::{PublicKeySecp256k1, Secp256k1Signature};
use crate::{CryptoError, PublicKeySignatureVerifier};

use libsecp256k1;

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
}
