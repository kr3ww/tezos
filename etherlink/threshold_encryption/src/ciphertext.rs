// SPDX-FileCopyrightText: 2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

use std::ops::Mul;

use blstrs::{Bls12, G1Affine, G2Affine, Gt, Scalar};
use ff::Field;
use pairing_lib::{
    group::{prime::PrimeCurveAffine, Group},
    MillerLoopResult, MultiMillerLoop,
};
use rand::{rngs::OsRng, RngCore};
use rlp::{Decodable, Encodable};

use crate::{
    error::ThresholdEncryptionError,
    helpers::{
        chacha20_apply, elgamal_apply, hash_to_g2, keccak_256, rlp_decode_array, rlp_decode_vec,
        Bytes32, G1Compressed, G2Compressed,
    },
};

pub type UHW = (G1Affine, G2Affine, G2Affine);

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Ciphertext {
    pub encrypted_tx: Vec<u8>,
    pub tx_hash: Bytes32,
    pub encrypted_key: Bytes32,
    pub key_hash: Bytes32,
    pub u_nonce: G1Compressed,
    pub w_sig: G2Compressed,
}

impl Ciphertext {
    pub fn encrypt(tx: &[u8], mpk: &G1Affine) -> Result<Ciphertext, ThresholdEncryptionError> {
        Self::encrypt_with_rng(&mut OsRng, tx, mpk)
    }

    /// Encrypt the transaction.
    pub fn encrypt_with_rng<R: RngCore>(
        rng: &mut R,
        tx: &[u8],
        mpk: &G1Affine,
    ) -> Result<Ciphertext, ThresholdEncryptionError> {
        // Encrypt transaction with the session symmetric key (ChaCha)
        let mut key = [0u8; 32];
        rng.fill_bytes(&mut key);
        let key_hash = keccak_256(&key.as_slice());
        let encrypted_tx = chacha20_apply(tx, &key)
            .map_err(|_| ThresholdEncryptionError::TransactionEncryptionFailed)?;
        let tx_hash = keccak_256(tx);

        // Encrypt the key (El Gamal)
        let r = Scalar::random(rng);
        let u_nonce = G1Affine::generator().mul(r).to_compressed();
        let y = mpk.mul(r);
        let encrypted_key = elgamal_apply(&key, &y.into());

        // Sign encrypted key (BLS) with tx hash as AAD.
        // This binds encrypted key and transaction together, preventing replay attacks.
        let h = hash_to_g2(&[&u_nonce, &encrypted_key, &tx_hash]);
        let w_sig = h.mul(r).to_compressed();

        Ok(Ciphertext {
            encrypted_tx,
            tx_hash,
            encrypted_key,
            key_hash,
            u_nonce,
            w_sig,
        })
    }

    /// Decrypt transaction using symmetric (ChaCha) key.
    ///
    /// Will fail if the result does not match the tx hash specified in the ciphertext.
    pub fn decrypt_tx(&self, key: &Bytes32) -> Result<Vec<u8>, ThresholdEncryptionError> {
        let tx = chacha20_apply(&self.encrypted_tx, key)
            .map_err(|_| ThresholdEncryptionError::TransactionEncryptionFailed)?;
        let tx_hash = keccak_256(&tx);
        if tx_hash != self.tx_hash {
            return Err(ThresholdEncryptionError::TransactionHashMismatch);
        }
        Ok(tx)
    }

    /// Decrypt symmetric (ChaCha) key using the result of combination of decryption shares.
    /// This is basically El Gamal encryption where `y` is the shared key.
    ///
    /// Will fail if the result does not match the key hash specified in the ciphertext.
    pub fn decrypt_key(
        &self,
        y_shared_key: &G1Affine,
    ) -> Result<Bytes32, ThresholdEncryptionError> {
        let key = elgamal_apply(&self.encrypted_key, y_shared_key);
        let key_hash = keccak_256(&key);
        if key_hash != self.key_hash {
            return Err(ThresholdEncryptionError::KeyHashMismatch);
        }
        Ok(key.into())
    }

    /// Decrypt transaction using the result of combination of decryption shares.
    ///
    /// Will fail if either symmetric (ChaCha) key or resulting transaction do not match
    /// the expected values specified in the ciphertext.
    pub fn decrypt(&self, y_shared_key: &G1Affine) -> Result<Vec<u8>, ThresholdEncryptionError> {
        self.decrypt_tx(&self.decrypt_key(y_shared_key)?)
    }

    pub fn verify_decode(&self) -> Result<UHW, ThresholdEncryptionError> {
        let u: G1Affine = match G1Affine::from_compressed(&self.u_nonce).into() {
            Some(g1) => g1,
            None => {
                return Err(ThresholdEncryptionError::CipertextInvalid(
                    "failed to decompress U",
                ))
            }
        };
        let w: G2Affine = match G2Affine::from_compressed(&self.w_sig).into() {
            Some(g2) => g2,
            None => {
                return Err(ThresholdEncryptionError::CipertextInvalid(
                    "failed to decompress W",
                ))
            }
        };

        let h = hash_to_g2(&[&self.u_nonce, &self.encrypted_key, &self.tx_hash]);
        let g_inv = -G1Affine::generator(); // TODO: lazy once?

        let res = Bls12::multi_miller_loop(&[(&g_inv, &w.into()), (&u, &h.into())])
            .final_exponentiation();
        if res != Gt::identity() {
            return Err(ThresholdEncryptionError::CipertextInvalid(
                "product of pairings is not 1",
            ));
        }
        Ok((u, h, w))
    }

    pub fn batch_verify_decode(
        ciphertexts: &[Ciphertext],
    ) -> Result<Vec<UHW>, ThresholdEncryptionError> {
        todo!()
    }

    pub fn hash(&self) -> Bytes32 {
        keccak_256(&self.rlp_bytes())
    }
}

impl Encodable for Ciphertext {
    fn rlp_append(&self, s: &mut rlp::RlpStream) {
        s.begin_list(6)
            .append_iter(self.encrypted_tx.clone())
            .append_iter(self.tx_hash)
            .append_iter(self.encrypted_key)
            .append_iter(self.key_hash)
            .append_iter(self.u_nonce)
            .append_iter(self.w_sig);
    }
}

impl Decodable for Ciphertext {
    fn decode(rlp: &rlp::Rlp) -> Result<Self, rlp::DecoderError> {
        let mut it = rlp.iter();
        Ok(Ciphertext {
            encrypted_tx: rlp_decode_vec(&mut it)?,
            tx_hash: rlp_decode_array(&mut it)?,
            encrypted_key: rlp_decode_array(&mut it)?,
            key_hash: rlp_decode_array(&mut it)?,
            u_nonce: rlp_decode_array(&mut it)?,
            w_sig: rlp_decode_array(&mut it)?,
        })
    }
}

#[cfg(test)]
mod tests {
    use super::Ciphertext;

    #[test]
    fn test_ciphertext_rlp_codec() {
        let ciphertext = Ciphertext {
            encrypted_tx: vec![0u8; 128],
            tx_hash: [1u8; 32],
            encrypted_key: [2u8; 32],
            key_hash: [3u8; 32],
            u_nonce: [4u8; 48],
            w_sig: [5u8; 96],
        };
        let encoded = rlp::encode(&ciphertext);
        let decoded: Ciphertext = rlp::decode(&encoded).unwrap();
        assert_eq!(decoded, ciphertext);
    }
}
