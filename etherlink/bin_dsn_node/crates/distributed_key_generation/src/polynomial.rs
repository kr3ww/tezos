// SPDX-FileCopyrightText: 2024 Nomadic Labs <contact@nomadic-labs.com>
//
// SPDX-License-Identifier: MIT

use rand_core::{CryptoRng, RngCore};

pub trait Polynomial<S>
where
    S: crate::scalar::Scalar,
{
    type Scalar;

    #[cfg(feature = "random")]
    fn random<R: RngCore + CryptoRng>(rng: &mut R, degree: usize) -> Self;

    fn set_coefficient(&mut self, index: usize, scalar: &Self::Scalar);

    fn evaluate(&self, point: &Self::Scalar) -> Self::Scalar;

    fn coefficients(&self) -> Vec<Self::Scalar>;
}

impl<S> Polynomial<S> for Vec<blstrs::Scalar>
where
    S: crate::scalar::Scalar,
{
    type Scalar = blstrs::Scalar;

    #[cfg(feature = "random")]
    fn random<R: RngCore + CryptoRng>(rng: &mut R, degree: usize) -> Self {
        //vec![<blstrs::Scalar as Field>::random(rng); degree + 1]
        (0..=degree)
            .map(|_| crate::scalar::Scalar::random(rng))
            .collect()
    }

    fn set_coefficient(&mut self, index: usize, scalar: &Self::Scalar) {
        self[index] = *scalar
    }

    fn evaluate(&self, point: &Self::Scalar) -> Self::Scalar {
        // with Horner's method
        let mut result = crate::scalar::Scalar::zero();
        for coef in self.iter().rev() {
            result = result * point + coef;
        }
        result
    }

    fn coefficients(&self) -> Vec<Self::Scalar> {
        self.clone()
    }
}
