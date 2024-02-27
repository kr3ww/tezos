// SPDX-FileCopyrightText: 2022-2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

use std::{collections::BTreeMap, str::FromStr};

use ark_bls12_381::G1Projective as G1;
use crate::bzte::{keygen, TPKECipherText, TPKEPrivateKey, TPKEPublicKey};
use ethabi::{ParamType, Token};
use evm::Config;
use host::{
    path::{concat, RefPath},
    runtime::Runtime,
};
use primitive_types::{H160, H256, U256};
use tezos_ethereum::{
    block::{BlockConstants, BlockFees},
    transaction::TransactionType,
    tx_common::EthereumTransactionCommon,
};
use tezos_smart_rollup_mock::MockHost;

use crate::{
    account_storage::init_account_storage,
    handler::{EvmHandler, ExecutionOutcome},
    precompiles::{self, PrecompileFn},
    tpke_precompile::{
        abi_decode_bundled_tx, bytes_hash, chacha20_apply, combine_and_decrypt,
        path_from_h256, read_sym_key_shares, read_te_public_key, tpke_precompile,
        BundledTransaction, KeyShares, KEY_SHARES_PATH, PUBLIC_KEY_PATH,
        TPKE_PRECOMPILE_ADDRESS, UNBUNDLE_SHORT_METHOD_SIG,
    },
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

fn bundle_trasaction(
    tx: EthereumTransactionCommon,
    te_public_key: &TPKEPublicKey,
) -> (BundledTransaction, Vec<u8>) {
    let tx_payload = tx.to_bytes();
    let chacha_key = [2u8; 32];
    let encrypted_tx = chacha20_apply(&tx_payload, &chacha_key).unwrap();
    let encrypted_key = te_public_key.encrypt(&chacha_key).unwrap();

    let input_data = ethabi::encode(&[
        Token::Bytes(encrypted_tx.clone()),
        Token::Bytes(encrypted_key.to_bytes().unwrap()),
    ]);
    let input = [UNBUNDLE_SHORT_METHOD_SIG.to_vec(), input_data].concat();
    let payload_hash = bytes_hash(&input);

    let bundled_tx = BundledTransaction {
        payload_hash,
        encrypted_tx,
        encrypted_key,
    };
    (bundled_tx, input)
}

fn decrypt_shares(
    encrypted_key: &TPKECipherText,
    sks: &[TPKEPrivateKey],
    threshold: usize,
) -> KeyShares {
    let shares: Vec<G1> = sks
        .iter()
        .map(|sk| sk.decrypt_share(&encrypted_key).unwrap())
        .collect();

    let mut key_shares: BTreeMap<u8, G1> = BTreeMap::new();
    for (i, share) in shares.iter().enumerate().take(threshold) {
        key_shares.insert(i as u8, *share);
    }

    KeyShares(key_shares)
}

#[test]
fn test_combine_and_decrypt() {
    let host = MockHost::default();

    // DKG
    let (te_public_key, sks) = keygen(7, 3);

    // Bundle transaction
    let tx = dummy_transaction();
    let (bundled_tx, _) = bundle_trasaction(tx.clone(), &te_public_key);

    // Decrypt shares
    let key_shares = decrypt_shares(&bundled_tx.encrypted_key, &sks, 3);

    // Combine and decrypt transaction
    let res = combine_and_decrypt(
        &host,
        &bundled_tx.encrypted_tx,
        bundled_tx.encrypted_key,
        te_public_key,
        &key_shares.into(),
    )
    .unwrap();

    // That's our bundled tx
    assert_eq!(res, tx.to_bytes());
}

fn execute_precompile<Host: Runtime>(
    host: &mut Host,
    input: Vec<u8>,
) -> ExecutionOutcome {
    let mut evm_account_storage = init_account_storage().unwrap();

    let block = BlockConstants::first_block(
        U256::zero(),
        U256::one(),
        BlockFees::new(U256::from(21000), U256::from(1000)),
    );
    let config = Config::shanghai();
    let callee = H160::from_str(TPKE_PRECOMPILE_ADDRESS).unwrap();
    let origin = H160::zero();

    let mut precompiles = precompiles::precompile_set::<Host>();
    precompiles.insert(callee, tpke_precompile as PrecompileFn<Host>);

    let mut handler = EvmHandler::new(
        host,
        &mut evm_account_storage,
        origin,
        &block,
        &config,
        &precompiles,
        1_000_000_000,
        U256::from(21000),
        false,
    );

    handler
        .call_contract(origin, callee, None, input, None, false)
        .expect("Failed to call precompile")
}

#[test]
fn test_method_signature() {
    let sig = ethabi::short_signature("unbundle", &[ParamType::Bytes, ParamType::Bytes]);
    assert_eq!(sig, UNBUNDLE_SHORT_METHOD_SIG);
}

#[test]
fn test_abi_decoding() {
    let (pk, _) = keygen(7, 3);
    let key = pk.encrypt(&[1u8; 32]).unwrap();

    let input_data = ethabi::encode(&[
        Token::Bytes(vec![1u8]),
        Token::Bytes(key.to_bytes().unwrap()),
    ]);
    let input = [UNBUNDLE_SHORT_METHOD_SIG.to_vec(), input_data].concat();

    let tx = abi_decode_bundled_tx(&input).unwrap();
    assert_eq!(tx.payload_hash, bytes_hash(&input));
    assert_eq!(tx.encrypted_key, key);
    assert_eq!(tx.encrypted_tx, vec![1u8]);
}

#[test]
fn test_read_te_public_key() {
    let mut host = MockHost::default();

    let (pk, _) = keygen(7, 3);
    host.store_write_all(
        &RefPath::assert_from(b"/tpke/public_key"),
        &pk.to_bytes().unwrap(),
    )
    .unwrap();

    let res = read_te_public_key(&host).unwrap();
    assert_eq!(res, pk);
}

#[test]
fn test_read_key_shares() {
    let mut host = MockHost::default();

    let key_shares = KeyShares(
        [(0, G1::default()), (1, G1::default())]
            .into_iter()
            .collect(),
    );
    host.store_write_all(
        &RefPath::assert_from(b"/tpke/key_shares/0000000000000000000000000000000000000000000000000000000000000000"),
        &key_shares.to_bytes()
    ).unwrap();

    let res = read_sym_key_shares(&host, &H256::from_low_u64_be(0)).unwrap();
    assert_eq!(res, key_shares);
}

#[test]
fn test_execute_precompile_fails() {
    let mut host = MockHost::default();

    let res = execute_precompile(&mut host, vec![]);
    assert!(!res.is_success);
}

#[test]
fn test_execute_precompile_succeeds() {
    let mut host = MockHost::default();

    // DKG
    let (te_public_key, sks) = keygen(7, 3);
    println!(
        "[BENCHMARK] PK: 0x{}",
        hex::encode(&te_public_key.to_bytes().unwrap())
    );

    // Bundle transaction and ABI encode input
    let tx = dummy_transaction();
    let (bundled_tx, input) = bundle_trasaction(tx.clone(), &te_public_key);
    println!(
        "[BENCHMARK] HASH: 0x{}",
        hex::encode(&bundled_tx.payload_hash.0)
    );
    println!("[BENCHMARK] INPUT: 0x{}", hex::encode(&input));

    // Decrypt shares
    let key_shares = decrypt_shares(&bundled_tx.encrypted_key, &sks, 3);
    println!(
        "[BENCHMARK] KEY_SHARES: 0x{}",
        hex::encode(&key_shares.to_bytes())
    );

    // Store public key (once)
    host.store_write_all(&PUBLIC_KEY_PATH, &te_public_key.to_bytes().unwrap())
        .unwrap();

    // Store key shares (per each bundled tx)
    let path = concat(
        &KEY_SHARES_PATH,
        &path_from_h256(&bundled_tx.payload_hash).unwrap(),
    )
    .unwrap();
    host.store_write_all(&path, &key_shares.to_bytes()).unwrap();

    // Execute precompile
    let res = execute_precompile(&mut host, input);
    assert!(res.is_success);

    // Decode tx
    let res_tx = EthereumTransactionCommon::from_bytes(&res.result.unwrap()).unwrap();
    assert_eq!(tx, res_tx);
}
