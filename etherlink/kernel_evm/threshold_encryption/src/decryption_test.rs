// SPDX-FileCopyrightText: 2022-2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

use blsttc::{Ciphertext, DecryptionShare, PublicKey as MasterPublicKey, SecretKeySet};
use itertools::Itertools;
use primitive_types::{H160, H256, U256};
use tezos_ethereum::{
    transaction::TransactionType, tx_common::EthereumTransactionCommon,
};

use crate::{
    bundle::{TpkeBundle, TpkeCiphertext},
    crypto::{chacha20_apply, combine_decryption_shares_unverified, keccak256},
    decryption_shares::{TpkeDecryptionShare, TpkeDecryptionShares},
};

fn dummy_transaction() -> EthereumTransactionCommon {
    // Corresponding address: 0xaf1276cbb260bb13deddb4209ae99ae6e497f446
    const SK: &str = "dcdff53b4f013dbcdc717f89fe3bf4d8b10512aae282b48e01d7530470382701";

    // Minimal valid tx: chain_id + nonce + sig
    let tx = EthereumTransactionCommon::new(
        TransactionType::Legacy,
        Some(U256::from(1337)), // Etherlink chain ID
        0,
        U256::zero(),
        U256::zero(),
        0,
        Some(H160::zero()), // burn
        U256::zero(),
        vec![],
        vec![],
        None,
    );
    tx.sign_transaction(SK.to_string()).unwrap()
}

fn bundle_transaction(
    tx: EthereumTransactionCommon,
    mpk: &MasterPublicKey,
    dispute: bool,
) -> (TpkeBundle, Ciphertext) {
    let tx_payload = tx.to_bytes();
    let chacha_key = [2u8; 32];

    let key_hash = if dispute {
        H256::zero()
    } else {
        keccak256(&chacha_key)
    };
    let tx_hash = keccak256(&tx_payload);
    let encrypted_tx = chacha20_apply(&tx_payload, &chacha_key).unwrap();
    let ciphertext = mpk.encrypt(&chacha_key);
    let encrypted_key = ciphertext.clone();

    let bundle = TpkeBundle {
        encrypted_tx,
        encrypted_key: TpkeCiphertext {
            u: encrypted_key.0.to_compressed().to_vec(),
            v: encrypted_key.1,
            w: encrypted_key.2.to_compressed().to_vec(),
        },
        tx_hash,
        key_hash,
        signature: None, // unsigned bundle
    };
    (bundle, ciphertext)
}

fn decrypt_shares(
    ciphertext: &Ciphertext,
    sks: &SecretKeySet,
    num_shares: usize,
) -> (TpkeDecryptionShares, Vec<DecryptionShare>) {
    let shares: Vec<DecryptionShare> = (0..num_shares)
        .map(|i| {
            let sk = sks.secret_key_share(i);
            sk.decrypt_share(&ciphertext).unwrap()
        })
        .collect();

    let res: Vec<TpkeDecryptionShare> = shares
        .iter()
        .enumerate()
        .map(|(i, dsh)| TpkeDecryptionShare {
            key_holder_id: i as u8,
            raw_bytes: dsh.to_bytes(),
        })
        .collect();

    (TpkeDecryptionShares(res), shares)
}

#[test]
fn test_combine_and_decrypt_sym_key() {
    let threshold = 4;

    // DKG
    let mut rng = rand::thread_rng();
    let sks = SecretKeySet::random(threshold - 1, &mut rng);
    let mpk = sks.public_keys().public_key();

    // Bundle transaction
    let tx = dummy_transaction();
    let (_, ciphertext) = bundle_transaction(tx.clone(), &mpk, false);

    // Decrypt shares
    let (decryption_shares, blsttc_shares) = decrypt_shares(&ciphertext, &sks, threshold);
    let pre_combined_key = sks
        .public_keys()
        .decrypt(blsttc_shares.iter().enumerate(), &ciphertext)
        .unwrap();
    assert_eq!(pre_combined_key, [2u8; 32].to_vec());

    // Combine and decrypt key
    let mut combinations = decryption_shares.into_iter().combinations(threshold);
    let subset = combinations.next().expect("expected shares subset");
    let key = combine_decryption_shares_unverified(&subset, &ciphertext.1);

    // That's our key!
    assert_eq!(key, [2u8; 32].to_vec());
}

// fn execute_precompile<Host: Runtime>(
//     host: &mut Host,
//     input: Vec<u8>,
//     ticks_allocated: u64,
// ) -> ExecutionOutcome {
//     let mut evm_account_storage = init_account_storage().unwrap();

//     let block = BlockConstants::first_block(
//         U256::zero(),
//         U256::one(),
//         BlockFees::new(U256::from(21000), U256::from(1000)),
//     );
//     let config = Config::shanghai();
//     let callee = H160::from_str(TPKE_PRECOMPILE_ADDRESS).unwrap();
//     let origin = H160::zero();

//     let mut precompiles = precompiles::precompile_set::<Host>();
//     precompiles.insert(callee, tpke_precompile as PrecompileFn<Host>);

//     let mut handler = EvmHandler::new(
//         host,
//         &mut evm_account_storage,
//         origin,
//         &block,
//         &config,
//         &precompiles,
//         ticks_allocated,
//         U256::from(21000),
//         false,
//     );

//     handler
//         .call_contract(origin, callee, None, input, None, false)
//         .expect("Failed to call precompile")
// }

// #[test]
// fn test_method_signature() {
//     let sig = ethabi::short_signature(
//         "unbundle",
//         &[
//             ParamType::Bytes,
//             ParamType::Bytes,
//             ParamType::FixedBytes(12),
//             ParamType::Uint(32),
//         ],
//     );
//     assert_eq!(sig, UNBUNDLE_SHORT_METHOD_SIG);
// }

// #[test]
// fn test_abi_decoding() {
//     let (pk, _) = keygen(7, 3);
//     let key = pk.encrypt(&[1u8; 32]).unwrap();

//     let input_data = ethabi::encode(&[
//         Token::Bytes(vec![1u8]),
//         Token::Bytes(key.to_bytes().unwrap()),
//         Token::FixedBytes([3u8; 12].to_vec()),
//         Token::Uint(ethabi::ethereum_types::U256::zero()),
//     ]);
//     let input = [UNBUNDLE_SHORT_METHOD_SIG.to_vec(), input_data].concat();

//     let tx = abi_decode_bundled_tx(&input).unwrap();
//     assert_eq!(tx.bundle_hash, keccak256(&input));
//     assert_eq!(tx.encrypted_key, key.to_bytes().unwrap());
//     assert_eq!(tx.encrypted_tx, vec![1u8]);
//     assert_eq!(tx.nonce, [3u8; 12]);
//     assert_eq!(tx.key_hash, H256::zero());
// }

// #[test]
// fn test_read_key_shares() {
//     let mut host = MockHost::default();

//     let key_shares = KeyShares(
//         [(0, G1::default()), (1, G1::default())]
//             .into_iter()
//             .collect(),
//     );
//     host.store_write_all(
//         &RefPath::assert_from(b"/tpke/key_shares/0000000000000000000000000000000000000000000000000000000000000000"),
//         &key_shares.to_bytes()
//     ).unwrap();

//     let res = read_key_shares(&host, &H256::from_low_u64_be(0)).unwrap();
//     assert_eq!(res, key_shares);
// }

// #[test]
// fn test_execute_precompile_fails() {
//     let mut host = MockHost::default();

//     let res = execute_precompile(&mut host, vec![], 11_000_000_000);
//     assert!(!res.is_success);
// }

// #[test]
// fn test_fast_path() {
//     let mut host = MockHost::default();

//     // DKG
//     let (te_public_key, _) = keygen(7, 3);

//     // Bundle transaction and ABI encode input
//     let tx = dummy_transaction();
//     let (bundled_tx, input) = bundle_transaction(tx.clone(), &te_public_key, false);
//     println!("[BENCHMARK] INPUT: 0x{}", hex::encode(&input));

//     // Store pre-combined key (per each bundled tx)
//     let path = concat(
//         &PRE_COMBINED_KEYS_PATH,
//         &path_from_h256(&bundled_tx.bundle_hash).unwrap(),
//     )
//     .unwrap();
//     host.store_write_all(&path, &[2u8; 32]).unwrap();
//     println!("[BENCHMARK] PRE-COMBINED KEY: {}", hex::encode(&[2u8; 32]));

//     // Execute precompile
//     let res = execute_precompile(&mut host, input, 11_000_000_000);
//     //println!("{:#?}", res);
//     assert!(res.is_success);

//     // Decode tx
//     let res_tx = EthereumTransactionCommon::from_bytes(&res.result.unwrap()).unwrap();
//     assert_eq!(tx, res_tx);
// }

// #[test]
// fn test_slow_path() {
//     let mut host = MockHost::default();

//     // DKG
//     let (te_public_key, sks) = keygen(7, 3);

//     // Bundle transaction and ABI encode input
//     let tx = dummy_transaction();
//     let (bundled_tx, input) = bundle_transaction(tx.clone(), &te_public_key, true);
//     println!("[BENCHMARK] INPUT: 0x{}", hex::encode(&input));

//     // Decrypt shares
//     let ciphertext = TPKECipherText::from_bytes(&bundled_tx.encrypted_key).unwrap();
//     let key_shares = decrypt_shares(&ciphertext, &sks, 3);
//     println!(
//         "[BENCHMARK] KEY SHARES: {}",
//         hex::encode(&key_shares.to_bytes())
//     );

//     // Store key shares (per each bundled tx)
//     let path = concat(
//         &KEY_SHARES_PATH,
//         &path_from_h256(&bundled_tx.bundle_hash).unwrap(),
//     )
//     .unwrap();
//     host.store_write_all(&path, &key_shares.to_bytes()).unwrap();

//     // Execute precompile
//     let res = execute_precompile(&mut host, input, 11_000_000_000);
//     //println!("{:#?}", res);
//     assert!(res.is_success);

//     // Decode tx
//     let res_tx = EthereumTransactionCommon::from_bytes(&res.result.unwrap()).unwrap();
//     assert_eq!(tx, res_tx);
// }
