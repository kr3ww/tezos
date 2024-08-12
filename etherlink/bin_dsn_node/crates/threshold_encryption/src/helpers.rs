// SPDX-FileCopyrightText: 2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

//! Crypto and RLP encoding helpers.

use blst::{blst_fr, blst_fr_from_scalar, blst_p1, blst_p1_affine, blst_p1_affine_serialize, blst_p1_deserialize, blst_p1_mult, blst_p1_to_affine, blst_p1s_mult_pippenger_scratch_sizeof, blst_p1s_tile_pippenger, blst_scalar, blst_scalar_from_be_bytes};
use blstrs::{Bls12, G1Affine, G1Projective, G2Affine, G2Projective, Scalar};
use chacha20::{
    cipher::{errors::LoopError, NewCipher, StreamCipher},
    ChaCha20,
};
use ff::Field;
use rand::{CryptoRng, RngCore};
use rlp::DecoderError;
use sha3::{Digest, Keccak256};

use blst::{
    blst_p1_affine_compress, blst_p1_affine_in_g1, blst_p1_from_affine,
   blst_p1_uncompress, blst_p1s_mult_pippenger,
 blst_p1s_to_affine, limb_t, BLST_ERROR,
};
use std::{mem::size_of, ptr};

/// We create new random key for each plaintext, so we don't really need a nonce
const CHACHA_STATIC_NONCE: &[u8; 12] = b"etherlinkftw";
/// Domain separation tag ensures different inputs in hash-to-curve are treated differently
const DOMAIN_SEPARATOR_TAG: &[u8; 27] = b"BZTE_BLS12_381_PK:G1_DSH:G1";

/// A convenient alias for 32 byte array
pub type Bytes32 = [u8; 32];
/// G1 point is serialized compressed format
pub type G1Compressed = [u8; G1Affine::compressed_size()];
/// G2 point is serialized compressed format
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

/// Encrypt or decrypt 32 byte input using El Gamal algo in the context of BZTE
pub fn elgamal_apply(input: &Bytes32, key: &G1Affine) -> Bytes32 {
    let mut ret = keccak_256(&key.to_compressed());
    for i in 0..32 {
        ret[i] ^= input[i];
    }
    ret
}

/// Hash to curve (H2C) for multiple inputs
pub fn hash_to_g2(inputs: &[&[u8]]) -> G2Affine {
    G2Projective::hash_to_curve(&inputs.concat(), DOMAIN_SEPARATOR_TAG, &[]).into()
}

pub(crate) fn random_non_zero_scalar<R: RngCore + CryptoRng>(rng: &mut R) -> Scalar {
    loop {
        let alpha = Scalar::random(&mut *rng);
        if (!alpha.is_zero()).into() {
            return alpha;
        }
    }
}

/// Calculate Keccak256 hash digest (EVM compatible)
pub fn keccak_256(data: &[u8]) -> Bytes32 {
    let mut hasher = Keccak256::new();
    hasher.update(data);
    hasher.finalize().into()
}

/// Calculate Keccak256 hash digest for multiple values
pub fn multi_keccak_256<I, T>(items: I) -> Bytes32
where
    I: Iterator<Item = T>,
    T: AsRef<[u8]>,
{
    let mut hasher = Keccak256::new();
    for item in items {
        hasher.update(item.as_ref());
    }
    hasher.finalize().into()
}

/// Evaluate Lagrange basis polynomial at x = 0 (to obtain the free term)
///
/// Expects that the indices set contains j.
pub fn lagrange_coeff(indices: &[Scalar], j: &Scalar) -> Scalar {
    let num = indices.iter().fold(Scalar::ONE, |mut acc, x| {
        acc *= if x == j { Scalar::ONE } else { -x };
        acc
    });

    let den = indices.iter().fold(Scalar::ONE, |mut acc, x| {
        acc *= if x == j { Scalar::ONE } else { j - x };
        acc
    });

    // Mult inverse always exists because our denominator cannot become zero
    num * den.invert().unwrap()
}

pub fn rlp_decode_vec(decoder: Option<&rlp::Rlp>) -> Result<Vec<u8>, DecoderError> {
    let res = decoder
        .ok_or(DecoderError::RlpIncorrectListLen)?
        .data()?
        .to_vec();
    Ok(res)
}

pub fn rlp_decode_array<const N: usize>(
    decoder: Option<&rlp::Rlp>,
) -> Result<[u8; N], DecoderError> {
    let raw_bytes_iter = decoder.ok_or(DecoderError::RlpIncorrectListLen)?.data()?;

    if raw_bytes_iter.len() != N {
        return Err(DecoderError::RlpIncorrectListLen);
    }

    let mut raw_bytes = [0u8; N];
    raw_bytes.copy_from_slice(raw_bytes_iter);
    Ok(raw_bytes)
}

pub(crate) fn hash_to_scalar(b: Vec<u8>) -> Scalar {
    let dst = vec![];
    let hash = blst::blst_scalar::hash_to(&b, &dst).unwrap();
    let mut ret = blst_fr::default();
    unsafe {
        blst_fr_from_scalar(&mut ret, &hash);
    }
    <blstrs::Scalar as From<blst_fr>>::from(ret)
}

// TODO MIT stuff
fn to_g1(g1: &blst_p1_affine) -> G1Affine {
    let mut res = [0u8; 96];
    unsafe { blst_p1_affine_serialize(res.as_mut_ptr(), g1) };
    G1Affine::from_uncompressed(&res).unwrap()
}

fn from_g1(g1: &G1Affine) -> blst_p1_affine {
    let mut p = blst_p1_affine::default();
    let result = unsafe { blst_p1_deserialize(&mut p, g1.to_compressed().as_ptr()) };
    if result != BLST_ERROR::BLST_SUCCESS {
        /*return match result {
            BLST_ERROR::BLST_POINT_NOT_IN_GROUP => Err(ParseError::InvalidSubgroup),
            _ => Err(ParseError::InvalidCompression),
        };*/
        println!("convert scalar error");
        panic!("decompress EC point error")
    }
    p
}

fn from_scalar(s: &Scalar) -> blst_scalar {
    (*s).into()
}

pub fn p1_from_affine(a: &blst_p1_affine) -> blst_p1 {
    unsafe {
        let mut p = blst_p1::default();
        blst_p1_from_affine(&mut p, a);
        p
    }
}

pub fn p1_to_affine(a: &blst_p1) -> blst_p1_affine {
    unsafe {
        let mut p = blst_p1_affine::default();
        blst_p1_to_affine(&mut p, a);
        p
    }
}

pub fn p1_mult(p: &blst_p1, s: &blst_scalar) -> blst_p1 {
    unsafe {
        let mut out = blst_p1::default();
        blst_p1_mult(&mut out, p, s.b.as_ptr(), 255);
        out
    }
}

pub fn p1s_mult_pippenger(bases: &[blst_p1_affine], scalars: &[blst_scalar]) -> blst_p1_affine {
    assert_eq!(bases.len(), scalars.len());
    if bases.is_empty() {
        // NOTE: Without this special case the `blst_p1s_mult_pippenger` will
        // SIGSEGV.
        println!("hey 0");
        return blst_p1_affine::default();
    }
    if bases.len() == 1 {
        // NOTE: Without this special case the `blst_p1s_mult_pippenger` will
        // SIGSEGV.
        let base = p1_from_affine(&bases[0]);
        let result = p1_mult(&base, &scalars[0]);
        println!("hey 1");
        return p1_to_affine(&result);
    }
    println!("hey moar");

    let npoints = bases.len();

    // Get vec of pointers to bases
    let points_ptrs = [bases.as_ptr(), ptr::null()];

    // Get vec of pointers to scalars
    assert_eq!(size_of::<blst_scalar>(), 32);
    let scalar_ptrs = [scalars.as_ptr(), ptr::null()];

    let scratch_size = unsafe { blst_p1s_mult_pippenger_scratch_sizeof(npoints) };
    let mut scratch = vec![limb_t::default(); scratch_size ];
    let mut msm_result = blst_p1::default();
    let mut ret = blst_p1_affine::default();
    unsafe {
        blst_p1s_tile_pippenger(
            &mut msm_result,
            points_ptrs.as_ptr(),
            npoints,
            scalar_ptrs.as_ptr().cast(),
            255,
            scratch.as_mut_ptr(),
        );
        blst_p1_to_affine(&mut ret, &msm_result);
    }

    ret
}

pub fn mult_pippenger(bases: &[G1Affine], scalars: &[Scalar]) -> G1Affine {
    let res = to_g1(&p1s_mult_pippenger(bases.iter().map(|e| from_g1(e)).collect::<Vec<blst_p1_affine>>().as_slice(),
                       scalars.iter().map(|s| from_scalar(s)).collect::<Vec<blst_scalar>>().as_slice()));


    //let res2= G1Projective::multi_exp(bases.iter().map(|e| e.into()).collect::<Vec<G1Projective>>().as_slice(), scalars);
    //println!("res={:?}, res2={:?}", res, G1Affine::from(res2));
    res

}

#[cfg(test)]
mod tests {
    use blstrs::{G1Affine, Scalar};
    use ff::Field;
    use pairing_lib::group::prime::PrimeCurveAffine;
    use rand::{distributions::Standard, Rng};

    use crate::helpers::hash_to_g2;

    use super::{chacha20_apply, elgamal_apply, lagrange_coeff};

    #[test]
    fn test_chacha_stream_cipher() {
        let input = [1u8; 281];
        let key = [2u8; 32];
        let ciphertext = chacha20_apply(&input, &key).unwrap();
        let plaintext = chacha20_apply(&ciphertext, &key).unwrap();
        assert_eq!(plaintext, input);
    }

    #[test]
    fn test_elgamal_cipher() {
        let input = [2u8; 32];
        let key = G1Affine::generator();
        let ciphertext = elgamal_apply(&input, &key);
        let plaintext = elgamal_apply(&ciphertext, &key);
        assert_eq!(plaintext, input);
    }

    #[test]
    fn test_hash_to_g2() {
        let rng = rand::thread_rng();
        let msg: Vec<u8> = rng.sample_iter(&Standard).take(1000).collect();
        let msg_end0: Vec<u8> = msg.iter().chain(b"end0").cloned().collect();
        let msg_end1: Vec<u8> = msg.iter().chain(b"end1").cloned().collect();

        assert_eq!(hash_to_g2(&[&msg]), hash_to_g2(&[&msg]));
        assert_ne!(hash_to_g2(&[&msg]), hash_to_g2(&[&msg_end0]));
        assert_ne!(hash_to_g2(&[&msg_end0]), hash_to_g2(&[&msg_end1]));
    }

    #[test]
    fn test_lagrange_coeff() {
        // f(x) = x + 1
        let x1 = Scalar::ONE;
        let x2 = Scalar::from(2u64);
        let y1 = x1 + Scalar::ONE;
        let y2 = x2 + Scalar::ONE;
        // evaluating l_j at 0
        let l1 = lagrange_coeff(&[x1, x2], &x1);
        let l2 = lagrange_coeff(&[x1, x2], &x2);
        let y0 = y1 * l1 + y2 * l2;
        assert_eq!(y0, Scalar::ONE);
    }
}
