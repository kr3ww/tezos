// SPDX-FileCopyrightText: 2024 Nomadic Labs <contact@nomadic-labs.com>
//
// SPDX-License-Identifier: GPL v3

use std::env;
use std::fmt::format;
// specify rollup node endpoint
// use rollup node cli to send a message to the rollup node
use std::process::Command;

use bicycl::b_i_c_y_c_l::{CLHSMqk, Mpz, RandGen, QFI};
use bicycl::cpp_core::CppBox;
use bicycl::cpp_std::VectorOfUchar;
use bicycl::{
    cpp_core, rust_vec_to_cpp, CiphertextBox, MpzBox, PublicKeyBox, QFIBox, SecretKeyBox,
};
use classgroup::cg_encryption::{decrypt, encrypt_all, keygen};
use classgroup::errors::InvalidArgumentError;
use classgroup::interpolate::{interpolate_g1, x_for_index};
use classgroup::nidkg_dealing::{aggregate_dealings, Dealing};
use classgroup::nidkg_zk_share::{
    get_cgdkg_zk_share_g, prove_sharing, verify_sharing, SharingInstance, SharingWitness,
};
use classgroup::polynomial::Polynomial;
use classgroup::public_coefficients::PublicCoefficients;
use classgroup::rng::{RAND_ChaCha20, RAND_OsRng};
use classgroup::utils::get_cl;
use miracl_core_bls12381::bls12381::big;
use miracl_core_bls12381::bls12381::big::BIG;
use miracl_core_bls12381::bls12381::ecp::ECP;
use miracl_core_bls12381::rand::RAND;
use rand::rngs::OsRng;
use regex::Regex;
use serde::__private::de::Content::U64;
use serde::{Deserialize, Serialize};

struct DkgConfig {
    total_nodes: usize,
    threshold: usize,
}

#[derive(Serialize, Deserialize)]
struct Deal {
    dealing: Dealing,
    sharing_instance: SharingInstance,
}

fn initialize(dkg_config: &DkgConfig, rng: &mut impl RAND) -> (Vec<BIG>, PublicCoefficients) {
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

fn gen_dealing(
    config: &DkgConfig,
    cl: &CppBox<CLHSMqk>,
    rng: &mut impl miracl_core_bls12381::rand::RAND,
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

fn get_random_seed() -> Result<[u8; 32], getrandom::Error> {
    let mut buf = [0u8; 32];
    getrandom::getrandom(&mut buf)?;
    Ok(buf)
}
fn main() {
    let args: Vec<String> = env::args().collect();

    //println!("{}, {}", args[0], args[1]);
    let index_: u8 = args[1].parse().unwrap();

    let seed = get_random_seed().unwrap();
    let seed_cpp = unsafe { rust_vec_to_cpp(seed.to_vec()) };
    let ref_seed: cpp_core::Ref<VectorOfUchar> = unsafe { cpp_core::Ref::from_raw_ref(&seed_cpp) };
    let seed_mpz = unsafe { Mpz::from_vector_of_uchar(ref_seed) };
    let ref_seed_mpz: cpp_core::Ref<Mpz> = unsafe { cpp_core::Ref::from_raw_ref(&seed_mpz) };
    // TODO pass custom RNG to gmp’s randstate https://docs.rs/rug/latest/src/rug/rand.rs.html#259-275
    let mut rng = RAND_OsRng::new();
    let mut rng_cpp = unsafe { RandGen::new_1a(ref_seed_mpz) };
    let cl = get_cl();

    let total_nodes: usize = 10;
    let threshold: usize = 4; // < number_of_participants / 2

    let config = DkgConfig {
        total_nodes,
        threshold,
    };

    let associated_data = Vec::new();

    let (sk, pk, _pop) = keygen(&cl, &mut rng_cpp, &associated_data);

    // TODO add a tag for the kind of message for the kernel
    let pk_bytes = unsafe { pk.to_bytes() };

    // Define the command and arguments
    let command = "../../octez-client";
    let args = [
        "send",
        "smart",
        "rollup",
        "message",
        &format!("hex: [ \"00{}\" ]", hex::encode(pk_bytes)),
        "from",
        &format!("operator{}", index_),
    ];

    // Construct the command string for printing
    let command_string = format!("{} {}", command, args.join(" "));

    // Print the command string
    //println!("Executing command: {}", command_string);

    let mut retry = true;
    while retry {
        // Execute the command
        let output = Command::new(command).args(&args).output().unwrap();

        if output.status.success() {
            //println!("Command executed successfully");
            let stdout = String::from_utf8_lossy(&output.stdout);
            //println!("Output: {}", stdout);
            retry = false;
        } else {
            //e//println!("Command failed to execute");
            //let stderr = String::from_utf8_lossy(&output.stderr);
            //e//println!("Error: {}", stderr);
        }
    }

    // read pk_0,.., pk_N
    // Define the command and arguments
    let mut pks = vec![];
    let mut i = 0;
    loop {
        if i == total_nodes {
            break;
        }
        let command = "wget";
        let args = [
            "-q",
            "-O",
            "-",
            &format!(
                "localhost:8932/global/block/head/durable/wasm_2_0_0/value?key=/pk_{}",
                i
            ),
        ];

        // Construct the command string for printing
        let command_string = format!("{} {}", command, args.join(" "));

        // Execute the command
        let output = Command::new(command).args(&args).output().unwrap();

        let res = output.stdout;
        let res = String::from_utf8_lossy(&*res);

        // Regular expression to match hexadecimal sequences of varying lengths
        let re = Regex::new(r"[0-9a-fA-F]+").unwrap();

        // Find all matches in the string
        for cap in re.captures_iter(&*res).take(1) {
            println!("Found hex: {}", &cap[0]);
            // Print the command string
            println!("Executing command: {}", command_string);

            println!("res={:?}", cap[0].to_string());
            let res = hex::decode(&cap[0]).unwrap();

            // store them in pks
            pks.push(unsafe { PublicKeyBox::from_bytes(res.as_slice(), &cl) }.unwrap());
            i += 1;
            println!("Done {}!", i);
        }
    }

    let dealing = gen_dealing(&config, &cl, &mut rng, &mut rng_cpp, &pks);

    // then store dealing
    let deal = Deal {
        dealing: dealing.0,
        sharing_instance: dealing.1,
    };

    let my_deal = bincode::serialize(&deal).unwrap();
    //println!("dealing for {}={:?}", index_, hex::encode(my_deal.clone()));

    let msgs = my_deal.chunks(4000);

    for (i, m) in msgs.enumerate() {
        // Define the command and arguments
        let command = "../../octez-client";
        let args = [
            "send",
            "smart",
            "rollup",
            "message",
            &format!(
                "hex: [ \"01{}{}{}\" ]",
                hex::encode([index_]),
                hex::encode([i as u8]),
                hex::encode(m)
            ),
            "from",
            &format!("operator{}", index_),
        ];

        // Construct the command string for printing
        let command_string = format!("{} {}", command, args.join(" "));

        let mut retry = true;
        while retry {
            // Execute the command
            let output = Command::new(command).args(&args).output().unwrap();

            if output.status.success() {
                // Print the command string
                //println!("Executing command: {}", command_string);

                //println!("Command executed successfully");
                let stdout = String::from_utf8_lossy(&output.stdout);
                //println!("Output: {}", stdout);
                retry = false;
            } else {
                //e//println!("Command failed to execute");
                //let stderr = String::from_utf8_lossy(&output.stderr);
                //e//println!("Error: {}", stderr);
            }
        }
    }

    let mut verified_dealings = vec![];
    let mut i = 0;
    println!("Dealing SENT! {}", index_);
    loop {
        // TODO actually wait for more than threshold of 4, with a timeout
        // or maybe keep refreshing keys in a separate process?
        if verified_dealings.len() == total_nodes {
            //println!("exiting loop");
            break;
        }
        let command = "wget";
        let args = [
            "-q",
            "-O",
            "-",
            &format!(
                "localhost:8932/global/block/head/durable/wasm_2_0_0/value?key=/dealing_{}",
                i
            ),
        ];

        // Construct the command string for printing
        let command_string = format!("{} {}", command, args.join(" "));
        ////println!("executing command");

        let mut retry = true;

        while retry {
            // Execute the command
            let output = Command::new(command).args(&args).output().unwrap();

            let res = output.stdout;

            let res = String::from_utf8_lossy(&*res);
            ////println!(" command output {}", res);
            // Regular expression to match hexadecimal sequences of varying lengths
            let re = Regex::new(r"[0-9a-fA-F]+").unwrap();

            // Find all matches in the string
            for cap in re.captures_iter(&*res).take(1) {
                println!("Found hex: {}", &cap[0]);
                // Print the command string
                println!("Executing command: {}", command_string);

                //println!("res={:?}", cap[0].to_string());
                let res = hex::decode(&cap[0]).unwrap();

                let res = bincode::deserialize(&res);
                if let Err(e) = res {
                    println!("error {}", e);
                } else {
                    let deal: Deal = res.unwrap();
                    if verify_sharing(
                        &deal.sharing_instance,
                        &deal.dealing.zk_proof_correct_sharing,
                        &cl,
                    ) == Ok(())
                    {
                        println!("COOL");
                        verified_dealings.push(deal);
                    } else {
                        println!("NOOP");
                    }
                    i += 1;
                    println!("Done {}!", i);
                    retry = false;
                }
            }
        }
    }

    println!("done verifying {} dealings", verified_dealings.len());

    // TODO equal for structs
    let node_idx = verified_dealings
        .iter()
        .position(|e| bincode::serialize(e).unwrap().eq(&my_deal.clone()))
        .unwrap();
    // TODO if node is past threshold then this will fail, should be "fixed" with the timeout

    println!("node_idx {}", node_idx);
    let verified_dealings = verified_dealings.into_iter().map(|e| e.dealing).collect();
    let (sk, committee_pk, pk_shares, public_poly) =
        aggregate_dealings(&cl, &verified_dealings, &sk, node_idx, config.total_nodes).unwrap();

    println!("Generated PK {}, and sk share {}", committee_pk, sk);
}
