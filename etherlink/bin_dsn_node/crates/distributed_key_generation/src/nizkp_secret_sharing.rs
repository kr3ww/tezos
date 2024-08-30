// SPDX-FileCopyrightText: 2024 Nomadic Labs <contact@nomadic-labs.com>
//
// SPDX-License-Identifier: MIT

use std::fmt::Debug;
use std::marker::PhantomData;

#[cfg(feature = "random")]
use rand_core::{CryptoRng, RngCore};
use serde::Serialize;

use crate::bqf::{BinaryQuadraticForm, BQF};
use crate::cl_hsmq::power_f;
use crate::elliptic_curve::EllipticCurve;
use crate::wasm_z::Bignum;
use crate::z;
use crate::z::Z;

fn int_to_bignum<Z: crate::z::Z>(p0: &Z) -> Bignum {
    let (p0, sgn) = p0.to_bytes_be();

    Bignum::from_bytes_be(p0, sgn)
}

fn convert_bqf_z<Z: crate::z::Z + Clone + PartialEq + Debug>(p0: &BQF<Z>) -> BQF<Bignum> {
    BQF::new(
        &int_to_bignum(&p0.a()),
        &int_to_bignum(&p0.b()),
        &int_to_bignum(&p0.c()),
    )
}

#[derive(Serialize)]
pub(crate) struct Config<Z>
where
    Z: crate::z::Z + std::fmt::Debug + Clone,
{
    n: u32,
    threshold: u32,
    q: Z,
    discriminant: Z,
    generator_h: BQF<Z>,
    generator_f: BQF<Z>,
    _integer_type: PhantomData<Z>,
}

pub(crate) struct Witness<Z, S>
where
    Z: crate::z::Z,
    S: crate::scalar::Scalar + Clone,
{
    pub(crate) s: Vec<S>,
    pub(crate) r: Z,
}

fn vec_ec_tobytes<S, E, Z>(v: &[E], serializer: S) -> Result<S::Ok, S::Error>
where
    S: serde::Serializer,
    Z: crate::scalar::Scalar,
    E: EllipticCurve<Z>,
{
    let res = v.iter().flat_map(|e| e.to_bytes()).collect::<Vec<u8>>();

    serializer.serialize_bytes(&res)
}

#[derive(Serialize)]
pub struct Instance<Z, E, S>
where
    Z: crate::z::Z + std::fmt::Debug + Clone,
    E: EllipticCurve<S> + Clone,
    S: crate::scalar::Scalar,
{
    pub(crate) public_keys: Vec<BQF<Z>>,
    pub(crate) ciphertexts_common: BQF<Z>,
    pub(crate) ciphertexts: Vec<BQF<Z>>,
    #[serde(serialize_with = "vec_ec_tobytes")]
    pub(crate) polynomial_coefficients_commitments: Vec<E>,
    pub(crate) _scalar_type: PhantomData<S>,
    pub(crate) _int_type: PhantomData<Z>,
}

#[derive(Clone)]
pub(crate) struct Proof<Z, E, S>
where
    Z: crate::z::Z + std::fmt::Debug + Clone,
    E: EllipticCurve<S>,
    S: crate::scalar::Scalar,
{
    pub(crate) w: BQF<Z>,
    pub(crate) x: E,
    pub(crate) y: BQF<Z>,
    pub(crate) z_r: Z, // integer
    pub(crate) z_s: S, // scalar field
}

pub(crate) fn new<
    Z: crate::z::Z + std::fmt::Debug + Clone,
    E: EllipticCurve<S, Scalar = S> + std::clone::Clone,
    S: crate::scalar::Scalar + Clone,
>(
    n: u32,
    threshold: u32,
    q: Z,
    discriminant: Z,
    generator_h: BQF<Z>,
    generator_f: BQF<Z>,
) -> Config<Z> {
    Config {
        n,
        threshold,
        q,
        discriminant,
        generator_h,
        generator_f,
        _integer_type: Default::default(),
    }
}

#[cfg(feature = "random")]
pub(crate) fn prove<
    R: CryptoRng + RngCore,
    Z: z::Z + std::fmt::Debug + Clone + Serialize + PartialEq,
    RZ: crate::z::RandomZ<Z = Z>,
    E: EllipticCurve<S, Scalar = S> + std::clone::Clone,
    S: crate::scalar::Scalar + Clone + Debug,
>(
    config: &Config<Z>,
    instance: &Instance<Z, E, S>,
    witness: &Witness<Z, S>,
    rng: &mut R,
) -> Proof<Z, E, S> {
    // Generate random values
    let alpha = S::random(rng);
    let rho = RZ::sample_range(rng, &Z::zero(), &S::modulus_as_z()); // Adjusted range as per the TODO
    let w = config.generator_h.pow(&rho).reduce();

    // Calculate x
    let mut x = E::generator();
    x.mul_assign(&alpha);

    // Convert instance to Bignum
    let instance_bn = convert_instance_to_bignum(instance);

    // Compute gamma values
    let gamma_s = S::hash(bincode::serialize(&instance_bn).unwrap());
    let gamma_z = S::to_z(&gamma_s);

    // Compute powers of gamma_z
    let points = compute_gamma_powers(config.n as usize, &gamma_z);

    // Compute y
    let y = compute_y(config, instance, &points, &rho, &alpha);

    // Compute gamma_prime
    let gamma_prime_s = compute_gamma_prime_s(&gamma_z, &w, &x, &y);
    let gamma_prime_z = S::to_z(&gamma_prime_s);

    // Compute z_r and z_s
    let z_r = witness.r.mul(&gamma_prime_z).add(&rho);
    let z_s = compute_z_s::<Z, S, E>(witness, &gamma_s, &gamma_prime_s, &alpha);

    Proof { w, x, y, z_r, z_s }
}

fn convert_instance_to_bignum<Z, E, S>(instance: &Instance<Z, E, S>) -> Instance<Bignum, E, S>
where
    Z: z::Z + std::fmt::Debug + Clone + Serialize + PartialEq,
    E: EllipticCurve<S, Scalar = S> + std::clone::Clone,
    S: crate::scalar::Scalar + Clone + Debug,
{
    Instance {
        public_keys: instance.public_keys.iter().map(convert_bqf_z).collect(),
        ciphertexts_common: convert_bqf_z(&instance.ciphertexts_common),
        ciphertexts: instance.ciphertexts.iter().map(convert_bqf_z).collect(),
        polynomial_coefficients_commitments: instance.polynomial_coefficients_commitments.clone(),
        _scalar_type: Default::default(),
        _int_type: Default::default(),
    }
}

fn compute_gamma_powers<Z>(n: usize, gamma_z: &Z) -> Vec<Z>
where
    Z: z::Z + std::fmt::Debug + Clone + Serialize + PartialEq,
{
    let mut gamma_pow = Z::from(1);
    (0..n)
        .map(|_| {
            gamma_pow = gamma_pow.mul(gamma_z);
            gamma_pow.clone()
        })
        .collect()
}

fn compute_y<Z, E, S>(
    config: &Config<Z>,
    instance: &Instance<Z, E, S>,
    points: &[Z],
    rho: &Z,
    alpha: &S,
) -> BQF<Z>
where
    Z: z::Z + std::fmt::Debug + Clone + Serialize + PartialEq,
    E: EllipticCurve<S, Scalar = S> + std::clone::Clone,
    S: crate::scalar::Scalar + Clone + Debug,
{
    let y_base = BQF::multiexp(&instance.public_keys, points);
    let y_exponent = power_f(
        &config.generator_f,
        &config.discriminant,
        &config.q,
        &S::to_z(alpha),
    );
    y_base.pow(rho).compose(&y_exponent)
}

fn compute_gamma_prime_s<Z, E, S>(gamma_z: &Z, w: &BQF<Z>, x: &E, y: &BQF<Z>) -> S
where
    Z: z::Z + std::fmt::Debug + Clone + Serialize + PartialEq,
    E: EllipticCurve<S, Scalar = S> + std::clone::Clone,
    S: crate::scalar::Scalar + Clone + Debug,
{
    let mut b: Vec<u8> = vec![];
    b.append(&mut int_to_bignum(gamma_z).to_bytes_be().0);
    b.append(&mut bincode::serialize(&convert_bqf_z(w)).unwrap());
    b.append(&mut x.to_bytes());
    b.append(&mut bincode::serialize(&convert_bqf_z(y)).unwrap());
    S::hash(b)
}

fn compute_z_s<Z, S, E>(witness: &Witness<Z, S>, gamma_s: &S, gamma_prime_s: &S, alpha: &S) -> S
where
    Z: z::Z + std::fmt::Debug + Clone + Serialize + PartialEq,
    E: EllipticCurve<S, Scalar = S> + std::clone::Clone,
    S: crate::scalar::Scalar + Clone + Debug,
{
    let mut gamma_pow = gamma_s.clone();
    let mut z_s = witness
        .s
        .clone()
        .into_iter()
        .fold(S::zero(), |mut acc, mut s| {
            s.mul_assign(&gamma_pow);
            gamma_pow.mul_assign(gamma_s);
            acc.add_assign(&s);
            acc
        });
    z_s.mul_assign(gamma_prime_s);
    z_s.add_assign(alpha);
    z_s
}

pub(crate) fn verify<
    Z: crate::z::Z + std::fmt::Debug + Clone + Serialize + PartialEq,
    E: EllipticCurve<S, Scalar = S> + std::clone::Clone,
    S: crate::scalar::Scalar + Clone + Debug,
>(
    config: &Config<Z>,
    instance: &Instance<Z, E, S>,
    proof: &Proof<Z, E, S>,
) -> bool {
    // Convert instance to Bignum
    let instance_bn = convert_instance_to_bignum(instance);

    // Compute gamma values
    let gamma_s = S::hash(bincode::serialize(&instance_bn).unwrap());
    let gamma_z = S::to_z(&gamma_s);

    // Compute gamma_prime
    let gamma_prime_s = compute_gamma_prime_s(&gamma_z, &proof.w, &proof.x, &proof.y);
    let gamma_prime_z = S::to_z(&gamma_prime_s);

    // Verify first equation: w * instance.ciphertexts_common^gamma_prime_z == generator_h^z_r
    let lhs = proof
        .w
        .compose(&instance.ciphertexts_common.pow(&gamma_prime_z))
        .reduce();
    let rhs = config.generator_h.pow(&proof.z_r).reduce();
    if !lhs.equals(&rhs) {
        return false;
    }

    // Verify second equation: multiexp(instance.polynomial_coefficients_commitments, scalars) * gamma_prime_s + x == generator * z_s
    let scalars = compute_scalars(config, instance, &gamma_s);
    let mut lhs = E::multiexp(&instance.polynomial_coefficients_commitments, &scalars);
    lhs.mul_assign(&gamma_prime_s);
    lhs.add_assign(&proof.x);

    let mut rhs = E::generator();
    rhs.mul_assign(&proof.z_s);
    if !lhs.equals(&rhs) {
        return false;
    }

    // Verify third equation: multiexp(instance.ciphertexts, points)^gamma_prime_z * proof.y == multiexp(instance.public_keys, points)^proof.z_r * f^z_s
    let points = compute_gamma_powers(config.n as usize, &gamma_z);

    let lhs = BQF::multiexp(&instance.ciphertexts, &points)
        .pow(&gamma_prime_z)
        .reduce()
        .compose(&proof.y.reduce());

    let mut rhs = BQF::multiexp(&instance.public_keys, &points);
    let f_pow = power_f(
        &config.generator_f,
        &config.discriminant,
        &config.q,
        &S::to_z(&proof.z_s),
    );
    rhs = rhs.pow(&proof.z_r).compose(&f_pow);

    lhs.equals(&rhs)
}

fn compute_scalars<Z, S, E>(config: &Config<Z>, instance: &Instance<Z, E, S>, gamma_s: &S) -> Vec<S>
where
    Z: z::Z + std::fmt::Debug + Clone + Serialize + PartialEq,
    E: EllipticCurve<S, Scalar = S> + std::clone::Clone,
    S: crate::scalar::Scalar + Clone + Debug,
{
    instance
        .polynomial_coefficients_commitments
        .clone()
        .into_iter()
        .enumerate()
        .map(|(j, _)| {
            (1..=config.n).fold(S::zero(), |mut acc, i| {
                let mut pow_gamma = gamma_s.pow(i as u64);
                pow_gamma.mul_assign(&S::from(i.pow(j as u32) as u64));
                acc.add_assign(&pow_gamma);
                acc
            })
        })
        .collect()
}
