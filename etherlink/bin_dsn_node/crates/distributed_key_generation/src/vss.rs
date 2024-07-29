// SPDX-FileCopyrightText: 2024 Nomadic Labs <contact@nomadic-labs.com>
//
// SPDX-License-Identifier: MIT

use std::fmt::Debug;

use blst::{blst_fr, blst_fr_from_scalar};
use ff::{Field, PrimeField};
use group::Group;
#[cfg(feature = "random")]
use rand_core::{CryptoRng, RngCore};
#[cfg(feature = "gmp")]
use rug::Integer;
use serde::Serialize;

use crate::bqf::BinaryQuadraticForm;
use crate::bqf::BQF;
use crate::cl_hsmq::ClHSMq;
use crate::wasm_z::Bignum;
use crate::z;
use crate::z::Z;

pub(crate) fn int_to_bignum<Z: crate::z::Z>(p0: &Z) -> Bignum {
    let (p0, sgn) = p0.to_bytes_be();
    let mut res = Bignum::from_bytes_be(p0, sgn);
    res
}

#[cfg(feature = "gmp")]
pub(crate) fn convert_bqf(p0: &BQF<Integer>) -> BQF<Bignum> {
    BQF::new(
        &int_to_bignum(&p0.a()),
        &int_to_bignum(&p0.b()),
        &int_to_bignum(&p0.c()),
    )
}

pub(crate) fn convert_bqf_z<Z: crate::z::Z + Clone + PartialEq + Debug>(
    p0: &BQF<Z>,
) -> BQF<Bignum> {
    BQF::new(
        &int_to_bignum(&p0.a()),
        &int_to_bignum(&p0.b()),
        &int_to_bignum(&p0.c()),
    )
}

#[cfg(feature = "gmp")]
pub(crate) fn convert_bqf2(p0: &BQF<Bignum>) -> BQF<Integer> {
    let a = Bignum::to_bytes_be(&p0.a());
    let b = Bignum::to_bytes_be(&p0.b());
    let c = Bignum::to_bytes_be(&p0.c());
    BQF::new(
        &Integer::from_bytes_be(a.0, a.1),
        &Integer::from_bytes_be(b.0, b.1),
        &Integer::from_bytes_be(c.0, c.1),
    )
}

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

impl Scalar for blstrs::Scalar {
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
        <blstrs::Scalar as Field>::pow(self, &[exp])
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
        blstrs::Scalar::ZERO.clone()
    }

    fn from(n: u64) -> Self {
        <blstrs::Scalar as From<u64>>::from(n)
    }

    fn hash(b: Vec<u8>) -> Self {
        let dst = vec![];
        let hash = unsafe { blst::blst_scalar::hash_to(&b, &dst).unwrap() };
        let mut ret = blst::blst_fr::default();
        unsafe {
            blst_fr_from_scalar(&mut ret, &hash);
        }
        <blstrs::Scalar as From<blst_fr>>::from(ret)
    }
}

pub trait EllipticCurve<S>
where
    S: Scalar,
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
    S: Scalar,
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

mod ProofOfCorrectSharing {
    use std::fmt::Debug;
    use std::marker::PhantomData;

    #[cfg(feature = "random")]
    use rand_core::{CryptoRng, RngCore};
    use serde::Serialize;

    use crate::bqf::{BinaryQuadraticForm, BQF};
    use crate::cl_hsmq::power_f;
    use crate::vss::{convert_bqf_z, int_to_bignum};
    use crate::vss::{EllipticCurve, Scalar};
    use crate::wasm_z::Bignum;
    use crate::z;
    use crate::z::Z;

    #[derive(Serialize)]
    pub(crate) struct Config<Z>
    where
        Z: crate::z::Z + std::fmt::Debug + Clone,
    {
        n: u32,
        threshold: u32,
        q: Z,
        discriminant: Z,
        generator_H: BQF<Z>,
        generator_F: BQF<Z>,
        _integer_type: PhantomData<Z>,
    }

    pub(crate) struct Witness<Z, S>
    where
        Z: crate::z::Z,
        S: Scalar + Clone,
    {
        pub(crate) s: Vec<S>,
        pub(crate) r: Z,
    }

    fn vec_ec_tobytes<S, E, Z>(v: &Vec<E>, serializer: S) -> Result<S::Ok, S::Error>
    where
        S: serde::Serializer,
        Z: Scalar,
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
        S: Scalar,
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
        S: Scalar,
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
        S: Scalar + Clone,
    >(
        n: u32,
        threshold: u32,
        q: Z,
        discriminant: Z,
        generator_H: BQF<Z>,
        generator_F: BQF<Z>,
    ) -> Config<Z> {
        Config {
            n,
            threshold,
            q,
            discriminant,
            generator_H,
            generator_F,
            _integer_type: Default::default(),
        }
    }

    #[cfg(feature = "random")]
    pub(crate) fn prove<
        R: CryptoRng + RngCore,
        Z: z::Z + std::fmt::Debug + Clone + Serialize + PartialEq,
        RZ: crate::z::RandomZ<Z = Z>,
        E: EllipticCurve<S, Scalar = S> + std::clone::Clone,
        S: Scalar + Clone + Debug,
        F: FnOnce(&Z) -> Bignum,
    >(
        config: &Config<Z>,
        instance: &Instance<Z, E, S>,
        witness: &Witness<Z, S>,
        f: F,
        rng: &mut R,
    ) -> Proof<Z, E, S> {
        let alpha = S::random(rng);
        let rho = RZ::sample_range(rng, &Z::zero(), &S::modulus_as_z()); // TODO correct range
        let w = config.generator_H.pow(&rho).reduce();

        let mut x = E::generator();
        x.mul_assign(&alpha);

        let instance_bn: Instance<Bignum, E, S> = Instance {
            public_keys: instance
                .public_keys
                .iter()
                .map(|e| convert_bqf_z(e))
                .collect(),
            ciphertexts_common: convert_bqf_z(&instance.ciphertexts_common),
            ciphertexts: instance
                .ciphertexts
                .iter()
                .map(|e| convert_bqf_z(e))
                .collect(),
            polynomial_coefficients_commitments: instance
                .polynomial_coefficients_commitments
                .clone(),
            _scalar_type: Default::default(),
            _int_type: Default::default(),
        };

        let gamma_h = bincode::serialize(&instance_bn).unwrap();
        let gamma_s = S::hash(gamma_h);
        println!("gamma_s prove={:?}", gamma_s);
        let gamma_z: Z = S::to_z(&gamma_s);
        let mut gamma_pow = Z::from(1); //gamma_z.clone();

        let points: Vec<Z> = (0..config.n)
            .map(|_| {
                gamma_pow = gamma_pow.mul(&gamma_z);
                gamma_pow.clone()
            })
            .collect();

        let y: BQF<Z> = BQF::multiexp(&instance.public_keys, &points)
            .pow(&rho)
            .compose(&power_f(
                &config.generator_F,
                &config.discriminant,
                &config.q,
                &S::to_z(&alpha),
            ));

        println!("y={:?}", y);

        let mut b: Vec<u8> = vec![];
        b.append(&mut int_to_bignum(&gamma_z).to_bytes_be().0);
        b.append(&mut bincode::serialize(&convert_bqf_z(&w)).unwrap());
        b.append(&mut x.to_bytes());
        b.append(&mut bincode::serialize(&convert_bqf_z(&y)).unwrap());

        let gamma_prime_s = S::hash(b);
        println!("gamma_prime_s prove={:?}", gamma_prime_s);
        let gamma_prime_z = S::to_z(&gamma_prime_s);

        let z_r = witness.r.mul(&gamma_prime_z).add(&rho);
        let mut gamma_pow = gamma_s.clone();

        let mut z_s = witness
            .s
            .clone()
            .into_iter()
            .fold(S::zero(), |mut acc, mut s| {
                s.mul_assign(&gamma_pow);
                gamma_pow.mul_assign(&gamma_s);
                acc.add_assign(&s);
                acc
            });
        z_s.mul_assign(&gamma_prime_s);
        z_s.add_assign(&alpha);

        Proof { w, x, y, z_r, z_s }
    }

    pub(crate) fn verify<
        Z: crate::z::Z + std::fmt::Debug + Clone + Serialize + PartialEq,
        E: EllipticCurve<S, Scalar = S> + std::clone::Clone,
        S: Scalar + Clone + Debug,
    >(
        config: &Config<Z>,
        instance: &Instance<Z, E, S>,
        proof: &Proof<Z, E, S>,
    ) -> bool {
        println!("in verif");
        let mut b = vec![];

        let instance_bn: Instance<Bignum, E, S> = Instance {
            public_keys: instance
                .public_keys
                .iter()
                .map(|e| convert_bqf_z(e))
                .collect(),
            ciphertexts_common: convert_bqf_z(&instance.ciphertexts_common),
            ciphertexts: instance
                .ciphertexts
                .iter()
                .map(|e| convert_bqf_z(e))
                .collect(),
            polynomial_coefficients_commitments: instance
                .polynomial_coefficients_commitments
                .clone(),
            _scalar_type: Default::default(),
            _int_type: Default::default(),
        };
        b.append(&mut bincode::serialize(&instance_bn).unwrap());

        let gamma_s = S::hash(b);
        println!("gamma_s verify={:?}", gamma_s);
        let gamma_z: Z = S::to_z(&gamma_s);

        // TODO refactor
        let mut b: Vec<u8> = vec![];
        // number is positive
        b.append(&mut int_to_bignum(&gamma_z).to_bytes_be().0);
        b.append(&mut bincode::serialize(&convert_bqf_z(&proof.w)).unwrap());
        b.append(&mut proof.x.to_bytes());
        b.append(&mut bincode::serialize(&convert_bqf_z(&proof.y)).unwrap());

        let gamma_prime_s = S::hash(b);
        println!("gamma_prime_s verify={:?}", gamma_prime_s);
        let gamma_prime_z = S::to_z(&gamma_prime_s);

        let lhs = proof
            .w
            .compose(&instance.ciphertexts_common.pow(&gamma_prime_z))
            .reduce();

        println!("computed lhs");
        let rhs = config.generator_H.pow(&proof.z_r).reduce();
        println!("computed rhs");
        if !lhs.equals(&rhs) {
            return false;
        }

        println!("past first check");

        let scalars = instance
            .polynomial_coefficients_commitments
            .clone()
            .into_iter()
            .enumerate()
            .map(|(j, mut a_j)| {
                (1..=config.n).fold(S::zero(), |mut acc, i| {
                    let mut pow_gamma = gamma_s.pow(i as u64);
                    pow_gamma.mul_assign(&S::from(i.pow(j as u32) as u64));
                    acc.add_assign(&pow_gamma);
                    acc
                })
            })
            .collect();

        let mut lhs = E::multiexp(&instance.polynomial_coefficients_commitments, &scalars);
        lhs.mul_assign(&gamma_prime_s);
        lhs.add_assign(&proof.x);

        let mut rhs = E::generator();
        rhs.mul_assign(&proof.z_s);
        if !lhs.equals(&rhs) {
            return false;
        }

        println!("past second check");

        // TODO multi exponentiation are the bottleneck here: use Pippenger
        // abstracted Pippenger so that it can be instantiated with elliptic curves & binary quadratic forms
        // see https://github.com/hsaleemsupra/cgdkg_artifact/blob/master/classgroup/src/nidkg_zk_share.rs#L334
        // and https://github.com/wborgeaud/python-pippenger/blob/master/pippenger.pdf
        // and https://www.youtube.com/watch?v=Bl5mQA7UL2I
        // and https://github.com/AztecProtocol/barretenberg/blob/master/cpp/src/barretenberg/ecc/pippenger.md
        // and https://github.com/AztecProtocol/barretenberg/tree/master/cpp/src/barretenberg/ecc/scalar_multiplication
        // and https://docs.zkproof.org/pages/standards/accepted-workshop3/proposal-turbo_plonk.pdf
        // and https://github.com/privacy-scaling-explorations/halo2curves/pull/29
        // and https://github.com/privacy-scaling-explorations/halo2/pull/40
        // TODO start by porting https://github.com/hsaleemsupra/cgdkg_artifact/blob/master/supra-bicycl/c_lib/bicycl/qfi.inl#L1501
        let mut gamma_pow = Z::from(1);

        // TODO check the cost of this loop and see if it can be cached
        let points: Vec<Z> = (0..config.n)
            .map(|_| {
                gamma_pow = gamma_pow.mul(&gamma_z);
                gamma_pow.clone()
            })
            .collect();

        println!("computing lhs...");

        println!("ciphertexts={:?}", instance.ciphertexts);
        println!("points={:?}", points);
        let mut lhs = BQF::multiexp(&instance.ciphertexts, &points);

        println!("pow lhs {:?}...", lhs);
        lhs = lhs.pow(&gamma_prime_z).reduce();
        println!("compose lhs={:?}... {:?}", lhs, proof.y);
        lhs = lhs.compose(&proof.y.reduce());

        println!("lhs3 computed");

        let mut rhs = BQF::multiexp(&instance.public_keys, &points);
        let f_pow = power_f(
            &config.generator_F,
            &config.discriminant,
            &config.q,
            &S::to_z(&proof.z_s),
        );
        rhs = rhs.pow(&proof.z_r).compose(&f_pow);

        println!("rhs3 computed");
        if !lhs.equals(&rhs) {
            return false;
        }

        println!("past third check");
        true
    }
}

pub trait Polynomial<S>
where
    S: Scalar,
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
    S: Scalar,
{
    type Scalar = blstrs::Scalar;

    #[cfg(feature = "random")]
    fn random<R: RngCore + CryptoRng>(rng: &mut R, degree: usize) -> Self {
        //vec![<blstrs::Scalar as Field>::random(rng); degree + 1]
        (0..=degree).map(|_| Scalar::random(rng)).collect()
    }

    fn set_coefficient(&mut self, index: usize, scalar: &Self::Scalar) {
        self[index] = *scalar
    }

    fn evaluate(&self, point: &Self::Scalar) -> Self::Scalar {
        // with Horner's method
        let mut result = Scalar::zero();
        for coef in self.iter().rev() {
            result = result * point + coef;
        }
        result
    }

    fn coefficients(&self) -> Vec<Self::Scalar> {
        self.clone()
    }
}

pub mod VerifiableSecretSharingPrimitives {
    use std::fmt::Debug;

    #[cfg(feature = "random")]
    use rand_core::{CryptoRng, RngCore};
    use serde::Serialize;

    use crate::bqf::{BinaryQuadraticForm, BQF};
    use crate::cl_hsmq::{ClHSMq, ClHSMqInstance};
    use crate::vss::ProofOfCorrectSharing::Proof;
    use crate::vss::{EllipticCurve, Polynomial, ProofOfCorrectSharing, Scalar};
    use crate::wasm_z::Bignum;
    #[cfg(feature = "random")]
    use crate::z::RandomZ;

    #[cfg(feature = "random")]
    pub fn share<
        R: RngCore + CryptoRng,
        Z: crate::z::Z + std::fmt::Debug + Clone,
        E: EllipticCurve<S, Scalar = S> + Clone,
        S: Scalar + Clone + Debug,
        P: Polynomial<S, Scalar = S> + Debug,
    >(
        rng: &mut R,
        n: usize,
        threshold: usize,
        s: &S,
    ) -> (Vec<S>, Vec<E>) {
        let mut p = P::random(rng, threshold);
        p.set_coefficient(0, s);
        let s_i = (1..=n).map(|x| p.evaluate(&S::from(x as u64))).collect();
        let cmt = p
            .coefficients()
            .iter()
            .take(threshold + 1)
            .map(|c| {
                let mut g = E::generator();
                g.mul_assign(c);
                g
            })
            .collect();
        (s_i, cmt)
    }

    #[cfg(feature = "random")]
    pub fn encrypt<
        R: RngCore + CryptoRng,
        Z: crate::z::Z + std::fmt::Debug + Clone + Serialize + std::cmp::PartialEq,
        RZ: crate::z::RandomZ<Z = Z>,
        E: EllipticCurve<S, Scalar = S> + Clone,
        S: Scalar + Clone + Debug,
        P: Polynomial<S, Scalar = S>,
        F: FnOnce(&Z) -> Bignum,
    >(
        rng: &mut R,
        enc_scheme: &ClHSMqInstance<Z, BQF<Z>>,
        pocs_config: &ProofOfCorrectSharing::Config<Z>,
        cmt: &Vec<E>,
        shares: &Vec<S>,
        pub_keys: &Vec<BQF<Z>>,
        f: F,
    ) -> (BQF<Z>, Vec<BQF<Z>>, ProofOfCorrectSharing::Proof<Z, E, S>) {
        let (common, encryptions, r) = enc_scheme.encrypt_batch::<R, RZ>(
            pub_keys,
            &shares.iter().map(|s| s.to_z()).collect::<Vec<Z>>(),
            rng,
        );
        let instance = ProofOfCorrectSharing::Instance {
            public_keys: pub_keys.clone(),
            ciphertexts_common: common.clone(),
            ciphertexts: encryptions.clone(),
            polynomial_coefficients_commitments: cmt.clone(),
            _scalar_type: Default::default(),
            _int_type: Default::default(),
        };
        let witness = ProofOfCorrectSharing::Witness {
            s: shares.clone(),
            r,
        };
        let proof: Proof<Z, E, S> = ProofOfCorrectSharing::prove::<R, Z, RZ, E, S, _>(
            pocs_config,
            &instance,
            &witness,
            f,
            rng,
        );

        (common, encryptions, proof)
    }

    pub fn verify<
        Z: crate::z::Z + std::fmt::Debug + Clone + Serialize + std::cmp::PartialEq,
        E: EllipticCurve<S, Scalar = S> + Clone,
        S: Scalar + Clone + Debug,
        P: Polynomial<S, Scalar = S>,
    >(
        pocs_config: &ProofOfCorrectSharing::Config<Z>,
        cmt: &Vec<E>,
        common_enc: &BQF<Z>,
        enc_shares: &Vec<BQF<Z>>,
        pub_keys: &Vec<BQF<Z>>,
        proof: &Proof<Z, E, S>,
    ) -> bool {
        let instance = ProofOfCorrectSharing::Instance {
            public_keys: pub_keys.clone(),
            ciphertexts_common: common_enc.clone(),
            ciphertexts: enc_shares.clone(),
            polynomial_coefficients_commitments: cmt.clone(),
            _scalar_type: Default::default(),
            _int_type: Default::default(),
        };
        ProofOfCorrectSharing::verify(pocs_config, &instance, &proof)
    }

    #[cfg(feature = "random")]
    pub fn decrypt<
        Z: crate::z::Z + std::fmt::Debug + Clone + std::cmp::PartialEq,
        E: EllipticCurve<S, Scalar = S> + Clone,
        S: Scalar + Clone,
        P: Polynomial<S, Scalar = S>,
    >(
        enc_scheme: &ClHSMqInstance<Z, BQF<Z>>,
        sk: &Z,
        common_enc: &BQF<Z>,
        enc_share: &BQF<Z>,
    ) -> S {
        // number is positive
        S::from_bytes_be(
            Z::to_bytes_be(&enc_scheme.decrypt(sk, &(common_enc.clone(), enc_share.clone()))).0,
        )
    }

    pub fn verify_commitment<
        Z: crate::z::Z + std::fmt::Debug + Clone,
        E: EllipticCurve<S, Scalar = S> + Clone,
        S: Scalar + Clone,
        P: Polynomial<S, Scalar = S>,
    >(
        cmt: &Vec<E>,
        share_index: usize,
        share: &S,
    ) -> bool {
        let mut lhs = E::generator();
        lhs.mul_assign(share);

        let rhs = cmt
            .clone()
            .into_iter()
            .enumerate()
            .fold(E::zero(), |acc, (j, mut a_j)| {
                a_j.mul_assign(&S::from(share_index.pow(j as u32) as u64));
                a_j.add_assign(&acc);
                a_j
            });

        lhs.equals(&rhs)
    }
}

pub mod NIVSS {
    use std::fmt::Debug;

    #[cfg(feature = "random")]
    use rand_core::{CryptoRng, RngCore};
    use serde::Serialize;

    use crate::bqf::{BinaryQuadraticForm, BQF};
    use crate::cl_hsmq::{ClHSMq, ClHSMqInstance, SecurityLevel};
    use crate::vss::{
        EllipticCurve, Polynomial, ProofOfCorrectSharing, Scalar, VerifiableSecretSharingPrimitives,
    };
    use crate::wasm_z::Bignum;

    pub struct InitialConfig<Z>
    where
        Z: crate::z::Z + std::fmt::Debug + Clone + std::cmp::PartialEq,
    {
        pub(crate) n: usize,
        pub(crate) threshold: usize,
        pub(crate) security_level: SecurityLevel,
        pub(crate) q: Z,
        pub(crate) encryption_scheme: ClHSMqInstance<Z, BQF<Z>>,
        pub(crate) index: usize,
    }

    pub struct Config<Z>
    where
        Z: crate::z::Z + std::fmt::Debug + Clone + Serialize + std::cmp::PartialEq,
    {
        pub(crate) public_parameters: PublicParameters<Z>,
        pub(crate) index: usize,
        pub(crate) public_key: BQF<Z>,
        pub(crate) secret_key: Z,
    }

    #[derive(Clone)]
    pub struct PublicParameters<Z>
    where
        Z: crate::z::Z + std::fmt::Debug + Clone + Serialize + std::cmp::PartialEq,
    {
        pub(crate) n: usize,
        pub(crate) threshold: usize,
        pub(crate) public_keys: Vec<BQF<Z>>,
        pub(crate) security_level: SecurityLevel,
        pub(crate) q: Z,
        pub(crate) discriminant: Z,
        pub(crate) encryption_scheme: ClHSMqInstance<Z, BQF<Z>>,
    }

    #[derive(Clone)]
    pub struct Dealing<E, S, Z>
    where
        Z: crate::z::Z + std::fmt::Debug + Clone,
        E: EllipticCurve<S, Scalar = S> + Clone,
        S: Scalar + Clone,
    {
        pub(crate) common_encryption: BQF<Z>,
        pub(crate) encryptions: Vec<BQF<Z>>,
        pub(crate) correct_sharing_proof: ProofOfCorrectSharing::Proof<Z, E, S>,
        pub(crate) cmt: Vec<E>,
    }

    #[cfg(feature = "random")]
    pub fn generate_dealing<
        R: RngCore + CryptoRng,
        Z: crate::z::Z + std::fmt::Debug + Clone + Serialize + std::cmp::PartialEq,
        RZ: crate::z::RandomZ<Z = Z>,
        E: EllipticCurve<S, Scalar = S> + Clone,
        S: Scalar + Clone + Debug,
        P: Polynomial<S, Scalar = S> + Debug,
        F: FnOnce(&Z) -> Bignum,
    >(
        rng: &mut R,
        pp: &PublicParameters<Z>,
        f: F,
    ) -> Dealing<E, S, Z> {
        let s = S::random(rng);
        let (shares, cmt) =
            VerifiableSecretSharingPrimitives::share::<R, Z, E, S, P>(rng, pp.n, pp.threshold, &s);
        let pocs = ProofOfCorrectSharing::new::<Z, E, S>(
            pp.n as u32,
            pp.threshold as u32,
            pp.q.clone(),
            pp.discriminant.clone(),
            pp.encryption_scheme.generator_h(),
            pp.encryption_scheme.generator_f(),
        );
        let (common, encryptions, correct_sharing_proof) =
            VerifiableSecretSharingPrimitives::encrypt::<R, Z, RZ, E, S, P, _>(
                rng,
                &pp.encryption_scheme,
                &pocs,
                &cmt,
                &shares,
                &pp.public_keys,
                f,
            );
        Dealing {
            common_encryption: common,
            encryptions,
            correct_sharing_proof,
            cmt,
        }
    }

    pub fn verify_dealing<
        Z: crate::z::Z + std::fmt::Debug + Clone + Serialize + std::cmp::PartialEq,
        E: EllipticCurve<S, Scalar = S> + Clone,
        S: Scalar + Clone + Debug,
        P: Polynomial<S, Scalar = S>,
    >(
        pp: &PublicParameters<Z>,
        dealing: &Dealing<E, S, Z>,
    ) -> bool {
        let pocs_cfg = ProofOfCorrectSharing::new::<Z, E, S>(
            pp.n as u32,
            pp.threshold as u32,
            pp.q.clone(),
            pp.discriminant.clone(),
            pp.encryption_scheme.generator_h(),
            pp.encryption_scheme.generator_f(),
        );
        VerifiableSecretSharingPrimitives::verify::<Z, E, S, P>(
            &pocs_cfg,
            &dealing.cmt,
            &dealing.common_encryption,
            &dealing.encryptions,
            &pp.public_keys,
            &dealing.correct_sharing_proof,
        )
    }

    #[cfg(feature = "random")]
    pub fn verify_dealing_output_secret_key_share<
        Z: crate::z::Z + std::fmt::Debug + Clone + Serialize + std::cmp::PartialEq,
        E: EllipticCurve<S, Scalar = S> + Clone,
        S: Scalar + Clone + Debug,
        P: Polynomial<S, Scalar = S>,
    >(
        cfg: &Config<Z>,
        dealing: &Dealing<E, S, Z>,
    ) -> Option<S> {
        if !verify_dealing::<Z, E, S, P>(&cfg.public_parameters, &dealing) {
            return None;
        }

        let s = VerifiableSecretSharingPrimitives::decrypt::<Z, E, S, P>(
            &cfg.public_parameters.encryption_scheme,
            &cfg.secret_key,
            &dealing.common_encryption,
            &dealing.encryptions[cfg.index],
        );

        Some(s)
    }
}

// TODO assert threshold < n/2
// TODO modify interface to compile valid dealings into a single transcript
// then provide the ability to derive the master public key and share of the corresponding
// master secret key?
// TODO key resharing with Shamir secret sharing of the existing shares,
// this allows to keep the existing master public key
// TODO implement section mitigating the biasing of master public key
mod NIDKG {
    use std::fmt::Debug;
    use std::time::Instant;

    #[cfg(feature = "random")]
    use rand_core::{CryptoRng, RngCore};
    use serde::Serialize;

    use crate::bqf::BQF;
    use crate::cl_hsmq::ClHSMq;
    use crate::nizk_dlog::nizk_dlog_verify;
    use crate::vss::NIVSS::{Config, Dealing, InitialConfig, PublicParameters};
    use crate::vss::{EllipticCurve, Polynomial, Scalar, NIVSS};
    use crate::wasm_z::Bignum;

    // key pair+proof of possession
    //
    #[cfg(feature = "random")]
    pub fn generate_key_pair<
        R: RngCore + CryptoRng,
        Z: crate::z::Z + std::fmt::Debug + Clone + std::cmp::PartialEq,
        RZ: crate::z::RandomZ<Z = Z>,
    >(
        cfg: &InitialConfig<Z>,
        rng: &mut R,
    ) -> (BQF<Z>, Z, crate::nizk_dlog::NizkDlogProof<Z>) {
        let (public_key, secret_key) = cfg.encryption_scheme.keygen::<R, RZ>(rng);
        let proof = crate::nizk_dlog::nizk_dlog_prove(
            &cfg.encryption_scheme.generator_h(),
            &public_key,
            &secret_key,
            &cfg.encryption_scheme.class_number_bound_h(), // TODO fix bound
        );
        (public_key, secret_key, proof)
    }

    pub fn verify_public_keys<Z: crate::z::Z + std::fmt::Debug + Clone + std::cmp::PartialEq>(
        cfg: &InitialConfig<Z>,
        public_keys: &Vec<BQF<Z>>,
        proofs_of_possession: &Vec<crate::nizk_dlog::NizkDlogProof<Z>>,
    ) -> bool {
        public_keys.iter().zip(proofs_of_possession).all(|(k, p)| {
            nizk_dlog_verify(
                p,
                &cfg.encryption_scheme.generator_h(),
                k,
                &cfg.encryption_scheme.class_number_bound_h(),
            ) // TODO fix bound
        })
    }

    #[cfg(feature = "random")]
    pub fn generate_dealing<
        R: RngCore + CryptoRng,
        Z: crate::z::Z + std::fmt::Debug + Clone + Serialize + std::cmp::PartialEq,
        RZ: crate::z::RandomZ<Z = Z>,
        E: EllipticCurve<S, Scalar = S> + Clone,
        S: Scalar + Clone + Debug,
        P: Polynomial<S, Scalar = S> + Debug,
        F: FnOnce(&Z) -> Bignum,
    >(
        pp: &PublicParameters<Z>,
        rng: &mut R,
        f: F,
    ) -> Dealing<E, S, Z> {
        crate::vss::NIVSS::generate_dealing::<R, Z, RZ, E, S, P, _>(rng, pp, f)
    }

    pub fn verify_dealing<
        Z: crate::z::Z + std::fmt::Debug + Clone + Serialize + std::cmp::PartialEq,
        E: EllipticCurve<S, Scalar = S> + Clone,
        S: Scalar + Clone + Debug,
        P: Polynomial<S, Scalar = S>,
    >(
        pp: &PublicParameters<Z>,
        dealing: &Dealing<E, S, Z>,
    ) -> bool {
        crate::vss::NIVSS::verify_dealing::<Z, E, S, P>(pp, dealing)
    }

    pub fn aggregate_verified_dealings_public<
        Z: crate::z::Z + std::fmt::Debug + Clone + Serialize + std::cmp::PartialEq,
        E: EllipticCurve<S, Scalar = S> + Clone,
        S: Scalar + Clone + Debug,
        P: Polynomial<S, Scalar = S>,
    >(
        cfg: &Config<Z>,
        dealings: &Vec<(usize, Dealing<E, S, Z>)>,
    ) -> (E, Vec<E>, Vec<E>) {
        let master_public_key = dealings.iter().fold(E::zero(), |mut acc, (_, d)| {
            acc.add_assign(&d.cmt[0]);
            acc
        });

        let mut public_poly = vec![E::zero(); cfg.public_parameters.threshold + 1];
        for (_, d) in dealings {
            for (i, x) in d.cmt.iter().enumerate() {
                public_poly[i].add_assign(x)
            }
        }

        //let indices: Vec<usize> = dealings.iter().map(|(i, _)| *i).collect();
        // TODO we can do Pippenger here, though in our case the amount of nodes is small (< 10)
        // TODO horner method to evaluate public polynomial at j
        let public_key_shares: Vec<E> = (1..=cfg.public_parameters.n)
            .map(|j| {
                let mut j_pow = 1usize;
                public_poly.iter().fold(E::zero(), |acc, x| {
                    let mut acc = acc.clone();
                    let mut x = x.clone();
                    x.mul_assign(&S::from(j_pow as u64));
                    acc.add_assign(&x);
                    j_pow *= j;
                    acc
                })
            })
            .collect::<Vec<E>>();

        // TODO store in struct
        (master_public_key, public_key_shares, public_poly)
    }

    #[cfg(feature = "random")]
    pub fn aggregate_dealings<
        Z: crate::z::Z + std::fmt::Debug + Clone + Serialize + std::cmp::PartialEq,
        E: EllipticCurve<S, Scalar = S> + Clone,
        S: Scalar + Clone + Debug,
        P: Polynomial<S, Scalar = S>,
    >(
        cfg: &Config<Z>,
        dealings: &Vec<(usize, Dealing<E, S, Z>)>,
    ) -> (E, E, S, Vec<E>, Vec<E>) {
        let start = Instant::now();

        let res = dealings
            .clone()
            .into_iter()
            .filter_map(|(i, d)| {
                match NIVSS::verify_dealing_output_secret_key_share::<Z, E, S, P>(cfg, &d) {
                    Some(s) => Some((s, (i, d))),
                    None => None,
                }
            })
            .collect::<Vec<_>>();
        let (res, verified_dealings): (Vec<S>, Vec<(usize, Dealing<E, S, Z>)>) =
            res.into_iter().unzip();
        let secret_key_share = res
            .into_iter()
            .reduce(|acc, x| {
                let mut acc = acc.clone();
                acc.add_assign(&x);
                acc
            })
            .unwrap()
            .clone(); // TODO better error handling
        let mut public_key_share = E::generator();
        public_key_share.mul_assign(&secret_key_share);

        let (master_public_key, public_key_shares, public_poly) =
            aggregate_verified_dealings_public::<Z, E, S, P>(cfg, &verified_dealings);

        let elapsed = start.elapsed();

        // Print elapsed time
        println!("Time elapsed: {:?}", elapsed);

        // TODO store in struct
        (
            master_public_key,
            public_key_share,
            secret_key_share,
            public_key_shares,
            public_poly,
        )
    }
}

#[cfg(test)]
#[cfg(feature = "random")]
#[cfg(feature = "gmp")]
pub(crate) mod tests {
    use std::fmt::Debug;

    use blstrs::{G1Projective, Scalar};
    use rand_core::OsRng;
    use rug::Integer;

    use crate::bqf::BinaryQuadraticForm;
    use crate::cl_hsmq::{ClHSMq, ClHSMqInstance, SecurityLevel};
    use crate::vss::ProofOfCorrectSharing;
    use crate::vss::NIVSS::{Config, Dealing, PublicParameters};
    use crate::vss::{convert_bqf, convert_bqf2, int_to_bignum};
    use crate::wasm_z::Bignum;
    use crate::z::Z;

    #[test]
    fn f() {
        let number_of_participants: usize = 10;
        let threshold: usize = 4; // < number_of_participants / 2
        let security_level = crate::cl_hsmq::SecurityLevel::SecLvl112;
        let q = rug::Integer::from_str_radix(
            "52435875175126190479447740508185965837690552500527637822603658699938581184513",
            10,
        )
        .unwrap();

        let encryption_scheme =
            ClHSMqInstance::new::<OsRng, Integer>(q.clone(), security_level, &mut OsRng);
        let vss_config_0 = crate::vss::NIVSS::InitialConfig {
            n: number_of_participants,
            threshold,
            security_level: security_level.clone(),
            q: q.clone(),
            encryption_scheme: encryption_scheme.clone(),
            index: 1,
        };

        let mut pks = vec![];
        let mut sks = vec![];
        let mut pops = vec![];

        let mut configs = vec![];

        for i in 0..number_of_participants {
            let vss_config_i = crate::vss::NIVSS::InitialConfig {
                n: number_of_participants,
                threshold,
                security_level: security_level.clone(),
                q: q.clone(),
                encryption_scheme: encryption_scheme.clone(),
                index: i + 1,
            };

            let (pk, sk, pop) = crate::vss::NIDKG::generate_key_pair::<OsRng, Integer, Integer>(
                &vss_config_i,
                &mut OsRng,
            );

            pks.push(pk);
            sks.push(sk);
            pops.push(pop);
        }

        let pp: PublicParameters<Integer> = PublicParameters {
            n: number_of_participants,
            threshold,
            public_keys: pks.clone(),
            security_level: security_level.clone(),
            q: q.clone(),
            discriminant: encryption_scheme.discriminant.clone(),
            encryption_scheme: encryption_scheme.clone(),
        };

        for i in 0..number_of_participants {
            let config_i = crate::vss::NIVSS::Config {
                public_parameters: pp.clone(),
                public_key: pks[i].clone(),
                secret_key: sks[i].clone(),
                index: i + 1,
            };
            configs.push(config_i);
        }

        assert!(crate::vss::NIDKG::verify_public_keys(
            &vss_config_0,
            &vec![pks[0].clone()],
            &vec![pops[0].clone()],
        ));

        let mut dealings: Vec<Dealing<G1Projective, Scalar, Integer>> = Vec::new();
        //generating dealings for nodes
        for i in 0..=threshold {
            let dealing: Dealing<G1Projective, Scalar, Integer> =
                crate::vss::NIDKG::generate_dealing::<
                    _,
                    _,
                    Integer,
                    blstrs::G1Projective,
                    blstrs::Scalar,
                    Vec<blstrs::Scalar>,
                    _,
                >(&pp, &mut OsRng, int_to_bignum);
            dealings.push(dealing.clone());
        }

        for i in 0..=0 {
            assert!(crate::vss::NIDKG::verify_dealing::<
                Integer,
                G1Projective,
                blstrs::Scalar,
                Vec<blstrs::Scalar>,
            >(&pp, &dealings[i]));
        }

        {
            // for i in 0..=threshold {
            let (
                master_public_key,
                public_key_share,
                secret_key_share,
                public_key_shares,
                public_poly,
            ) = crate::vss::NIDKG::aggregate_dealings::<
                Integer,
                G1Projective,
                blstrs::Scalar,
                Vec<blstrs::Scalar>,
            >(
                &configs[0],
                &dealings
                    .iter()
                    .enumerate()
                    .map(|(i, d)| (i + 1, d.clone()))
                    .collect(),
            );

            println!(
                "mpk={:?},pks={:?},sks={:?},pkss={:?}",
                master_public_key, public_key_share, secret_key_share, public_key_shares
            );

            // g^a0 g^a1 g^a2 g^a3 g^a4
        }
    }

    #[test]
    fn wasm() {
        let number_of_participants: usize = 10;
        let threshold: usize = 4; // < number_of_participants / 2
        let security_level = crate::cl_hsmq::SecurityLevel::SecLvl112;
        let q = rug::Integer::from_str_radix(
            "52435875175126190479447740508185965837690552500527637822603658699938581184513",
            10,
        )
        .unwrap();

        let encryption_scheme =
            ClHSMqInstance::new::<OsRng, Integer>(q.clone(), security_level, &mut OsRng);
        let vss_config_0 = crate::vss::NIVSS::InitialConfig {
            n: number_of_participants,
            threshold,
            security_level: security_level.clone(),
            q: q.clone(),
            encryption_scheme: encryption_scheme.clone(),
            index: 1,
        };

        let mut pks = vec![];
        let mut sks = vec![];
        let mut pops = vec![];

        let mut configs = vec![];

        for i in 0..number_of_participants {
            let vss_config_i = crate::vss::NIVSS::InitialConfig {
                n: number_of_participants,
                threshold,
                security_level: security_level.clone(),
                q: q.clone(),
                encryption_scheme: encryption_scheme.clone(),
                index: i + 1,
            };

            let (pk, sk, pop) = crate::vss::NIDKG::generate_key_pair::<OsRng, Integer, Integer>(
                &vss_config_i,
                &mut OsRng,
            );

            pks.push(pk);
            sks.push(sk);
            pops.push(pop);
        }

        let pp: PublicParameters<Integer> = PublicParameters {
            n: number_of_participants,
            threshold,
            public_keys: pks.clone(),
            security_level: security_level.clone(),
            q: q.clone(),
            discriminant: encryption_scheme.discriminant.clone(),
            encryption_scheme: encryption_scheme.clone(),
        };

        for i in 0..number_of_participants {
            let config_i = crate::vss::NIVSS::Config {
                public_parameters: pp.clone(),
                public_key: pks[i].clone(),
                secret_key: sks[i].clone(),
                index: i + 1,
            };
            configs.push(config_i);

            let bn = int_to_bignum(&sks[i]);
            let res = bn.to_bytes_be();
            let res = Integer::from_bytes_be(res.0, res.1);

            assert_eq!(res, sks[i]);

            let pk = convert_bqf(&pks[i]);
            let res = convert_bqf2(&pk);
            assert_eq!(res, pks[i]);
        }

        assert!(crate::vss::NIDKG::verify_public_keys(
            &vss_config_0,
            &vec![pks[0].clone()],
            &vec![pops[0].clone()],
        ));

        let mut dealings: Vec<Dealing<G1Projective, Scalar, Integer>> = Vec::new();
        //generating dealings for nodes
        for i in 0..=0 {
            //=threshold {
            let dealing: Dealing<G1Projective, Scalar, Integer> =
                crate::vss::NIDKG::generate_dealing::<
                    _,
                    _,
                    Integer,
                    blstrs::G1Projective,
                    blstrs::Scalar,
                    Vec<blstrs::Scalar>,
                    _,
                >(&pp, &mut OsRng, int_to_bignum);
            dealings.push(dealing.clone());

            let d = dealing.clone();
            let d = Dealing {
                common_encryption: convert_bqf(&d.common_encryption),
                encryptions: d.encryptions.iter().map(|e| convert_bqf(&e)).collect(),
                correct_sharing_proof: ProofOfCorrectSharing::Proof {
                    w: convert_bqf(&d.correct_sharing_proof.w),
                    x: d.correct_sharing_proof.x.clone(),
                    y: convert_bqf(&d.correct_sharing_proof.y),
                    z_r: int_to_bignum(&d.correct_sharing_proof.z_r),
                    z_s: d.correct_sharing_proof.z_s.clone(),
                },
                cmt: d.cmt.clone(),
            };

            assert!(crate::vss::NIDKG::verify_dealing::<
                Bignum,
                G1Projective,
                blstrs::Scalar,
                Vec<blstrs::Scalar>,
            >(&convert_pp(&pp), &d));
        }

        /*{
            // for i in 0..=threshold {
            let (master_public_key, public_key_shares, public_poly) =
                crate::vss::NIDKG::aggregate_verified_dealings_public::<
                    Bignum,
                    G1Projective,
                    blstrs::Scalar,
                    Vec<blstrs::Scalar>,
                >(
                    &convert(&configs[0]),
                    &dealings
                        .iter()
                        .enumerate()
                        .map(|(i, d)| {
                            (
                                i + 1,
                                Dealing {
                                    common_encryption: convert_bqf(&d.common_encryption),
                                    encryptions: d
                                        .encryptions
                                        .iter()
                                        .map(|e| convert_bqf(&e))
                                        .collect(),
                                    correct_sharing_proof: ProofOfCorrectSharing::Proof {
                                        w: convert_bqf(&d.correct_sharing_proof.w),
                                        x: d.correct_sharing_proof.x.clone(),
                                        y: convert_bqf(&d.correct_sharing_proof.y),
                                        z_r: int_to_bignum(&d.correct_sharing_proof.z_r),
                                        z_s: d.correct_sharing_proof.z_s.clone(),
                                    },
                                    cmt: d.cmt.clone(),
                                },
                            )
                        })
                        .collect(),
                );

            println!("mpk={:?},pks={:?}", master_public_key, public_key_shares);

            // g^a0 g^a1 g^a2 g^a3 g^a4
        }*/
    }

    fn convert_pp(p0: &PublicParameters<Integer>) -> PublicParameters<Bignum> {
        PublicParameters {
            n: p0.n,
            threshold: p0.threshold,
            public_keys: p0.public_keys.iter().map(|k| convert_bqf(k)).collect(),
            security_level: SecurityLevel::SecLvl112,
            q: int_to_bignum(&p0.q),
            discriminant: int_to_bignum(&p0.discriminant),
            encryption_scheme: ClHSMqInstance {
                class_number_H_bound: int_to_bignum(&p0.encryption_scheme.class_number_H_bound),
                generator_F: convert_bqf(&p0.encryption_scheme.generator_F),
                generator_H: convert_bqf(&p0.encryption_scheme.generator_H),
                discriminant: int_to_bignum(&p0.discriminant),
                q: int_to_bignum(&p0.q),
            },
        }
    }

    fn convert(p0: &Config<Integer>) -> Config<Bignum> {
        Config {
            public_parameters: PublicParameters {
                n: p0.public_parameters.n,
                threshold: p0.public_parameters.threshold,
                public_keys: p0
                    .public_parameters
                    .public_keys
                    .iter()
                    .map(|k| convert_bqf(k))
                    .collect(),
                security_level: SecurityLevel::SecLvl112,
                q: int_to_bignum(&p0.public_parameters.q),
                discriminant: int_to_bignum(&p0.public_parameters.discriminant),
                encryption_scheme: ClHSMqInstance {
                    class_number_H_bound: int_to_bignum(
                        &p0.public_parameters.encryption_scheme.class_number_H_bound,
                    ),
                    generator_F: convert_bqf(&p0.public_parameters.encryption_scheme.generator_F),
                    generator_H: convert_bqf(&p0.public_parameters.encryption_scheme.generator_H),
                    discriminant: int_to_bignum(&p0.public_parameters.discriminant),
                    q: int_to_bignum(&p0.public_parameters.q),
                },
            },
            index: p0.index,
            public_key: convert_bqf(&p0.public_key),
            secret_key: int_to_bignum(&p0.secret_key),
        }
    }
}
