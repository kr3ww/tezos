// SPDX-FileCopyrightText: 2018 POA Networks
// SPDX-FileCopyrightText: 2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

use std::ops::Mul;

use blstrs::{G1Affine, Scalar};
use ff::Field;
use pairing_lib::group::prime::PrimeCurveAffine;
use serde::{Deserialize, Serialize};
use zeroize::Zeroize;

#[derive(Debug, Serialize, Deserialize)]
pub struct PublicKeyShare {
    pub authority: u8,
    pub share: G1Affine,
    share_inv: G1Affine,
}

#[derive(Serialize, Deserialize)]
pub struct SecretKeyShare {
    pub authority: u8,
    share: Scalar,
}

impl PublicKeyShare {
    pub fn new(authority: u8, share: G1Affine) -> Self {
        Self {
            authority,
            share_inv: -share,
            share,
        }
    }

    pub fn inv(&self) -> &G1Affine {
        &self.share_inv
    }
}

impl SecretKeyShare {
    pub fn new(authority: u8, share: Scalar) -> Self {
        Self { authority, share }
    }

    pub fn public_key_share(&self) -> PublicKeyShare {
        PublicKeyShare::new(self.authority, G1Affine::generator().mul(self.share).into())
    }
}

impl Zeroize for SecretKeyShare {
    fn zeroize(&mut self) {
        self.share = Scalar::ZERO;
    }
}

impl Drop for SecretKeyShare {
    fn drop(&mut self) {
        self.zeroize();
    }
}

impl AsRef<Scalar> for SecretKeyShare {
    fn as_ref(&self) -> &Scalar {
        &self.share
    }
}

/// Secret Shamir Sharing
#[cfg(any(test, feature = "testing"))]
pub mod sss {
    use blstrs::{G1Affine, Scalar};
    use ff::{Field, PrimeField};
    use pairing_lib::group::prime::PrimeCurveAffine;
    use rand::rngs::StdRng;
    use rand::SeedableRng;
    use std::ops::Mul;

    use super::{PublicKeyShare, SecretKeyShare};

    pub struct KeygenResult {
        pub secret_key_shares: Vec<SecretKeyShare>,
        pub public_key_shares: Vec<PublicKeyShare>,
        pub master_public_key: G1Affine,
        pub secret_key: Scalar,
    }

    pub fn keygen(count: usize, threshold: usize, seed: u64) -> KeygenResult {
        let mut rng = StdRng::seed_from_u64(seed);
        let poly_coeff: Vec<Scalar> = (0..threshold).map(|_| Scalar::random(&mut rng)).collect();

        let secret_key = poly_coeff[0];
        let master_public_key = G1Affine::generator().mul(secret_key).into();

        let evaluate = |authority: usize| {
            let mut y = Scalar::ZERO;
            let mut x = Scalar::ONE;
            let j = Scalar::from_u128((authority + 1) as u128);
            for coeff in poly_coeff.iter() {
                y += x * coeff;
                x *= j;
            }
            SecretKeyShare::new(authority as u8, y)
        };

        let secret_key_shares: Vec<SecretKeyShare> = (0..count).map(evaluate).collect();
        let public_key_shares = secret_key_shares
            .iter()
            .map(|sks| sks.public_key_share())
            .collect();

        KeygenResult {
            secret_key_shares,
            public_key_shares,
            master_public_key,
            secret_key,
        }
    }
}

#[cfg(test)]
mod tests {
    use blstrs::Scalar;
    use ff::Field;

    use crate::helpers::lagrange_coeff;

    use super::sss::{keygen, KeygenResult};

    #[test]
    fn test_sss_keygen() {
        let KeygenResult {
            master_public_key: _,
            public_key_shares: _,
            secret_key_shares,
            secret_key,
        } = keygen(7, 4, 1);

        let mut res = Scalar::ZERO;
        let indices: Vec<Scalar> = [1u64, 2, 3, 4].iter().map(|x| Scalar::from(*x)).collect();
        for (j, share) in secret_key_shares.iter().take(4).enumerate() {
            let l = lagrange_coeff(&indices, Scalar::from((j + 1) as u64)).unwrap();
            res += l * share.as_ref();
        }

        assert_eq!(secret_key, res);
    }
}
