// SPDX-FileCopyrightText: 2023-2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

// Use the following tests to generate modck data for benchmarks
//  - committee
//  - pre-combined key (0)
//  - decryption shares (2)
//  - bundles (0, 1, 2)

use evm_execution::account_storage::{account_path, init_account_storage};
use primitive_types::{H160, U256};
use tezos_smart_rollup_mock::MockHost;

use crate::{
    decryption::{
        decrypt_bundle, G1_MULT_ADD_GAS, G1_MULT_ADD_TICKS, G1_POINT_CHECK_GAS,
        G1_POINT_CHECK_TICKS, TX_DECRYPTION_GAS, TX_DECRYPTION_TICKS,
    },
    store::{save_committee, save_decryption_shares, save_pre_combined_key},
    test_utils::{
        bundle_transaction, decrypt_shares, dummy_transaction, hex_dump, hex_dump_rlp,
        keygen,
    },
};

#[test]
fn test_decrypt_bundle_happy_scenario() {
    // Setting:
    //  - bundle #0
    //  - mocked pre-combined key #0
    // Bundler agrees with the sequencer, charge and exit w/ success
    let mut host = MockHost::default();
    let mut evm_account_storage = init_account_storage().unwrap();
    let chacha_key = [2u8; 32];

    // Generate committee and keys
    let (committee, sks) = keygen(4, 5, 7);
    save_committee(&mut host, 0, &committee).unwrap();
    hex_dump_rlp(&committee, "committee");

    // Create bundle
    let mpk = sks.public_keys().public_key();
    let tx = dummy_transaction();
    let (bundle, _) = bundle_transaction(tx.clone(), &mpk, &chacha_key, false);
    hex_dump_rlp(&bundle, "bundle_0");

    // Save pre-combined key
    save_pre_combined_key(&mut host, &bundle.hash(), &chacha_key).unwrap();
    hex_dump(&chacha_key, "pre_combined_key_0");
    hex_dump(&bundle.hash().0, "bundle_hash_0");

    // Top up bundler account and decrypt bundle
    let bundler = H160::zero();
    let mut account = evm_account_storage
        .get_or_create(&mut host, &account_path(&bundler).unwrap())
        .unwrap();
    account.balance_add(&mut host, U256::max_value()).unwrap();

    let res = decrypt_bundle(
        &mut host,
        &mut evm_account_storage,
        U256::one(),
        &bundle,
        &bundle.hash(),
        bundler,
        11_000_000_000,
    )
    .unwrap();

    assert!(res.execution_outcome.is_success);
    assert!(res.inner_transaction.is_some());
    assert_eq!(res.inner_transaction.unwrap().1, tx);
    assert_eq!(
        res.execution_outcome.estimated_ticks_used,
        TX_DECRYPTION_TICKS
    );
    assert_eq!(
        account.balance(&host).unwrap(),
        U256::max_value() - U256::from(TX_DECRYPTION_GAS)
    );
}

#[test]
fn test_decrypt_bundle_fast_resolution_scenario() {
    // Setting:
    //  - bundle #1
    //  - committee
    // Pre-combined key & decryption shares missing => invalid bundle, charge & exit w/ error
    let mut host = MockHost::default();
    let mut evm_account_storage = init_account_storage().unwrap();
    let chacha_key = [3u8; 32];

    // Generate committee and keys
    let (committee, sks) = keygen(4, 5, 7);
    save_committee(&mut host, 0, &committee).unwrap();

    // Create bundle
    let mpk = sks.public_keys().public_key();
    let tx = dummy_transaction();
    let (bundle, _) = bundle_transaction(tx.clone(), &mpk, &chacha_key, false);
    hex_dump_rlp(&bundle, "bundle_1");

    // Top up bundler account and decrypt bundle
    let bundler = H160::zero();
    let mut account = evm_account_storage
        .get_or_create(&mut host, &account_path(&bundler).unwrap())
        .unwrap();
    account.balance_add(&mut host, U256::max_value()).unwrap();

    let res = decrypt_bundle(
        &mut host,
        &mut evm_account_storage,
        U256::one(),
        &bundle,
        &bundle.hash(),
        bundler,
        11_000_000_000,
    )
    .unwrap();

    assert!(!res.execution_outcome.is_success);
    assert!(res.inner_transaction.is_none());
    assert_eq!(
        res.execution_outcome.estimated_ticks_used,
        TX_DECRYPTION_TICKS,
    );
    assert_eq!(
        account.balance(&host).unwrap(),
        U256::max_value() - U256::from(TX_DECRYPTION_GAS)
    );
}

#[test]
fn test_decrypt_bundle_worst_resolution_scenario() {
    // Setting:
    //  - bundle #2 (invalid key hash)
    //  - committee
    //  - decryption shares #2
    // None of the combinations work => invalid key hash, charge & exit w/ error
    // Setting:
    //  - bundle #0
    //  - mocked pre-combined key #0
    // Bundler agrees with the sequencer, charge and exit w/ success
    let mut host = MockHost::default();
    let mut evm_account_storage = init_account_storage().unwrap();
    let chacha_key = [2u8; 32];

    // Generate committee and keys
    let (committee, sks) = keygen(4, 5, 7);
    save_committee(&mut host, 0, &committee).unwrap();

    // Create bundle
    let mpk = sks.public_keys().public_key();
    let tx = dummy_transaction();
    let (bundle, ciphertext) = bundle_transaction(tx.clone(), &mpk, &chacha_key, true);
    hex_dump_rlp(&bundle, "bundle_2");

    // Save decryption shares
    let (decryption_shares, _) =
        decrypt_shares(&ciphertext, &sks, committee.attestation_quorum as usize);
    hex_dump_rlp(&decryption_shares, "decryption_shares_2");
    hex_dump(&bundle.hash().0, "bundle_hash_2");
    save_decryption_shares(&mut host, &bundle.hash(), decryption_shares).unwrap();

    // Top up bundler account and decrypt bundle
    let bundler = H160::zero();
    let mut account = evm_account_storage
        .get_or_create(&mut host, &account_path(&bundler).unwrap())
        .unwrap();
    account.balance_add(&mut host, U256::max_value()).unwrap();

    let res = decrypt_bundle(
        &mut host,
        &mut evm_account_storage,
        U256::one(),
        &bundle,
        &bundle.hash(),
        bundler,
        11_000_000_000,
    )
    .unwrap();

    assert!(!res.execution_outcome.is_success);
    assert!(res.inner_transaction.is_none());
    assert_eq!(
        res.execution_outcome.estimated_ticks_used,
        TX_DECRYPTION_TICKS + 5 * G1_POINT_CHECK_TICKS + 5 * 4 * G1_MULT_ADD_TICKS
    );
    assert_eq!(
        account.balance(&host).unwrap(),
        U256::max_value()
            - U256::from(TX_DECRYPTION_GAS)
            - U256::from(5 * G1_POINT_CHECK_GAS)
            - U256::from(5 * 4 * G1_MULT_ADD_GAS)
    );
}

#[test]
fn test_decrypt_bundle_innocent_bundler_scenario() {
    // Setting:
    //  - bundle #3
    //  - committee
    //  - decryption shares #2
    // First combination works => sequencer's, do not charge for dispute resolution & exit w/ success
    let mut host = MockHost::default();
    let mut evm_account_storage = init_account_storage().unwrap();
    let chacha_key = [3u8; 32];

    // Generate committee and keys
    let (committee, sks) = keygen(4, 5, 7);
    save_committee(&mut host, 0, &committee).unwrap();

    // Create bundle
    let mpk = sks.public_keys().public_key();
    let tx = dummy_transaction();
    let (bundle, ciphertext) = bundle_transaction(tx.clone(), &mpk, &chacha_key, false);
    hex_dump_rlp(&bundle, "bundle_3");

    // Save decryption shares
    let (decryption_shares, _) =
        decrypt_shares(&ciphertext, &sks, committee.attestation_quorum as usize);
    hex_dump_rlp(&decryption_shares, "decryption_shares_3");
    hex_dump(&bundle.hash().0, "bundle_hash_3");
    save_decryption_shares(&mut host, &bundle.hash(), decryption_shares).unwrap();

    // Top up bundler account and decrypt bundle
    let bundler = H160::zero();
    let mut account = evm_account_storage
        .get_or_create(&mut host, &account_path(&bundler).unwrap())
        .unwrap();
    account.balance_add(&mut host, U256::max_value()).unwrap();

    let res = decrypt_bundle(
        &mut host,
        &mut evm_account_storage,
        U256::one(),
        &bundle,
        &bundle.hash(),
        bundler,
        11_000_000_000,
    )
    .unwrap();

    assert!(res.execution_outcome.is_success);
    assert!(res.inner_transaction.is_some());
    assert_eq!(
        res.execution_outcome.estimated_ticks_used,
        TX_DECRYPTION_TICKS + 5 * G1_POINT_CHECK_TICKS + 4 * G1_MULT_ADD_TICKS
    );
    assert_eq!(
        account.balance(&host).unwrap(),
        U256::max_value() - U256::from(TX_DECRYPTION_GAS)
    );
}
