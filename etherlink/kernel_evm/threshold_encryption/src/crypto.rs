use std::ops::{Add, Mul, Sub};

use blsttc::{group::ff::Field, Fr, G1Affine, G1Projective};
use chacha20::{
    cipher::{errors::LoopError, NewCipher, StreamCipher},
    ChaCha20, Key, Nonce,
};
use primitive_types::H256;
use sha3::{Digest, Keccak256};

const CHACHA_STATIC_NONCE: &[u8; 12] = b"etherlinkftw";

/// Encrypt or decrypt raw input using ChaCha20 stream cipher
pub(crate) fn chacha20_apply(input: &[u8], key: &[u8]) -> Result<Vec<u8>, LoopError> {
    // 12 bytes nonce
    let nonce = Nonce::from_slice(CHACHA_STATIC_NONCE);
    // Key is expected to be 32 bytes
    let mut cipher = ChaCha20::new(Key::from_slice(key), nonce);
    let mut output = input.to_vec();
    cipher.try_apply_keystream(&mut output)?;
    Ok(output)
}

pub fn keccak256(bytes: &[u8]) -> H256 {
    H256(Keccak256::digest(bytes).into())
}

pub fn sha256(bytes: &[u8]) -> Vec<u8> {
    let mut hasher = sha2::Sha256::new();
    hasher.update(bytes);
    hasher.finalize().to_vec()
}

/// Calculate Lagrange coefficient
pub fn lagrange_coefficient(indices: &[u8], j: u8) -> Fr {
    let num = indices
        .iter()
        .map(|x| {
            if *x == j {
                Fr::one()
            } else {
                Fr::zero().sub(Fr::from(*x as u64)).sub(Fr::one())
            }
        })
        .fold(Fr::one(), |acc, x| acc.mul(x));

    let den = indices
        .iter()
        .map(|x| {
            if *x == j {
                Fr::one()
            } else {
                Fr::from(j as u64).sub(Fr::from(*x as u64))
            }
        })
        .fold(Fr::one(), |acc, x| acc.mul(x));

    num.mul(den.invert().unwrap())
}

/// Get threshold decryption result using decryption shares
/// and encrypted payload.
pub(crate) fn combine_decryption_shares_unverified(
    dsh: &[(u8, G1Affine)],
    v: &[u8],
) -> Vec<u8> {
    let mut indices: Vec<u8> = dsh.iter().map(|(i, _)| *i).collect();
    indices.sort_unstable();

    let mut y: G1Projective = G1Affine::default().into();
    for (j, share) in dsh.iter() {
        let l_j = lagrange_coefficient(&indices, *j);
        y = y.add(share.mul(l_j));
    }

    let mut ret = sha256(&y.to_compressed());
    for (i, r_i) in ret.iter_mut().enumerate() {
        *r_i ^= v[i];
    }

    ret
}

pub fn g1_parse_compressed(data: &[u8]) -> Option<G1Affine> {
    let bytes = data.try_into().ok()?;
    G1Affine::from_compressed(&bytes).into()
}
