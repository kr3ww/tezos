// SPDX-FileCopyrightText: 2024 Nomadic Labs <contact@nomadic-labs.com>
//
// SPDX-License-Identifier: MIT

use std::fmt::Debug;

#[cfg(feature = "random")]
use rand_core::{CryptoRng, RngCore};
use serde::Serialize;

use crate::bqf::BQF;
use crate::cl_hsmq::ClHSMq;

// TODO assert threshold < n/2
// TODO modify interface to compile valid dealings into a single transcript
// then provide the ability to derive the master public key and share of the corresponding
// master secret key?
// TODO key resharing with Shamir secret sharing of the existing shares,
// this allows to keep the existing master public key
// TODO implement section mitigating the biasing of master public key

use crate::elliptic_curve::EllipticCurve;
use crate::nivss::{Config, Dealing, InitialConfig, PublicParameters};
use crate::polynomial::Polynomial;

/// Client for a non-interactive distributed key generation.
///
/// Multiple parties collectively compute an asymmetric key pair
/// whose private key can be recovered with a threshold of private
/// key shares.
///
/// The process is non-interactive, meaning that there is no back-and-forth
/// exchanges between participants: they share their dealing to the other
/// participants, and once a threshold of dealings has been exchanged, and
/// compiled in a transcript they agree on, each party can derive a common public
/// key and a share of the associate private key.
///
/// In addition, a resharing protocol allows to refresh the private key
/// shares set when new participants join, or to update the threshold,
/// while keeping the existing public key. Another reason for resharing
/// is proactive security: in case shares are leaked one wants to reset
/// those keys to not compromise the security of the system.

/// Public Key Infrastructure (PKI) setup for the DKG:

/// Randomized key generation that returns an asymmetric key pair
/// for a given participant identified by `cfg.index`.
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
        &cfg.encryption_scheme.class_number_bound_h(), // TODO fix bound and use box muller transform
    );
    (public_key, secret_key, proof)
}

/// Returns true if and only if (with high probability) the public keys are accompanied
/// with valid proofs of possession, guaranteeing that each issuer of a public key knows
/// the corresponding secret key.
pub fn verify_public_keys<Z: crate::z::Z + std::fmt::Debug + Clone + std::cmp::PartialEq>(
    cfg: &InitialConfig<Z>,
    public_keys: &[BQF<Z>],
    proofs_of_possession: &Vec<crate::nizk_dlog::NizkDlogProof<Z>>,
) -> bool {
    public_keys.iter().zip(proofs_of_possession).all(|(k, p)| {
        crate::nizk_dlog::nizk_dlog_verify(
            p,
            &cfg.encryption_scheme.generator_h(),
            k,
            &cfg.encryption_scheme.class_number_bound_h(),
        ) // TODO fix bound
    })
}

/// Randomized dealing algorithm that given a `pp.threshold` and a set of public keys
/// `pp.public_keys` generates a dealing.
#[cfg(feature = "random")]
pub fn generate_dealing<
    R: RngCore + CryptoRng,
    Z: crate::z::Z + std::fmt::Debug + Clone + Serialize + std::cmp::PartialEq,
    RZ: crate::z::RandomZ<Z = Z>,
    E: EllipticCurve<S, Scalar = S> + Clone,
    S: crate::scalar::Scalar + Clone + Debug,
    P: Polynomial<S, Scalar = S> + Debug,
>(
    pp: &PublicParameters<Z>,
    rng: &mut R,
) -> Dealing<E, S, Z> {
    crate::nivss::generate_dealing::<R, Z, RZ, E, S, P>(rng, pp)
}

/// Randomized dealing algorithm that given a `pp.threshold` and a set of public keys
/// `pp.public_keys` generates a dealing for a participant by doing a secret sharing of its
/// secret key share `dkg_result.secret_key_share`.
/// This allows participants to a previous distributed key generation to generate
/// a dealing for a new set of participants, so that they can in turn derive their
/// own secret key share of the existing master public key.
#[cfg(feature = "random")]
pub fn generate_dealing_resharing<
    R: RngCore + CryptoRng,
    Z: crate::z::Z + std::fmt::Debug + Clone + Serialize + std::cmp::PartialEq,
    RZ: crate::z::RandomZ<Z = Z>,
    E: EllipticCurve<S, Scalar = S> + Clone,
    S: crate::scalar::Scalar + Clone + Debug,
    P: Polynomial<S, Scalar = S> + Debug,
>(
    pp: &PublicParameters<Z>,
    rng: &mut R,
    dkg_result: &DKGPrivateResult<E, S>,
) -> Dealing<E, S, Z> {
    crate::nivss::generate_dealing_resharing::<R, Z, RZ, E, S, P>(
        rng,
        pp,
        &dkg_result.secret_key_share,
    )
}

/// Deterministic dealing verification.
pub fn verify_dealing<
    Z: crate::z::Z + std::fmt::Debug + Clone + Serialize + std::cmp::PartialEq,
    E: EllipticCurve<S, Scalar = S> + Clone,
    S: crate::scalar::Scalar + Clone + Debug,
    P: Polynomial<S, Scalar = S>,
>(
    pp: &PublicParameters<Z>,
    dealing: &Dealing<E, S, Z>,
) -> bool {
    crate::nivss::verify_dealing::<Z, E, S, P>(pp, dealing)
}

/// Key resharing assuming an existing DKG result and keeping the existing
/// master public key

pub struct DKGPublicResult<E> {
    master_public_key: E,
    public_key_shares: Vec<E>,
    public_poly: Vec<E>,
}

/// Derives from all valid dealings the result of the distributed
/// key generation stored into a single record, including the master public key
/// and master public key shares.
pub fn aggregate_verified_dealings_public<
    Z: crate::z::Z + std::fmt::Debug + Clone + Serialize + std::cmp::PartialEq,
    E: EllipticCurve<S, Scalar = S> + Clone,
    S: crate::scalar::Scalar + Clone + Debug,
    P: Polynomial<S, Scalar = S>,
>(
    cfg: &Config<Z>,
    dealings: &[(usize, Dealing<E, S, Z>)],
) -> DKGPublicResult<E> {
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

    let public_key_shares: Vec<E> = (1..=cfg.public_parameters.n)
        .map(|j| {
            let scalars: Vec<S> = (0..public_poly.len())
                .map(|i| S::from(j.pow(i as u32) as u64))
                .collect();
            E::multiexp(&public_poly, &scalars)
        })
        .collect();

    DKGPublicResult {
        master_public_key,
        public_key_shares,
        public_poly,
    }
}

#[cfg(feature = "random")]
pub struct DKGPrivateResult<E, S> {
    master_public_key: E,
    public_key_share: E,
    secret_key_share: S,
    public_key_shares: Vec<E>,
    public_poly: Vec<E>,
}

/// Derives from all valid dealings the result of the distributed
/// key generation stored into a single record, including the master public key,
/// master public key shares, and share of the master secret key
/// for the given participant identified by `cfg.index`.
#[cfg(feature = "random")]
pub fn aggregate_dealings<
    Z: crate::z::Z + std::fmt::Debug + Clone + Serialize + std::cmp::PartialEq,
    E: EllipticCurve<S, Scalar = S> + Clone,
    S: crate::scalar::Scalar + Clone + Debug,
    P: Polynomial<S, Scalar = S>,
>(
    cfg: &Config<Z>,
    dealings: &[(usize, Dealing<E, S, Z>)],
) -> DKGPrivateResult<E, S> {
    let res = dealings
        .to_owned()
        .clone()
        .into_iter()
        .filter_map(|(i, d)| {
            crate::nivss::verify_dealing_output_secret_key_share::<Z, E, S, P>(cfg, &d)
                .map(|s| (s, (i, d)))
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

    let DKGPublicResult {
        master_public_key,
        public_key_shares,
        public_poly,
    } = aggregate_verified_dealings_public::<Z, E, S, P>(cfg, &verified_dealings);

    DKGPrivateResult {
        master_public_key,
        public_key_share,
        secret_key_share,
        public_key_shares,
        public_poly,
    }
}

#[cfg(test)]
#[cfg(feature = "random")]
#[cfg(feature = "gmp")]
pub(crate) mod tests {

    use blstrs::{G1Projective, Scalar};
    use rand_core::OsRng;
    use rug::Integer;

    use crate::bqf::{BinaryQuadraticForm, BQF};
    use crate::cl_hsmq::{ClHSMq, ClHSMqInstance, SecurityLevel};
    use crate::nidkg::DKGPrivateResult;
    use crate::nivss::{Config, Dealing, PublicParameters};
    use crate::wasm_z::Bignum;
    use crate::z::Z;

    fn int_to_bignum<Z: crate::z::Z>(p0: &Z) -> Bignum {
        let (p0, sgn) = p0.to_bytes_be();

        Bignum::from_bytes_be(p0, sgn)
    }

    #[cfg(feature = "gmp")]
    fn convert_bqf(p0: &BQF<Integer>) -> BQF<Bignum> {
        BQF::new(
            &int_to_bignum(&p0.a()),
            &int_to_bignum(&p0.b()),
            &int_to_bignum(&p0.c()),
        )
    }

    #[cfg(feature = "gmp")]
    fn convert_bqf2(p0: &BQF<Bignum>) -> BQF<Integer> {
        let a = Bignum::to_bytes_be(&p0.a());
        let b = Bignum::to_bytes_be(&p0.b());
        let c = Bignum::to_bytes_be(&p0.c());
        BQF::new(
            &Integer::from_bytes_be(a.0, a.1),
            &Integer::from_bytes_be(b.0, b.1),
            &Integer::from_bytes_be(c.0, c.1),
        )
    }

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
        let vss_config_0 = crate::nivss::InitialConfig {
            n: number_of_participants,
            threshold,
            security_level,
            q: q.clone(),
            encryption_scheme: encryption_scheme.clone(),
            index: 1,
        };

        let mut pks = vec![];
        let mut sks = vec![];
        let mut pops = vec![];

        let mut configs = vec![];

        for i in 0..number_of_participants {
            let vss_config_i = crate::nivss::InitialConfig {
                n: number_of_participants,
                threshold,
                security_level,
                q: q.clone(),
                encryption_scheme: encryption_scheme.clone(),
                index: i + 1,
            };

            let (pk, sk, pop) = crate::nidkg::generate_key_pair::<OsRng, Integer, Integer>(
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
            security_level,
            q: q.clone(),
            discriminant: encryption_scheme.discriminant.clone(),
            encryption_scheme: encryption_scheme.clone(),
        };

        for i in 0..number_of_participants {
            let config_i = crate::nivss::Config {
                public_parameters: pp.clone(),
                public_key: pks[i].clone(),
                secret_key: sks[i].clone(),
                index: i + 1,
            };
            configs.push(config_i);
        }

        assert!(crate::nidkg::verify_public_keys(
            &vss_config_0,
            &[pks[0].clone()],
            &vec![pops[0].clone()],
        ));

        let mut dealings: Vec<Dealing<G1Projective, Scalar, Integer>> = Vec::new();
        //generating dealings for nodes
        for _i in 0..=threshold {
            let dealing: Dealing<G1Projective, Scalar, Integer> = crate::nidkg::generate_dealing::<
                _,
                _,
                Integer,
                blstrs::G1Projective,
                blstrs::Scalar,
                Vec<blstrs::Scalar>,
            >(&pp, &mut OsRng);
            dealings.push(dealing.clone());
        }

        for i in 0..=0 {
            assert!(crate::nidkg::verify_dealing::<
                Integer,
                G1Projective,
                blstrs::Scalar,
                Vec<blstrs::Scalar>,
            >(&pp, &dealings[i]));
        }

        {
            // for i in 0..=threshold {
            let DKGPrivateResult {
                master_public_key,
                public_key_share,
                secret_key_share,
                public_key_shares,
                public_poly: _,
            } = crate::nidkg::aggregate_dealings::<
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
                    .collect::<Vec<(usize, Dealing<G1Projective, Scalar, Integer>)>>(),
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
        let vss_config_0 = crate::nivss::InitialConfig {
            n: number_of_participants,
            threshold,
            security_level,
            q: q.clone(),
            encryption_scheme: encryption_scheme.clone(),
            index: 1,
        };

        let mut pks = vec![];
        let mut sks = vec![];
        let mut pops = vec![];

        let mut configs = vec![];

        for i in 0..number_of_participants {
            let vss_config_i = crate::nivss::InitialConfig {
                n: number_of_participants,
                threshold,
                security_level,
                q: q.clone(),
                encryption_scheme: encryption_scheme.clone(),
                index: i + 1,
            };

            let (pk, sk, pop) = crate::nidkg::generate_key_pair::<OsRng, Integer, Integer>(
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
            security_level,
            q: q.clone(),
            discriminant: encryption_scheme.discriminant.clone(),
            encryption_scheme: encryption_scheme.clone(),
        };

        for i in 0..number_of_participants {
            let config_i = crate::nivss::Config {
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

        assert!(crate::nidkg::verify_public_keys(
            &vss_config_0,
            &[pks[0].clone()],
            &vec![pops[0].clone()],
        ));

        let mut dealings: Vec<Dealing<G1Projective, Scalar, Integer>> = Vec::new();
        //generating dealings for nodes
        for _i in 0..=0 {
            //=threshold {
            let dealing: Dealing<G1Projective, Scalar, Integer> = crate::nidkg::generate_dealing::<
                _,
                _,
                Integer,
                blstrs::G1Projective,
                blstrs::Scalar,
                Vec<blstrs::Scalar>,
            >(&pp, &mut OsRng);
            dealings.push(dealing.clone());

            let d = dealing.clone();
            let d = Dealing {
                common_encryption: convert_bqf(&d.common_encryption),
                encryptions: d.encryptions.iter().map(convert_bqf).collect(),
                correct_sharing_proof: crate::nizkp_secret_sharing::Proof {
                    w: convert_bqf(&d.correct_sharing_proof.w),
                    x: d.correct_sharing_proof.x,
                    y: convert_bqf(&d.correct_sharing_proof.y),
                    z_r: int_to_bignum(&d.correct_sharing_proof.z_r),
                    z_s: d.correct_sharing_proof.z_s,
                },
                cmt: d.cmt.clone(),
            };

            assert!(crate::nidkg::verify_dealing::<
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
            public_keys: p0.public_keys.iter().map(convert_bqf).collect(),
            security_level: SecurityLevel::SecLvl112,
            q: int_to_bignum(&p0.q),
            discriminant: int_to_bignum(&p0.discriminant),
            encryption_scheme: ClHSMqInstance {
                class_number_h_bound: int_to_bignum(&p0.encryption_scheme.class_number_h_bound),
                generator_f: convert_bqf(&p0.encryption_scheme.generator_f),
                generator_h: convert_bqf(&p0.encryption_scheme.generator_h),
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
                    .map(convert_bqf)
                    .collect(),
                security_level: SecurityLevel::SecLvl112,
                q: int_to_bignum(&p0.public_parameters.q),
                discriminant: int_to_bignum(&p0.public_parameters.discriminant),
                encryption_scheme: ClHSMqInstance {
                    class_number_h_bound: int_to_bignum(
                        &p0.public_parameters.encryption_scheme.class_number_h_bound,
                    ),
                    generator_f: convert_bqf(&p0.public_parameters.encryption_scheme.generator_f),
                    generator_h: convert_bqf(&p0.public_parameters.encryption_scheme.generator_h),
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
