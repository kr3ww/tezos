// SPDX-FileCopyrightText: 2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

//! Attestation is an ECDSA signature wrapper.
//!
//! Provides convenient high-level API for signing / verifying.
//! Implements RLP codec for using in the Etherlink kernel.

use libsecp256k1::{Message, RecoveryId};
use primitive_types::{H160, H256};
use rlp::DecoderError;
use sha3::{Digest, Keccak256};

/// Length of a signature in compact form plus one (recovery byte)
pub const ATTESTATION_SIZE: usize = libsecp256k1::util::SIGNATURE_SIZE + 1;

/// Serialized attestation (signature) in the compact form with a recovery byte: [ R | S | V ]
/// Compatible with ethers-rs serialized format:
/// https://github.com/gakonst/ethers-rs/blob/51fe937f6515689b17a3a83b74a05984ad3a7f11/ethers-core/src/types/signature.rs#L240
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Attestation(pub [u8; ATTESTATION_SIZE]);

impl Attestation {
    /// Verify attestation and recover public key
    pub fn recover_pubkey(
        &self,
        digest: &H256,
    ) -> Result<libsecp256k1::PublicKey, libsecp256k1::Error> {
        let message = Message::parse(&digest.0);
        let recovery_id = RecoveryId::parse(self.0[0])?;
        let signature = libsecp256k1::Signature::parse_standard_slice(&self.0[1..])?;
        if signature.s.is_high() {
            // See https://eips.ethereum.org/EIPS/eip-2
            return Err(libsecp256k1::Error::InvalidSignature);
        }
        libsecp256k1::recover(&message, &signature, &recovery_id)
    }

    /// Sign 32 byte digest with the provided key
    #[cfg(test)]
    pub fn create(digest: &H256, signing_key: &libsecp256k1::SecretKey) -> Self {
        let message = Message::parse(&digest.0);
        let (rs, v) = libsecp256k1::sign(&message, signing_key);
        let mut signature = [0u8; ATTESTATION_SIZE];
        signature[0] = v.into();
        signature[1..].copy_from_slice(&rs.serialize());
        Self(signature)
    }

    /// Create zero (invalid) signature
    #[cfg(test)]
    pub fn zero() -> Self {
        Self([0u8; ATTESTATION_SIZE])
    }
}

/// Get EVM address from secp256k1 public key
///
/// EVM address is last 20 bytes of keccak(X || Y) where X,Y is the coordinates of the EC point
/// representing public key.
pub fn public_key_to_h160(public_key: &libsecp256k1::PublicKey) -> H160 {
    let pk_bytes = public_key.serialize();
    // libsecp256k1 adds extra tag so we need to strip it
    let pk_digest = Keccak256::digest(&pk_bytes[1..]);
    let value: [u8; 20] = pk_digest.as_slice()[12..]
        .try_into()
        .expect("Keccak256 output must be 32 bytes");
    H160(value)
}

impl rlp::Encodable for Attestation {
    fn rlp_append(&self, stream: &mut rlp::RlpStream) {
        stream.append_iter(self.0);
    }
}

impl rlp::Decodable for Attestation {
    fn decode(decoder: &rlp::Rlp) -> Result<Self, rlp::DecoderError> {
        let raw_bytes_iter = decoder.data()?;

        if raw_bytes_iter.len() != ATTESTATION_SIZE {
            return Err(DecoderError::RlpIncorrectListLen);
        }

        let mut raw_bytes = [0u8; ATTESTATION_SIZE];
        raw_bytes.copy_from_slice(raw_bytes_iter);
        Ok(Attestation(raw_bytes))
    }
}

#[cfg(test)]
mod tests {
    use primitive_types::H256;
    use rlp::Encodable;

    use super::Attestation;

    #[test]
    fn test_sign_verify_recover() {
        let secret_key = libsecp256k1::SecretKey::parse(&[1u8; 32]).unwrap();
        let public_key = libsecp256k1::PublicKey::from_secret_key(&secret_key);
        let sig = Attestation::create(&H256([1u8; 32]), &secret_key);
        let pk = sig.recover_pubkey(&H256([1u8; 32])).unwrap();
        assert_eq!(pk, public_key);
    }

    #[test]
    fn test_signature_codec() {
        let sig = Attestation::zero();
        let encoded = sig.rlp_bytes().to_vec();
        let decoded: Attestation = rlp::decode(&encoded).unwrap();
        assert_eq!(sig, decoded);
    }
}
