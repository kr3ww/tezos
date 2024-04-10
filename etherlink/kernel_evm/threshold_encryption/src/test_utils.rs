// SPDX-FileCopyrightText: 2023-2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

use blsttc::{
    Ciphertext, DecryptionShare, PublicKey as MasterPublicKey, PublicKeySet, SecretKeySet,
};
use primitive_types::{H160, H256, U256};
use rlp::Encodable;
use tezos_ethereum::{
    transaction::TransactionType, tx_common::EthereumTransactionCommon,
};

use crate::{
    bundle::{TpkeBundle, TpkeCiphertext},
    committee::{TpkeCommittee, TpkeVerifyingKey},
    crypto::{chacha20_apply, keccak256},
    decryption_shares::{TpkeDecryptionShare, TpkeDecryptionShares},
};

pub fn keygen(
    threshold: usize,
    quorum: usize,
    num_key_holders: usize,
) -> (TpkeCommittee, SecretKeySet) {
    // NOTE: deterministic key gen
    let mut rng = rand::rngs::mock::StepRng::new(0, 1);
    let sks = SecretKeySet::random(threshold - 1, &mut rng);

    let mut verifying_keys = Vec::with_capacity(num_key_holders);
    for i in 0..num_key_holders {
        let pk = sks.public_keys().public_key_share(i);
        verifying_keys.push(TpkeVerifyingKey(pk.to_bytes().to_vec()));
    }

    let committee = TpkeCommittee {
        attestation_quorum: quorum as u8,
        decryption_threshold: threshold as u8,
        verifying_keys,
    };
    (committee, sks)
}

pub fn dummy_transaction() -> EthereumTransactionCommon {
    // Player 2 (from benchmarks)
    const SK: &str = "e56fd97ca81a0488d3835dd61883168dd30def043d73f0d04bf1915d80e6649e";

    // Minimal valid tx: chain_id + nonce + sig
    let tx = EthereumTransactionCommon::new(
        TransactionType::Eip1559,
        Some(U256::from(1337)), // Etherlink chain ID
        0,
        U256::from(50_000_000),
        U256::from(50_000_000),
        2_000_000,
        Some(H160::zero()), // burn
        U256::one(),
        vec![],
        vec![],
        None,
    );
    tx.sign_transaction(SK.to_string()).unwrap()
}

pub fn bundle_transaction(
    tx: EthereumTransactionCommon,
    mpk: &MasterPublicKey,
    chacha_key: &[u8],
    incorrect_key_hash: bool,
) -> (TpkeBundle, Ciphertext) {
    // Player 1 (from benchmarks)
    const SK: &str = "84e147b8bc36d99cc6b1676318a0635d8febc9f02897b0563ad27358589ee502";

    let tx_payload = tx.to_bytes();

    let key_hash = if incorrect_key_hash {
        H256::zero()
    } else {
        keccak256(&chacha_key)
    };
    let tx_hash = keccak256(&tx_payload);
    let encrypted_tx = chacha20_apply(&tx_payload, &chacha_key).unwrap();
    let ciphertext = mpk.encrypt(&chacha_key);
    let encrypted_key = ciphertext.clone();

    let mut bundle = TpkeBundle {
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
    bundle = bundle.sign(SK.to_string()).unwrap();

    (bundle, ciphertext)
}

pub fn decrypt_shares(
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
            raw_bytes: dsh.0.to_uncompressed(),
        })
        .collect();

    (TpkeDecryptionShares(res), shares)
}

pub fn pre_combine_key(
    ciphertext: &Ciphertext,
    pks: &PublicKeySet,
    shares: Vec<DecryptionShare>,
) -> Vec<u8> {
    pks.decrypt(shares.iter().enumerate(), &ciphertext).unwrap()
}

#[allow(unused_variables)]
pub fn hex_dump(value: &[u8], filename: &str) {
    #[cfg(feature = "generate-mock-data")]
    {
        use std::{
            env,
            fs::File,
            io::Write,
            path::{Path, PathBuf},
        };
        
        let crate_dir = PathBuf::from(env::var("CARGO_MANIFEST_DIR").unwrap());
        let filepath = crate_dir
            .join(Path::new("tests/mock_data"))
            .join(Path::new(filename));
        let mut file = File::create(filepath).unwrap();
        file.write(hex::encode(value).as_bytes()).unwrap();
    }
}

pub fn hex_dump_rlp<T: Encodable>(value: &T, filename: &str) {
    hex_dump(&rlp::encode(value), filename);
}
