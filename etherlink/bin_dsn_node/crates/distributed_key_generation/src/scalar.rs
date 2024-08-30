// SPDX-FileCopyrightText: 2024 Nomadic Labs <contact@nomadic-labs.com>
//
// SPDX-License-Identifier: MIT

use crate::z;
use blst::{blst_fr, blst_fr_from_scalar};
use ff::Field;
use ff::PrimeField;
use rand::RngCore;

const DOMAIN_SEPARATOR_TAG: &[u8; 35] = b"TEZOS_NIDKG_V1_BLS12_381_SCALAR_DST";

pub trait Scalar {
    #[cfg(feature = "random")]
    fn random<R: RngCore>(rng: &mut R) -> Self;

    fn add_assign(&mut self, rhs: &Self);

    fn mul_assign(&mut self, rhs: &Self);

    fn pow(&self, exp: u64) -> Self;

    fn modulus_as_z<Z: z::Z>() -> Z;

    fn to_z<Z: z::Z>(&self) -> Z;

    fn from_bytes_be(_: Vec<u8>) -> Self;

    fn sqr(&self) -> Self;

    fn zero() -> Self;

    fn from(n: u64) -> Self;

    fn hash(b: Vec<u8>) -> Self;
}

impl crate::scalar::Scalar for blstrs::Scalar {
    #[cfg(feature = "random")]
    fn random<R: RngCore + rand_core::RngCore>(rng: &mut R) -> Self {
        <blstrs::Scalar as Field>::random(rng)
    }

    fn add_assign(&mut self, rhs: &Self) {
        *self += rhs
    }

    fn mul_assign(&mut self, rhs: &Self) {
        *self *= rhs
    }

    fn pow(&self, exp: u64) -> Self {
        <blstrs::Scalar as Field>::pow(self, [exp])
    }

    fn modulus_as_z<Z: z::Z>() -> Z {
        Z::from_string(&blstrs::Scalar::MODULUS[2..], 16)
    }

    fn to_z<Z: z::Z>(&self) -> Z {
        Z::from_bytes_be(self.to_bytes_be().to_vec(), true)
    }

    fn from_bytes_be(b: Vec<u8>) -> Self {
        assert!(b.len() <= 32, "Input byte array is too long");
        let mut padded = [0u8; 32];
        padded[32 - b.len()..].copy_from_slice(&b);
        Self::from_bytes_be(&padded).unwrap()
    }

    fn sqr(&self) -> Self {
        self.square()
    }

    fn zero() -> Self {
        blstrs::Scalar::ZERO
    }

    fn from(n: u64) -> Self {
        <blstrs::Scalar as From<u64>>::from(n)
    }

    fn hash(b: Vec<u8>) -> Self {
        let hash = blst::blst_scalar::hash_to(&b, DOMAIN_SEPARATOR_TAG).unwrap();
        let mut ret = blst::blst_fr::default();
        unsafe {
            blst_fr_from_scalar(&mut ret, &hash);
        }
        <blstrs::Scalar as From<blst_fr>>::from(ret)
    }
}
