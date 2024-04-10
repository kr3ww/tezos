// SPDX-FileCopyrightText: 2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

use std::ops::{Mul, Sub};

use blstrs::{G1Affine, G2Affine, G2Projective, Scalar};
use chacha20::{
    cipher::{errors::LoopError, NewCipher, StreamCipher},
    ChaCha20,
};
use ff::Field;
use primitive_types::H160;
use rlp::{DecoderError, RlpIterator};
use sha3::{Digest, Keccak256};

use crate::error::Error;

const CHACHA_STATIC_NONCE: &[u8; 12] = b"etherlinkftw";
const DOMAIN_SEPARATOR_TAG: &[u8; 27] = b"BZTE_BLS12_381_PK:G1_DSH:G1";

pub type Bytes32 = [u8; 32];
pub type G1Compressed = [u8; G1Affine::compressed_size()];
pub type G2Compressed = [u8; G2Affine::compressed_size()];

/// Encrypt or decrypt raw input using ChaCha20 stream cipher
pub fn chacha20_apply(input: &[u8], key: &Bytes32) -> Result<Vec<u8>, LoopError> {
    // 12 bytes nonce
    let nonce = chacha20::Nonce::from_slice(CHACHA_STATIC_NONCE);
    // Key is expected to be 32 bytes
    let mut cipher = ChaCha20::new(chacha20::Key::from_slice(key), nonce);
    let mut output = input.to_vec();
    cipher.try_apply_keystream(&mut output)?;
    Ok(output)
}

pub fn elgamal_apply(input: &Bytes32, key: &G1Affine) -> Bytes32 {
    let mut ret = keccak_256(&key.to_compressed());
    for i in 0..32 {
        ret[i] ^= input[i];
    }
    ret
}

pub fn hash_to_g2(inputs: &[&[u8]]) -> G2Affine {
    G2Projective::hash_to_curve(&inputs.concat(), DOMAIN_SEPARATOR_TAG, &[]).into()
}

pub fn keccak_256(data: &[u8]) -> Bytes32 {
    let mut hasher = Keccak256::new();
    hasher.update(data);
    hasher.finalize().into()
}

// Calculate Lagrange coefficient
pub fn lagrange_coeff(indices: &[u8], j: u8) -> Result<Scalar, Error> {
    let num = indices
        .iter()
        .map(|x| {
            if *x == j {
                Scalar::ONE
            } else {
                Scalar::ZERO.sub(Scalar::from(*x as u64)).sub(Scalar::ONE)
            }
        })
        .fold(Scalar::ONE, |acc, x| acc.mul(x));

    let den = indices
        .iter()
        .map(|x| {
            if *x == j {
                Scalar::ONE
            } else {
                Scalar::from(j as u64).sub(Scalar::from(*x as u64))
            }
        })
        .fold(Scalar::ONE, |acc, x| acc.mul(x));

    let res: Option<Scalar> = den.invert().map(|den_inv| num.mul(den_inv)).into();
    res.ok_or(Error::MultInverseNonExistent)
}

pub fn public_key_to_h160(public_key: &libsecp256k1::PublicKey) -> H160 {
    let pk_bytes = &public_key.serialize()[1..];
    let pk_digest = Keccak256::digest(pk_bytes);
    let value: [u8; 20] = pk_digest.as_slice()[12..]
        .try_into()
        .expect("Keccak256 output must be 32 bytes");
    H160(value)
}

pub fn rlp_decode_vec<'a, 'v>(decoder: &mut RlpIterator<'a, 'v>) -> Result<Vec<u8>, DecoderError> {
    let res = decoder
        .next()
        .ok_or(DecoderError::RlpIncorrectListLen)?
        .data()?
        .to_vec();
    Ok(res)
}

pub fn rlp_decode_array<'a, 'v, const N: usize>(
    decoder: &mut RlpIterator<'a, 'v>,
) -> Result<[u8; N], DecoderError> {
    let raw_bytes_iter = decoder
        .next()
        .ok_or(DecoderError::RlpIncorrectListLen)?
        .data()?;

    if raw_bytes_iter.len() != N {
        return Err(DecoderError::RlpIncorrectListLen);
    }

    let mut raw_bytes = [0u8; N];
    raw_bytes.copy_from_slice(raw_bytes_iter);

    Ok(raw_bytes)
}
