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
}

#[derive(Serialize, Deserialize)]
pub struct SecretKeyShare {
    pub authority: u8,
    share: Scalar,
}

impl SecretKeyShare {
    pub fn public_key_share(&self) -> PublicKeyShare {
        PublicKeyShare {
            authority: self.authority,
            share: G1Affine::generator().mul(self.share).into(),
        }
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

#[cfg(test)]
pub mod sss {
    use blstrs::{G1Affine, Scalar};
    use ff::{Field, PrimeField};
    use pairing_lib::group::prime::PrimeCurveAffine;
    use rand::rngs::StdRng;
    use rand::SeedableRng;
    use std::ops::{AddAssign, Mul, MulAssign};

    use super::{PublicKeyShare, SecretKeyShare};

    pub struct KeygenResult {
        pub secret_key_shares: Vec<SecretKeyShare>,
        pub public_key_shares: Vec<PublicKeyShare>,
        pub master_public_key: G1Affine,
    }

    pub fn keygen(count: usize, threshold: usize, seed: u64) -> KeygenResult {
        let mut rng = StdRng::seed_from_u64(seed);
        let poly_coeff: Vec<Scalar> = (0..threshold + 1)
            .map(|_| Scalar::random(&mut rng))
            .collect();

        let master_public_key = G1Affine::generator().mul(poly_coeff[0]).into();

        let secret_key_shares: Vec<SecretKeyShare> = (0..count)
            .map(|authority| {
                let x = Scalar::from_u128((authority + 1) as u128);
                let mut share = poly_coeff[0];
                for coeff in poly_coeff.iter().skip(1) {
                    share.mul_assign(&x);
                    share.add_assign(coeff);
                }
                SecretKeyShare {
                    authority: authority as u8,
                    share,
                }
            })
            .collect();

        let public_key_shares = secret_key_shares
            .iter()
            .map(|sks| sks.public_key_share())
            .collect();

        KeygenResult {
            secret_key_shares,
            public_key_shares,
            master_public_key,
        }
    }
}

#[cfg(test)]
mod tests {
    use super::sss::{keygen, KeygenResult};

    #[test]
    fn test_sss_keygen() {
        let KeygenResult {
            master_public_key,
            public_key_shares,
            secret_key_shares,
        } = keygen(7, 4, 1);
    }
}
