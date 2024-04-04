// SPDX-FileCopyrightText: 2023-2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

use std::ops::{Add, Mul, Sub};

use blsttc::{group::ff::Field, Fr, G1Affine, G1Projective};

use chacha20::{
    cipher::{errors::LoopError, NewCipher, StreamCipher},
    ChaCha20, Key, Nonce,
};
use primitive_types::H256;
use rand::{distributions::Standard, Rng, SeedableRng};
use rand_chacha::ChaChaRng;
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

// Calculate Lagrange coefficient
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
// pub(crate) fn combine_decryption_shares_unverified(
//     dsh: &[(u8, G1Affine)],
//     v: &[u8],
// ) -> Vec<u8> {
//     let mut indices: Vec<u8> = dsh.iter().map(|(i, _)| *i).collect();
//     indices.sort_unstable();

//     let points: Vec<G1Projective> = dsh.iter().map(|(_, a)| a.into()).collect();
//     let scalars: Vec<Fr> = dsh.iter().map(|(j, _)| lagrange_coefficient(&indices, *j)).collect();
//     let y = G1Projective::multi_exp(&points, &scalars);

//     let digest = sha3::Sha3_256::digest(&y.to_compressed()).into();
//     let rng = ChaChaRng::from_seed(digest);
//     let xor = |(a, b): (u8, &u8)| a ^ b;
//     rng.sample_iter(&Standard).zip(v).map(xor).collect()
// }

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

    let digest = sha3::Sha3_256::digest(&y.to_compressed()).into();
    let rng = ChaChaRng::from_seed(digest);
    let xor = |(a, b): (u8, &u8)| a ^ b;
    rng.sample_iter(&Standard).zip(v).map(xor).collect()
}

#[cfg(test)]
mod tests {
    use blsttc::{group::prime::PrimeCurveAffine, G1Affine};
    use itertools::Itertools;

    use crate::{
        crypto::combine_decryption_shares_unverified,
        test_utils::{decrypt_shares, keygen, pre_combine_key},
    };

    #[test]
    fn test_combine_decryption_shares_unverified() {
        let key = [1u8; 32];
        let (committee, sks) = keygen(4, 5, 7);

        // Encrypt key
        let mpk = sks.public_keys().public_key();
        let ciphertext = mpk.encrypt(&key);

        // Decrypt shares
        let (decryption_shares, shares) =
            decrypt_shares(&ciphertext, &sks, committee.size());
        let pre_combined_key = pre_combine_key(&ciphertext, &sks.public_keys(), shares);
        assert_eq!(pre_combined_key, key.to_vec());

        // Combine and decrypt key
        let mut combinations = decryption_shares
            .into_iter()
            .combinations(committee.threshold());
        let subset = combinations.next().expect("expected shares subset");
        let res = combine_decryption_shares_unverified(&subset, &ciphertext.1);

        // That's our key!
        assert_eq!(res, key.to_vec());
    }

    #[test]
    fn test_interpolate_two_sets_sharing_a_non_belonging_point_give_diff_results() {
        let key = [1u8; 32];
        let (_, sks) = keygen(4, 5, 7);

        // Encrypt key
        let mpk = sks.public_keys().public_key();
        let ciphertext = mpk.encrypt(&key);

        // Decrypt shares
        let (mut decryption_shares, _) = decrypt_shares(&ciphertext, &sks, 5);
        // Make invalid one, that is shared by both sets
        decryption_shares.0[0].raw_bytes = G1Affine::identity().to_uncompressed();

        // Combine and decrypt key
        let mut combinations = decryption_shares.into_iter().combinations(4);
        let subset1 = combinations.next().expect("expected shares subset");
        let subset2 = combinations.next().expect("expected shares subset");
        let res1 = combine_decryption_shares_unverified(&subset1, &ciphertext.1);
        let res2 = combine_decryption_shares_unverified(&subset2, &ciphertext.1);
        assert_ne!(res1, res2);
    }
}
