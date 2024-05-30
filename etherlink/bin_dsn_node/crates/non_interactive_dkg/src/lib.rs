// SPDX-FileCopyrightText: 2024 Nomadic Labs <contact@nomadic-labs.com>
//
// SPDX-License-Identifier: GPL v3

use bicycl::b_i_c_y_c_l::{CLHSMqk, Mpz, RandGen, QFI};
use bicycl::cpp_core::CppBox;
use bicycl::cpp_std::VectorOfUchar;
use bicycl::{cpp_core, rust_vec_to_cpp, PublicKeyBox, QFIBox, SecretKeyBox};
use classgroup::cg_encryption::{decrypt, encrypt_all, keygen};
use classgroup::errors::InvalidArgumentError;
use classgroup::interpolate::{interpolate_g1, x_for_index};
use classgroup::nidkg_dealing::{aggregate_dealings, Dealing};
use classgroup::nidkg_zk_share::{
    get_cgdkg_zk_share_g, prove_sharing, verify_sharing, SharingInstance, SharingWitness,
};
use classgroup::polynomial::Polynomial;
use classgroup::public_coefficients::PublicCoefficients;
use classgroup::rng::RAND_ChaCha20;
use classgroup::rng::RAND_OsRng;
use classgroup::utils::get_cl;
use miracl_core_bls12381::bls12381::big;
use miracl_core_bls12381::bls12381::big::BIG;
use miracl_core_bls12381::bls12381::ecp::ECP;
use serde::{Deserialize, Serialize};

struct DkgConfig {
    total_nodes: usize,
    threshold: usize,
}

fn gen_keys(
    dkg_config: &DkgConfig,
    c: &CppBox<CLHSMqk>,
    rng_cpp: &mut CppBox<RandGen>,
) -> (Vec<SecretKeyBox>, Vec<PublicKeyBox>) {
    // Used to store encryption key pairs of each node i
    let mut sks = Vec::new();
    let mut pks = Vec::new();
    let associated_data = Vec::new();

    for _i in 0..dkg_config.total_nodes {
        let (sk, pk, _pop) = keygen(c, rng_cpp, &associated_data);
        sks.push(sk);
        pks.push(pk.clone());
    }

    return (sks, pks);
}

fn initialize(dkg_config: &DkgConfig, rng: &mut RAND_OsRng) -> (Vec<BIG>, PublicCoefficients) {
    //each node generates a random polynomial with threshold coefficients
    //i.e. >=threshold shares required for reconstruction
    let poly = Polynomial::random(dkg_config.threshold, rng);
    let pubpoly = PublicCoefficients::from_poly_g(&poly, &ECP::generator());

    //a node generates n evaluations using his secret polynomial one for each of the n total nodes
    let mut evaluations: Vec<BIG> = Vec::new();
    for j in 0..dkg_config.total_nodes {
        evaluations.push(poly.evaluate_at(&BIG::new_int((j + 1) as isize)));
    }

    return (evaluations, pubpoly);
}

//Computes dealing size in Kbits
unsafe fn compute_dealing_size(dealing: &Dealing) -> f32 {
    let mut dealing_size = 0;

    //bits to represent polynomial commitment
    dealing_size += dealing.public_coefficients.coefficients.len() * (big::MODBYTES + 1) * 8;

    //bits to represent encrypted polynomial evaluations
    dealing_size += dealing.ciphertexts[0].0.c1().compressed_repr().nbits(); // c1 = r
    for cipher in &dealing.ciphertexts {
        dealing_size += cipher.0.c2().compressed_repr().nbits(); //c2
    }

    //bits to represent nizk proof of sharing
    dealing_size += (big::MODBYTES + 1) * 8;
    dealing_size += dealing
        .zk_proof_correct_sharing
        .ff
        .0
        .compressed_repr()
        .nbits();
    dealing_size += dealing
        .zk_proof_correct_sharing
        .yy
        .0
        .compressed_repr()
        .nbits();
    dealing_size += dealing.zk_proof_correct_sharing.z_r.0.nbits();
    dealing_size += dealing.zk_proof_correct_sharing.z_alpha.nbits();

    //converting to Kbits
    return dealing_size as f32 / 1024.0;
}

fn gen_dealing(
    config: &DkgConfig,
    cl: &CppBox<CLHSMqk>,
    rng: &mut RAND_OsRng,
    rng_cpp: &mut CppBox<RandGen>,
    pks: &Vec<PublicKeyBox>,
) -> (Dealing, SharingInstance) {
    let (evals, pubpoly) = initialize(&config, rng);
    let (ciphers, r) = encrypt_all(&cl, rng_cpp, &pks, evals.clone());

    let mut g_r = unsafe { QFI::new_0a() };
    let ref_r: cpp_core::Ref<Mpz> = unsafe { cpp_core::Ref::from_raw_ref(&r.0) };
    let mutref_g_r: cpp_core::MutRef<QFI> = unsafe { cpp_core::MutRef::from_raw_ref(&mut g_r) };
    unsafe { cl.power_of_h(mutref_g_r, ref_r) };

    let instance = SharingInstance {
        g1_gen: ECP::generator(),
        g: ECP::generator(),
        public_keys: pks.clone(),
        public_coefficients: pubpoly.coefficients.clone(),
        randomizer: QFIBox(g_r),
        ciphertexts: ciphers.clone(),
    };

    let witness = SharingWitness {
        scalar_r: r,
        scalars_m: evals.clone(),
    };

    let proof = { prove_sharing(&instance, &witness, &cl, rng, rng_cpp) };

    let dealing = Dealing {
        public_coefficients: pubpoly.clone(),
        ciphertexts: ciphers.clone(),
        zk_proof_correct_sharing: proof,
    };

    return (dealing, instance);
}

fn combined_secret_key(secret_keys: &[BIG]) -> BIG {
    let coordinates: Vec<(BIG, BIG)> = secret_keys
        .iter()
        .zip(0_u32..)
        .map(|(y, index)| (x_for_index(index), *y))
        .collect();
    Polynomial::interpolate(&coordinates)
        .coefficients
        .get(0)
        .cloned()
        .unwrap_or_else(BIG::new)
}

pub fn combine_public_keys_ecp(
    public_keys: &[Option<ECP>],
    threshold: usize,
) -> Result<ECP, InvalidArgumentError> {
    if threshold as usize > public_keys.iter().filter(|s| s.is_some()).count() {
        return Err(InvalidArgumentError {
            message: format!(
                "Threshold too high: (threshold={} !<= {}=num_shares)",
                threshold,
                public_keys.iter().filter(|s| s.is_some()).count()
            ),
        });
    }
    if public_keys.is_empty() {
        return Ok(ECP::new());
    }
    let public_keys: Vec<_> = public_keys
        .iter()
        .zip(0_u32..)
        .filter_map(|(public_key, index)| {
            public_key
                .clone()
                .map(|public_key| (x_for_index(index), public_key))
        })
        .collect();
    Ok(interpolate_g1(&public_keys).expect("Duplicate indices"))
}

#[derive(Serialize, Deserialize, Debug)]
struct Deal {
    dealing: Dealing,
    sharing_instance: SharingInstance,
}

#[cfg(test)]
mod tests {
    use crate::{combine_public_keys_ecp, combined_secret_key, gen_dealing, gen_keys, DkgConfig};
    use ark_serialize::CanonicalSerialize;
    use bicycl::b_i_c_y_c_l::{Mpz, RandGen};
    use bicycl::{cpp_core, rust_vec_to_cpp, SecretKeyBox};
    use blstrs::{G1Affine, G1Compressed, G1Projective, Scalar};
    use classgroup::nidkg_dealing::{aggregate_dealings, Dealing};
    use classgroup::nidkg_zk_share::{get_cgdkg_zk_share_g, verify_sharing, SharingInstance, ZkProofSharing};
    use classgroup::rng::RAND_ChaCha20;
    use classgroup::rng::RAND_OsRng;
    use classgroup::utils::get_cl;
    use cpp_std::VectorOfUchar;
    use miracl_core_bls12381::bls12381::big::BIG;
    use miracl_core_bls12381::bls12381::ecp::ECP;
    use num_bigint::BigUint;
    use rand::Rng;
    use std::str::FromStr;
    use classgroup::public_coefficients::PublicCoefficients;
    use threshold_encryption::ciphertext::Ciphertext;
    use threshold_encryption::decryption_share::{DecryptionShare, DSH};
    use threshold_encryption::helpers::{keccak_256, Bytes32};
    use threshold_encryption::key_shares::SecretKeyShare;

    fn get_random_seed() -> Result<[u8; 32], getrandom::Error> {
        let mut buf = [0u8; 32];
        getrandom::getrandom(&mut buf)?;
        Ok(buf)
    }

    #[test]
    fn test_dkg_with_threshold_encryption() {
        let seed = get_random_seed().unwrap();
        let seed_cpp = unsafe { rust_vec_to_cpp(seed.to_vec()) };
        let ref_seed: cpp_core::Ref<VectorOfUchar> =
            unsafe { cpp_core::Ref::from_raw_ref(&seed_cpp) };
        let seed_mpz = unsafe { Mpz::from_vector_of_uchar(ref_seed) };
        let ref_seed_mpz: cpp_core::Ref<Mpz> = unsafe { cpp_core::Ref::from_raw_ref(&seed_mpz) };
        let rng = &mut RAND_OsRng::new();
        let mut rng_cpp = unsafe { RandGen::new_1a(ref_seed_mpz) };
        let cl = get_cl();

        let number_of_participants: usize = 10;
        let threshold: usize = 4; // < number_of_participants / 2

        let config = DkgConfig {
            total_nodes: number_of_participants,
            threshold: threshold,
        };

        let mut dealings = Vec::new();
        let mut sharing_instances = Vec::new();

        let (sks, pks) = gen_keys(&config, &cl, &mut rng_cpp);

        //generating dealings for nodes
        for i in 0..threshold {
            println!("i = {}", i);
            let (dealing, instance) = gen_dealing(&config, &cl, rng, &mut rng_cpp, &pks);
            dealings.push(dealing);
            sharing_instances.push(instance);
            let (dealing, instance) = gen_dealing(&config, &cl, rng, &mut rng_cpp, &pks);

            /*let deal = crate::Deal {
                dealing: dealing.clone(),
                sharing_instance: instance,
            };*/

            //let serialized = serde_json::to_string(&deal).unwrap();
            //let deserialized: crate::Deal = serde_json::from_str(&serialized).unwrap();
            //println!("deser={:?}, ser={:?}", deserialized, deal);
            let serialized = serde_cbor::to_vec(&dealing.public_coefficients).unwrap();
            println!("ser={:?}, orig={:?}", serialized, dealing.public_coefficients);
            let deserialized: PublicCoefficients = serde_cbor::from_slice(&serialized).unwrap();
            println!("deser={:?}, orig={:?}", deserialized, dealing.public_coefficients);
        }

        // Verify t dealings
        let mut verified_dealings = Vec::new();
        for i in 0..threshold {
            if verify_sharing(
                &sharing_instances[i],
                &dealings[i].zk_proof_correct_sharing,
                &cl,
            ) == Ok(())
            {
                println!("COOL");
                verified_dealings.push(dealings[i].clone());
            } else {
                println!("NOOP");
            }
        }

        // (node's own dealing need not to be verified)

        assert!(verified_dealings.len() >= threshold);
        // the dealing phase verified successfully, we can now create a transcript
        // of its execution to extract the DKG master public key, and for the nodes
        // participating in the DKG extract a share of the master private key.

        // the participants must agree on a single transcript
        // to do so, they post their dealings on-chain, then monitor the chain
        // for new dealings and collect them until they reach a threshold

        // each participant extracts its private key share
        let mut skshare: Vec<BIG> = vec![];

        let mut pks = vec![];
        let mut committee_pks = vec![];
        for i in 0..threshold {
            //let mut dealings = verified_dealings.clone();
            //dealings.remove(i);
            let (sk, committee_pk, pk_shares, public_poly) =
                aggregate_dealings(&cl, &verified_dealings, &sks[i], i, config.total_nodes)
                    .unwrap();

            pks.push(pk_shares.clone());
            skshare.push(sk);
            committee_pks.push(committee_pk.clone());
            //let gsk = ECP::generator().mul(&sk);
            let gsk = ECP::generator().mul(&sk);
            println!("===========");
            println!("pks={:?}", pk_shares);
            println!("sk={:?}", sk);
            println!("g^sk={:?}", gsk);
            println!("ppoly={:?}", public_poly);
            println!("cpk={:?}", committee_pk);

            assert!(pk_shares[i].equals(&gsk));

            // taken from https://github.com/anoma/ferveo/blob/main/tpke/src/hash_to_curve.rs#L94
            /* For arcane reasons, miracl_core uses an extra leading byte,
            which is always set to either 0x02 or 0x03 for compressed representations,
            and set to 0x04 for uncompressed representations. */

            let mut compressed = [0u8; 49];

            println!("is INFTY {}", committee_pk.is_infinity());
            committee_pk.tobytes(&mut compressed, true);
            let x = committee_pk.getx();
            let y = committee_pk.gety();
            println!(
                "committee PK={:?}, tobytes={:?}, x={:?}, y={:?}",
                committee_pk, compressed, x, y
            );
            let mut compressed_rev = [0u8; 48];
            compressed_rev.clone_from_slice(&compressed[1..]);
            compressed_rev[000..048].reverse();
            println!("compressed_rev={:?}", compressed_rev);
            /*let pk = ark_bls12_381::G1Affine::deserialize_with_mode(
                &compressed_rev[..],
                Compress::Yes,
                Validate::Yes,
            );
            println!("pkkk  =  {:?}", pk);
            let pk = pk.unwrap();
            //assert!(pk.is_on_curve());
            println!("PK={:?}", pk);*/

            let mut x_ = [0u8; 48];
            x.tobytes(&mut x_);
            let mut y_ = [0u8; 48];
            y.tobytes(&mut y_);
            // Convert [u8; 48] to [u64; 6] in little-endian format

            let x: &[u64] = bytemuck::try_cast_slice(&x_).unwrap();
            let y: &[u64] = bytemuck::try_cast_slice(&y_).unwrap();

            let mut x_array: [u64; 6] = [0; 6];
            x_array.copy_from_slice(x);

            let mut y_array: [u64; 6] = [0; 6];
            y_array.copy_from_slice(y);

            x_array.reverse();
            y_array.reverse();
            println!("x={:?}, y={:?}", x_array, y_array);

            // Convert hexadecimal string to decimal string
            let decimal_string_x =
                match BigUint::parse_bytes(committee_pk.getx().to_string().as_bytes(), 16) {
                    Some(bigint) => bigint.to_string(),
                    None => {
                        panic!("Invalid hexadecimal string");
                    }
                };
            let decimal_string_y =
                match BigUint::parse_bytes(committee_pk.gety().to_string().as_bytes(), 16) {
                    Some(bigint) => bigint.to_string(),
                    None => {
                        panic!("Invalid hexadecimal string");
                    }
                };

            let pk_ark = ark_bls12_381::G1Affine::new(
                ark_bls12_381::Fq::from_str(&*decimal_string_x).unwrap(), //BigInt::new(x_array)),
                ark_bls12_381::Fq::from_str(&*decimal_string_y).unwrap(), //ark_bls12_381::Fq::new(BigInt::new(y_array)),
            );
            println!("PK ARK={:?}", pk_ark);

            let generator = ECP::generator();

            // Convert hexadecimal string to decimal string
            let dsx = match BigUint::parse_bytes(committee_pk.getx().to_string().as_bytes(), 16) {
                Some(bigint) => bigint.to_string(),
                None => {
                    panic!("Invalid hexadecimal string");
                }
            };
            let dsy = match BigUint::parse_bytes(committee_pk.gety().to_string().as_bytes(), 16) {
                Some(bigint) => bigint.to_string(),
                None => {
                    panic!("Invalid hexadecimal string");
                }
            };

            let gene = ark_bls12_381::G1Affine::new(
                ark_bls12_381::Fq::from_str(&*dsx).unwrap(), //BigInt::new(x_array)),
                ark_bls12_381::Fq::from_str(&*dsy).unwrap(), //ark_bls12_381::Fq::new(BigInt::new(y_array)),
            );

            let mut compressed = [0u8; 48];
            let gene2 = ark_bls12_381::G1Affine::serialize_compressed(&gene, &mut compressed[..]);
            let gene2 = G1Affine::from_compressed(&compressed).unwrap();
            println!("GENERATOR={:?}, {}", compressed, gene2);
            println!("GENERATOR EC={:?}", ECP::generator());

            let mut compressed = [0u8; 48];
            let pk = ark_bls12_381::G1Affine::serialize_compressed(&pk_ark, &mut compressed[..]);
            let pk = G1Affine::from_compressed(&compressed).unwrap();
            /*
            let pk = G1Affine::from_raw_unchecked(
                Fp::from_raw_unchecked(result_x),
                Fp::from_raw_unchecked(result_y),
                false,
            );*/

            let pks: Vec<Option<_>> = pk_shares.iter().map(|e| Some(e.clone())).collect();
            let public_key = combine_public_keys_ecp(pks.as_slice(), threshold - 1).unwrap();
            println!("pk={:?}, {:?}, {:?}", public_key, committee_pk, pk);
            assert!(public_key.equals(&committee_pk));
            // deserialization of public key OK!

            println!("===========");
        }

        let mut compressed = [0u8; 49];

        println!("is INFTY {}", committee_pks[0].is_infinity());
        committee_pks[0].tobytes(&mut compressed, true);
        let x = committee_pks[0].getx();
        let y = committee_pks[0].gety();
        println!(
            "committee PK={:?}, tobytes={:?}, x={:?}, y={:?}",
            committee_pks[0], compressed, x, y
        );
        let mut compressed_rev = [0u8; 48];
        compressed_rev.clone_from_slice(&compressed[1..]);
        compressed_rev[000..048].reverse();
        println!("compressed_rev={:?}", compressed_rev);
        /*let pk = ark_bls12_381::G1Affine::deserialize_with_mode(
            &compressed_rev[..],
            Compress::Yes,
            Validate::Yes,
        );
        println!("pkkk  =  {:?}", pk);
        let pk = pk.unwrap();
        //assert!(pk.is_on_curve());
        println!("PK={:?}", pk);*/

        let mut x_ = [0u8; 48];
        x.tobytes(&mut x_);
        let mut y_ = [0u8; 48];
        y.tobytes(&mut y_);
        // Convert [u8; 48] to [u64; 6] in little-endian format

        let x: &[u64] = bytemuck::try_cast_slice(&x_).unwrap();
        let y: &[u64] = bytemuck::try_cast_slice(&y_).unwrap();

        let mut x_array: [u64; 6] = [0; 6];
        x_array.copy_from_slice(x);

        let mut y_array: [u64; 6] = [0; 6];
        y_array.copy_from_slice(y);

        x_array.reverse();
        y_array.reverse();
        println!("x={:?}, y={:?}", x_array, y_array);

        // Convert hexadecimal string to decimal string
        let decimal_string_x =
            match BigUint::parse_bytes(committee_pks[0].getx().to_string().as_bytes(), 16) {
                Some(bigint) => bigint.to_string(),
                None => {
                    panic!("Invalid hexadecimal string");
                }
            };
        let decimal_string_y =
            match BigUint::parse_bytes(committee_pks[0].gety().to_string().as_bytes(), 16) {
                Some(bigint) => bigint.to_string(),
                None => {
                    panic!("Invalid hexadecimal string");
                }
            };

        let pk_ark = ark_bls12_381::G1Affine::new(
            ark_bls12_381::Fq::from_str(&*decimal_string_x).unwrap(), //BigInt::new(x_array)),
            ark_bls12_381::Fq::from_str(&*decimal_string_y).unwrap(), //ark_bls12_381::Fq::new(BigInt::new(y_array)),
        );
        println!("PK ARK={:?}", pk_ark);

        let mut compressed = [0u8; 48];
        let pk = ark_bls12_381::G1Affine::serialize_compressed(&pk_ark, &mut compressed[..]);
        let pk = G1Affine::from_compressed(&compressed).unwrap();

        let pks: Vec<Option<_>> = pks[0].iter().map(|e| Some(e.clone())).collect();
        let public_key = combine_public_keys_ecp(pks.as_slice(), threshold - 1).unwrap();
        println!("pk={:?}, {:?}, {:?}", public_key, committee_pks[0], pk);
        assert!(public_key.equals(&committee_pks[0]));
        // deserialization of public key OK!

        let skss: Vec<_> = skshare.clone().into_iter().take(threshold).collect();
        let secret_key = combined_secret_key(skss.as_slice());

        println!(
            "sk={:?}, g^sk={:?}, pk={:?}",
            secret_key,
            ECP::generator().mul(&secret_key),
            public_key
        );
        //assert!(public_key.equals(&ECP::generator().mul(&secret_key)));
        assert!(public_key.equals(&ECP::generator().mul(&secret_key)));

        let mut rng = rand::thread_rng();
        let mut msg = [0u8; 32];
        rng.fill(&mut msg);
        println!("key={:?}", msg);
        let enc = Ciphertext::encrypt(&msg, keccak_256(&msg), &pk).unwrap();

        let uhw = enc.verify_decode().unwrap();
        let dsks: Vec<DSH> = skshare
            .iter()
            .enumerate()
            .map(|(i, sk)| {
                let mut array_u8_32: [u8; 48] = [0u8; 48];
                sk.tobytes(&mut array_u8_32);
                //println!("res2={:?}, len={}", array_u8_32, array_u8_32.len());
                let mut res = &mut array_u8_32[16..];
                //res.reverse();
                let res: &[u8] = res;

                let sk = Scalar::from_bytes_be(<&[u8; 32]>::try_from(res).unwrap()).unwrap();
                println!("sk={:?}", sk);
                let sk = SecretKeyShare::new(i as u8, sk);
                DecryptionShare::create(&uhw, &sk)
                    .decode_unchecked()
                    .unwrap()
            })
            .collect();

        let valid_key_shares: Vec<DSH> = dsks.into_iter().take(threshold as usize).collect();
        let key = DecryptionShare::combine(valid_key_shares.as_slice()).unwrap();
        println!("KEY G1 = {}", key);

        assert_eq!(enc.decrypt_checked(&key).unwrap(), msg);

        let invalid_key_shares: Vec<DSH> = valid_key_shares
            .into_iter()
            .take((threshold - 1) as usize)
            .collect();
        let invalid_key = DecryptionShare::combine(invalid_key_shares.as_slice()).unwrap();

        assert!(enc.decrypt_checked(&invalid_key).is_err());
    }
}
