// SPDX-FileCopyrightText: 2025 Functori <contact@functori.com>
//
// SPDX-License-Identifier: MIT

use derivation_path::DerivationPath;

pub fn seed_of_mnemonic(mnemonic_words: &str, passphrase: &str) -> [u8; 64] {
    let mnemonic = bip39::Mnemonic::parse_normalized(mnemonic_words).unwrap();
    mnemonic.to_seed_normalized(passphrase)
}

pub fn ed25519_from_seed_and_derivation_path(seed: [u8; 64], derivation_path: &str) -> [u8; 32] {
    use ed25519_dalek_bip32::ExtendedSigningKey;
    let ex_sk = ExtendedSigningKey::from_seed(&seed).unwrap();
    let path: DerivationPath = derivation_path.parse().unwrap();
    let ex_sk = ex_sk.derive(&path).unwrap();
    ex_sk.signing_key.to_bytes()
}

pub fn secp256k1_from_seed_and_derivation_path(seed: [u8; 64], derivation_path: &str) -> [u8; 32] {
    use derivation_path::ChildIndex;
    use hdwallet::{
        extended_key::ExtendedPrivKey,
        key_chain::{chain_path::ChainPath, DefaultKeyChain, KeyChain},
        // traits::Serialize,
    };
    let ex_sk = ExtendedPrivKey::with_seed(&seed).unwrap();
    println!("ChainCode {}", hex::encode(&ex_sk.chain_code));
    println!("Sk {}", hex::encode(&ex_sk.private_key.as_ref()));
    let key_chain = DefaultKeyChain::new(ex_sk);
    let path: DerivationPath = derivation_path.parse().unwrap();
    let path: &[ChildIndex] = path.path();
    let mut vec: Vec<Vec<ChildIndex>> = Vec::new();
    for index in path {
        let mut p: Vec<ChildIndex> = if vec.is_empty() {
            Vec::new()
        } else {
            vec[vec.len() - 1].clone()
        };
        p.push(index.clone());
        vec.push(p);
    }
    let mut paths: Vec<String> = Vec::new();
    for p in vec {
        paths.push(DerivationPath::new(p).to_string());
    }
    for path in paths {
        let path: ChainPath = path.into();
        let (ex_sk, d) = key_chain.derive_private_key(path).unwrap();
        match d.key_index {
            None => {
                println!("Index None");
            }
            Some(index) => {
                println!("Index {:08x}", index.raw_index());
            }
        }
        println!("Index {:02}", d.depth);
        println!("ChainCode {}", hex::encode(&ex_sk.chain_code));
        println!("Sk {}", hex::encode(&ex_sk.private_key.as_ref()));
        match d.parent_key {
            None => {
                println!("Parent ChainCode None");
                println!("Parent Sk None");
            }
            Some(ex_sk) => {
                println!("Parent ChainCode {}", hex::encode(&ex_sk.chain_code));
                println!("Parent Sk {}", hex::encode(&ex_sk.private_key.as_ref()));
            }
        }
    }
    let path: ChainPath = derivation_path.into();
    let (ex_sk, _) = key_chain.derive_private_key(path).unwrap();
    let key = ex_sk.private_key.secret_bytes();
    println!("{}", hex::encode(key));
    key
}

pub fn secp256k1_2_from_seed_and_derivation_path(
    seed: [u8; 64],
    derivation_path: &str,
) -> [u8; 32] {
    use walletd_hd_key::{HDKey, HDNetworkType, Seed};
    let ex_sk = HDKey::new(
        Seed::from(&seed as &[u8]),
        HDNetworkType::MainNet,
        derivation_path,
    )
    .unwrap();
    ex_sk.extended_private_key().unwrap().to_bytes()
}

pub fn with_seed(
    seed: &[u8],
) -> Result<hdwallet::extended_key::ExtendedPrivKey, hdwallet::error::Error> {
    use hdwallet::extended_key::ExtendedPrivKey;
    let signature = {
        let signing_key = ring::hmac::Key::new(ring::hmac::HMAC_SHA512, b"Nist256p1 seed");
        let mut h = ring::hmac::Context::with_key(&signing_key);
        h.update(seed);
        h.sign()
    };
    let sig_bytes = signature.as_ref();
    let (key, chain_code) = sig_bytes.split_at(sig_bytes.len() / 2);
    let private_key = secp256k1::SecretKey::from_slice(key)?;
    Ok(ExtendedPrivKey {
        private_key,
        chain_code: chain_code.to_vec(),
    })
}

pub fn p256_from_seed_and_derivation_path(seed: [u8; 64], derivation_path: &str) -> [u8; 32] {
    use derivation_path::ChildIndex;
    use hdwallet::key_chain::{chain_path::ChainPath, DefaultKeyChain, KeyChain};
    let ex_sk = with_seed(&seed).unwrap();
    println!("ChainCode {}", hex::encode(&ex_sk.chain_code));
    println!("Sk {}", hex::encode(&ex_sk.private_key.as_ref()));
    let key_chain = DefaultKeyChain::new(ex_sk);
    let path: DerivationPath = derivation_path.parse().unwrap();
    let path: &[ChildIndex] = path.path();
    let mut vec: Vec<Vec<ChildIndex>> = Vec::new();
    for index in path {
        let mut p: Vec<ChildIndex> = if vec.is_empty() {
            Vec::new()
        } else {
            vec[vec.len() - 1].clone()
        };
        p.push(index.clone());
        vec.push(p);
    }
    let mut paths: Vec<String> = Vec::new();
    for p in vec {
        paths.push(DerivationPath::new(p).to_string());
    }
    for path in paths {
        let path: ChainPath = path.into();
        let (ex_sk, d) = key_chain.derive_private_key(path).unwrap();
        match d.key_index {
            None => {
                println!("Index None");
            }
            Some(index) => {
                println!("Index {:08x}", index.raw_index());
            }
        }
        println!("Depth {:02}", d.depth);
        println!("ChainCode {}", hex::encode(&ex_sk.chain_code));
        println!("Sk {}", hex::encode(&ex_sk.private_key.as_ref()));
        match d.parent_key {
            None => {
                println!("Parent ChainCode None");
                println!("Parent Sk None");
            }
            Some(ex_sk) => {
                println!("Parent ChainCode {}", hex::encode(&ex_sk.chain_code));
                println!("Parent Sk {}", hex::encode(&ex_sk.private_key.as_ref()));
            }
        }
    }
    let path: ChainPath = derivation_path.into();
    let (ex_sk, _) = key_chain.derive_private_key(path).unwrap();
    let key = ex_sk.private_key.secret_bytes();
    println!("{}", hex::encode(key));
    key
}

// pub fn new_master(
//     seed: walletd_hd_key::Seed,
//     network_type: walletd_hd_key::HDNetworkType,
// ) -> Result<walletd_hd_key::HDKey, walletd_hd_key::Error> {
//     use hmac::{Hmac, Mac};
//     use sha2::Sha512;
//     use walletd_hd_key::{
//         ExtendedPrivateKey, ExtendedPublicKey, FromStr, HDKey, HDPath, HDPurpose,
//     };
//     let mut mac: Hmac<Sha512> = Hmac::new_from_slice(b"Nist256p1 seed")
//         .map_err(|e| walletd_hd_key::Error::HmacSha512(e.to_string()))?; // the "Bitcoin seed" string is specified in the bip32 protocol
//     mac.update(seed.as_bytes());
//     let hmac = mac.finalize().into_bytes();
//     let mut extended_private_key_bytes = [0u8; 32];
//     extended_private_key_bytes.copy_from_slice(&hmac[0..32]);
//     let mut chain_code = [0u8; 32];
//     chain_code.copy_from_slice(&hmac[32..]);
//     let extended_private_key = ExtendedPrivateKey::from_slice(&extended_private_key_bytes)?;
//     let extended_public_key = ExtendedPublicKey::from_private_key(&extended_private_key);
//     Ok(HDKey {
//         master_seed: seed,
//         chain_code,
//         extended_private_key: Some(extended_private_key),
//         extended_public_key: Some(extended_public_key),
//         depth: 0,
//         parent_fingerprint: [0u8; 4],
//         derivation_path: HDPath::from_str("m")?,
//         network: network_type,
//         child_index: 0,
//         derivation_purpose: HDPurpose::default(),
//     })
// }

// pub fn p256_from_seed_and_derivation_path(seed: [u8; 64], derivation_path: &str) -> [u8; 32] {
//     use derivation_path::ChildIndex;
//     use walletd_hd_key::{HDNetworkType, Seed};
//     let key_chain = new_master(Seed::from(&seed as &[u8]), HDNetworkType::MainNet).unwrap();
//     let path: DerivationPath = derivation_path.parse().unwrap();
//     let path: &[ChildIndex] = path.path();
//     let mut vec: Vec<Vec<ChildIndex>> = Vec::new();
//     for index in path {
//         let mut p: Vec<ChildIndex> = if vec.is_empty() {
//             Vec::new()
//         } else {
//             vec[vec.len() - 1].clone()
//         };
//         p.push(index.clone());
//         vec.push(p);
//     }
//     let mut paths: Vec<String> = Vec::new();
//     for p in vec {
//         paths.push(DerivationPath::new(p).to_string());
//     }
//     for path in paths {
//         let ex_sk = key_chain.derive(&path).unwrap();
//         println!("Index {:08x}", ex_sk.child_index);
//         println!("Depth {:02}", ex_sk.depth);
//         println!("ChainCode {}", hex::encode(ex_sk.chain_code));
//         println!(
//             "Sk {}",
//             hex::encode(ex_sk.extended_private_key().unwrap().to_bytes())
//         );
//     }
//     let ex_sk = key_chain.derive(derivation_path).unwrap();
//     let key = ex_sk.extended_private_key().unwrap().to_bytes();
//     println!("{}", hex::encode(key));
//     key
// }

pub fn bls_from_seed_and_derivation_path(seed: [u8; 64], derivation_path: &str) -> [u8; 32] {
    let path: DerivationPath = derivation_path.parse().unwrap();
    let mut sk = blst::min_pk::SecretKey::derive_master_eip2333(&seed as &[u8]).unwrap();
    for index in &path {
        sk = sk.derive_child_eip2333(index.to_bits());
    }
    sk.to_bytes()
}

pub fn bls_2_from_seed_and_derivation_path(seed: [u8; 64], derivation_path: &str) -> [u8; 32] {
    use blastkids::kdf;
    let path: DerivationPath = derivation_path.parse().unwrap();
    let mut sk = kdf::derive_master_sk(&seed as &[u8]).unwrap();
    for index in &path {
        sk = kdf::ckd_sk_hardened(&sk, index.to_bits());
    }
    sk.to_be_bytes()
}

#[cfg(test)]
mod tests {
    use super::*;
    use hex;
    use paste::paste;

    // Seed bytes generated in python using `Bip39SeedGenerator(mnemonic_words).Generate(passphrase).hex()` from the `bip_utils` lib

    #[test]
    fn mnemonic_24_words_with_no_passphrase() {
        let seed = seed_of_mnemonic(
            "zebra zebra zebra zebra zebra zebra zebra zebra zebra zebra zebra zebra zebra zebra zebra zebra zebra zebra zebra zebra zebra zebra zebra zebra",
            ""
        );
        assert_eq!(hex::encode(seed), "fb9f35d309ebe0a22eb0c9390199533c2da21c5daeb8820b7be90c45c9de46ffd8e3abefc2c0ded2e704ee2d2200b9aa0250d4900838c3ff0917da60034799c1")
    }

    #[test]
    fn mnemonic_12_words_with_passphrase() {
        let seed = seed_of_mnemonic(
            "prefer wait flock brown volume recycle scrub elder rate pair twenty giant",
            "myPassPhrase",
        );
        assert_eq!(hex::encode(seed), "d05505905a5b0741c5dd8831ac6a95e6cd3a3fe65423fa4280817a1ea4ee8f291233dbaa103f155041e4293001e44292de13b08d1f9201dba9b60414d475c12f")
    }

    // #[test]
    // fn display_in() {
    //     let seed = seed_of_mnemonic("zebra zebra zebra zebra zebra zebra zebra zebra zebra zebra zebra zebra zebra zebra zebra zebra zebra zebra zebra zebra zebra zebra zebra zebra", "");
    //     let key = secp256k1_from_seed_and_derivation_path(seed, "m/44'/1729'/0'/0'");
    //     assert_eq!(
    //         hex::encode(key),
    //         "7f667b8863e8b72738077c4de2b57dc744ebb7b0f1182072eafd782ff8cd4c2b"
    //     );
    // }

    #[test]
    fn display_in_p256() {
        let seed = seed_of_mnemonic("zebra zebra zebra zebra zebra zebra zebra zebra zebra zebra zebra zebra zebra zebra zebra zebra zebra zebra zebra zebra zebra zebra zebra zebra", "");
        let key = p256_from_seed_and_derivation_path(seed, "m/44'/1729'/51'/123'");
        assert_eq!(
            hex::encode(key),
            "555c11a02098f87b36373ca4754149d1c77ffd91e92c875e10730bda3b533b6b"
        );
    }

    macro_rules! test_hd {
        ($name:ident, $hd_func:expr, $seed:expr, $passphrase:expr, $derivationpath:expr, $res:expr) => {
            // #[test]
            // fn $name() {
            //     let seed = seed_of_mnemonic($seed, $passphrase);
            //     let key = $hd_func(seed, $derivationpath);
            //     assert_eq!(hex::encode(key), $res);
            // }
        };
    }

    macro_rules! test_all_hd_hardened {
        ($name:ident,
         $res_24_no_pass_hard:expr,
         $res_12_no_pass_hard:expr,
         $res_24_pass_hard:expr,
         $res_12_pass_hard:expr $(,)?) => {
            paste! {

                test_hd!(
                    [<$name _24_no_pass_hard>],
                    [<$name _from_seed_and_derivation_path>],
                    "zebra zebra zebra zebra zebra zebra zebra zebra zebra zebra zebra zebra zebra zebra zebra zebra zebra zebra zebra zebra zebra zebra zebra zebra",
                    "",
                    "m/44'/1729'/0'/0'",
                    $res_24_no_pass_hard
                );

                test_hd!(
                    [<$name _12_no_pass_hard>],
                    [<$name _from_seed_and_derivation_path>],
                    "prefer wait flock brown volume recycle scrub elder rate pair twenty giant",
                    "",
                    "m/44'/1729'/0'/0'",
                    $res_12_no_pass_hard
                );

                test_hd!(
                    [<$name _24_pass_hard>],
                    [<$name _from_seed_and_derivation_path>],
                    "zebra zebra zebra zebra zebra zebra zebra zebra zebra zebra zebra zebra zebra zebra zebra zebra zebra zebra zebra zebra zebra zebra zebra zebra",
                    "myPassPhrase",
                    "m/44'/1729'/0'/0'",
                    $res_24_pass_hard
                );

                test_hd!(
                    [<$name _12_pass_hard>],
                    [<$name _from_seed_and_derivation_path>],
                    "prefer wait flock brown volume recycle scrub elder rate pair twenty giant",
                    "myPassPhrase",
                    "m/44'/1729'/0'/0'",
                    $res_12_pass_hard
                );

            }
        };
    }

    macro_rules! test_all_hd_no_hardened {
        ($name:ident,
         $res_24_no_pass_no_hard:expr,
         $res_12_no_pass_no_hard:expr,
         $res_24_pass_no_hard:expr,
         $res_12_pass_no_hard:expr $(,)?) => {
            paste! {

                test_hd!(
                    [<$name _24_no_pass_no_hard>],
                    [<$name _from_seed_and_derivation_path>],
                    "zebra zebra zebra zebra zebra zebra zebra zebra zebra zebra zebra zebra zebra zebra zebra zebra zebra zebra zebra zebra zebra zebra zebra zebra",
                    "",
                    "m/44'/1729'/0/0",
                    $res_24_no_pass_no_hard
                );

                test_hd!(
                    [<$name _12_no_pass_no_hard>],
                    [<$name _from_seed_and_derivation_path>],
                    "prefer wait flock brown volume recycle scrub elder rate pair twenty giant",
                    "",
                    "m/44'/1729'/0/0",
                    $res_12_no_pass_no_hard
                );

                test_hd!(
                    [<$name _24_pass_no_hard>],
                    [<$name _from_seed_and_derivation_path>],
                    "zebra zebra zebra zebra zebra zebra zebra zebra zebra zebra zebra zebra zebra zebra zebra zebra zebra zebra zebra zebra zebra zebra zebra zebra",
                    "myPassPhrase",
                    "m/44'/1729'/0/0",
                    $res_24_pass_no_hard
                );

                test_hd!(
                    [<$name _12_pass_no_hard>],
                    [<$name _from_seed_and_derivation_path>],
                    "prefer wait flock brown volume recycle scrub elder rate pair twenty giant",
                    "myPassPhrase",
                    "m/44'/1729'/0/0",
                    $res_12_pass_no_hard
                );

            }
        };
    }

    // Key generated in python using `Bip32Slip10Ed25519.FromSeedAndPath(seed_bytes=seed, path=path)` from the `bip_utils` lib
    // Not-hardened indexes are not supported for ed25519 curve

    test_all_hd_hardened!(
        ed25519,
        "1c911564794ca4669d2e6256a082452e6b453a67898ceea162005eede2c25417",
        "d37feb07902ad749efcaaeb75143036966918b280566846577bc8e9b296ea025",
        "b129a24337a79e11d5f8462080b55f6714613890d918942fd06ad8e67f6842d4",
        "e929e66beb9b388760ba093782f967d762f6c8a72e709e0d98728b5847f54a9d",
    );

    // Key generated in python using `Bip32Secp256k1.FromSeedAndPath(seed_bytes=seed, path=path)` from the `bip_utils` lib

    test_all_hd_hardened!(
        secp256k1,
        "7f667b8863e8b72738077c4de2b57dc744ebb7b0f1182072eafd782ff8cd4c2b",
        "edc389dee93d090ef0788c31cc82d531b677725c964a28198eed57e506dc6081",
        "9ad5b5fd2eb5847ecf5b7db7f2826c6fde97bdddadef6ad4a00cd9512635d534",
        "b18d2a159959c519ad832f06871b8066454eec4341b534b1285be91d24349f60",
    );

    test_all_hd_no_hardened!(
        secp256k1,
        "4940ed644b5e984acb66c2f5140c50c3f4ad32a7c9a4b727ecc930a4089a665e",
        "aa515091a86c8ef8ce5f6e6ccd5c4752532708d8da1f2497ce5728baca2215f7",
        "860ec66276823b5e1394c307e0c5cc8985175aa4f51389a528c5aaf0d7d4fc19",
        "4187e057bfbbfb72722da7fa800f01a4938b2c6fc27ccb6c65e1a9cad38ed37b",
    );

    test_all_hd_hardened!(
        secp256k1_2,
        "7f667b8863e8b72738077c4de2b57dc744ebb7b0f1182072eafd782ff8cd4c2b",
        "edc389dee93d090ef0788c31cc82d531b677725c964a28198eed57e506dc6081",
        "9ad5b5fd2eb5847ecf5b7db7f2826c6fde97bdddadef6ad4a00cd9512635d534",
        "b18d2a159959c519ad832f06871b8066454eec4341b534b1285be91d24349f60",
    );

    test_all_hd_no_hardened!(
        secp256k1_2,
        "4940ed644b5e984acb66c2f5140c50c3f4ad32a7c9a4b727ecc930a4089a665e",
        "aa515091a86c8ef8ce5f6e6ccd5c4752532708d8da1f2497ce5728baca2215f7",
        "860ec66276823b5e1394c307e0c5cc8985175aa4f51389a528c5aaf0d7d4fc19",
        "4187e057bfbbfb72722da7fa800f01a4938b2c6fc27ccb6c65e1a9cad38ed37b",
    );

    // Key generated in python using `Bip32Nist256p1.FromSeedAndPath(seed_bytes=seed, path=path)` from the `bip_utils` lib

    // test_all_hd_hardened!(
    //     p256,
    //     "555c11a02098f87b36373ca4754149d1c77ffd91e92c875e10730bda3b533b6b",
    //     "2f1377aa51cc3cfc29cf925e6e7fee18665870b520e6d5eb06fff98be29d9e5f",
    //     "8719aecb109bd40669f092f8894d3399fac152e700f46ab2f7d6088157b0f74c",
    //     "e75bb8e9049ef25f3b1d04b3f21529985c14e6278b94a51ea659ae2732bc203c",
    // );

    // test_all_hd_no_hardened!(
    //     p256,
    //     "f590cf065b653ebec80bf34a32f0b3ec5c7a1c6d78135a03600b095412bc6e2b",
    //     "c8154a79bbeb3bc7192cf9fb4ff16178e5b1dfef8b870b87a6514c25aa82ffe5",
    //     "d2478cd48de757405cce9484932de1b48944d9fe1b17e1e69fcb5c1970c79cfe",
    //     "4e4adcbdc25b8c4a6442c39bc1f69c1200b74eddc69a4632bb74abb131988229",
    // );

    test_all_hd_hardened!(
        p256,
        "5a5a24bef29b85519276eef2e3f755120225147070504083f230dae79ffb9413",
        "dcb99e545d3861e60514970a214cd287faf834c6458be6c3b363384c860934f9",
        "64d29ecec98405606a2f9a6da29cce7a0803f06b4eef7c12974404af6761733b",
        "59ff2a1dcccea746c61fd84ee0a05ab397de1cf019ac540a6c451c902d941ba5",
    );

    test_all_hd_no_hardened!(
        p256,
        "edddc125f6ca73ac3c7fe26a5c0e4782622297da3e89f98620b53234140da782",
        "2cc89114919f701047019a8c3e528ffb2c1c6a7c54396e1503603be21f7d61f9",
        "ed041ed6d259dea308332a75c548e1bbd9b5d4504badfe15ed07725b85eb6fc8",
        "ca77c4f059466dcd10db541c23ba25161b5d7b3fd2456e81536915cd54a1eb5b",
    );

    // Key auto-generated

    test_all_hd_hardened!(
        bls,
        "0b4a597e5e9524ed19fce16acc8101c22b52e9352cc42b6ddb56447f9bea4776",
        "639b85842ef4e0f521d29d2040b1593b65855f440c3c225ca33f814718c664da",
        "5c2313463fb142e1d67cc018ca7c96572c1903eb437b4c1ebe5250d69358b7c0",
        "07b3909a440295124d1ce40aa665d7af792c1e5794f0417cd9036232016b95b8",
    );

    test_all_hd_no_hardened!(
        bls,
        "102fe45d7e7db4874e06f4834e6bf2a38c8fcdcc83b931f92a9f83ba11f365c3",
        "334733a0591cdd1b7bdc7e4c52ab463234d13e297b9cf6fbce396430a0509160",
        "3add0b4894deefde7114c55cf6a6b9f1701bc9feb1271900f255e95f2dd1d487",
        "4509fc45f1df046c9fa7d3d180b84a64ceeb0eaa1a706ed6dc49b48f0781b8d1",
    );

    test_all_hd_hardened!(
        bls_2,
        "0b4a597e5e9524ed19fce16acc8101c22b52e9352cc42b6ddb56447f9bea4776",
        "639b85842ef4e0f521d29d2040b1593b65855f440c3c225ca33f814718c664da",
        "5c2313463fb142e1d67cc018ca7c96572c1903eb437b4c1ebe5250d69358b7c0",
        "07b3909a440295124d1ce40aa665d7af792c1e5794f0417cd9036232016b95b8",
    );

    test_all_hd_no_hardened!(
        bls_2,
        "102fe45d7e7db4874e06f4834e6bf2a38c8fcdcc83b931f92a9f83ba11f365c3",
        "334733a0591cdd1b7bdc7e4c52ab463234d13e297b9cf6fbce396430a0509160",
        "3add0b4894deefde7114c55cf6a6b9f1701bc9feb1271900f255e95f2dd1d487",
        "4509fc45f1df046c9fa7d3d180b84a64ceeb0eaa1a706ed6dc49b48f0781b8d1",
    );
}
