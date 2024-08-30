// SPDX-FileCopyrightText: 2024 Nomadic Labs <contact@nomadic-labs.com>
//
// SPDX-License-Identifier: MIT

use group::Group;

pub trait EllipticCurve<S>
where
    S: crate::scalar::Scalar,
{
    type Scalar;

    fn generator() -> Self;

    fn add_assign(&mut self, other: &Self);

    fn mul_assign(&mut self, scalar: &Self::Scalar);

    fn to_bytes(&self) -> Vec<u8>;

    fn equals(&self, other: &Self) -> bool;

    // neutral element
    fn zero() -> Self;

    fn multiexp(points: &Vec<Self>, scalars: &Vec<Self::Scalar>) -> Self
    where
        Self: Sized;
}

impl<S> EllipticCurve<S> for blstrs::G1Projective
where
    S: crate::scalar::Scalar,
{
    type Scalar = blstrs::Scalar;

    fn generator() -> Self {
        group::Group::generator()
    }

    fn add_assign(&mut self, other: &Self) {
        *self += other
    }

    fn mul_assign(&mut self, scalar: &Self::Scalar) {
        *self *= scalar;
    }

    fn to_bytes(&self) -> Vec<u8> {
        self.to_compressed().to_vec()
    }

    fn equals(&self, other: &Self) -> bool {
        self.eq(other)
    }

    fn zero() -> Self {
        blstrs::G1Projective::identity()
    }

    fn multiexp(points: &Vec<Self>, scalars: &Vec<Self::Scalar>) -> Self {
        // TODO check if blst::blst_p1s_mult_pippenger() improves perf
        blstrs::G1Projective::multi_exp(points, scalars)
    }
}
