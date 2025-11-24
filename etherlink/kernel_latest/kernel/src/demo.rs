// SPDX-FileCopyrightText: 2025 Nomadic Labs <contact@nomadic-labs.com>
//
// SPDX-License-Identifier: MIT

use crate::Runtime;
use num_traits::CheckedSub;
use primitive_types::{H256, U256};
use tezos_crypto_rs::{
    blake2b::digest_256,
    hash::{ChainId, UnknownSignature},
    PublicKeySignatureVerifier,
};
use tezos_data_encoding::{
    enc::{BinError, BinWriter},
    nom::NomReader,
    types::Narith,
};
use tezos_smart_rollup::types::{PublicKey, Timestamp};
use tezos_smart_rollup_host::path::{concat, OwnedPath, RefPath};
use tezos_storage::{read_optional_nom_value, store_bin};
use tezos_tezlink::enc_wrappers::{BlockHash, BlockNumber};
use thiserror::Error;

#[derive(Debug, PartialEq, NomReader, BinWriter)]
pub struct UnsignedDemoTransaction {
    pub sender: PublicKey,
    pub receiver: PublicKey,
    pub amount: Narith,
    pub counter: Narith,
    pub chain_id: ChainId,
}

#[derive(Debug, PartialEq, NomReader, BinWriter)]
pub struct DemoTransaction {
    pub tx: UnsignedDemoTransaction,
    pub signature: UnknownSignature,
}

#[derive(Debug, PartialEq, NomReader, BinWriter)]
pub struct AppliedDemoTransaction {
    #[encoding(dynamic)]
    pub transaction: DemoTransaction,
    pub status: bool,
}

#[derive(Debug, PartialEq, NomReader, BinWriter)]
pub struct DemoBlock {
    hash: BlockHash,
    pub number: BlockNumber,
    pub timestamp: Timestamp,
    pub previous_hash: BlockHash,
    #[encoding(dynamic, list)]
    pub applied: Vec<AppliedDemoTransaction>,
}

impl DemoBlock {
    #[allow(dead_code)]
    pub fn get_hash(&self) -> &BlockHash {
        &self.hash
    }

    // This function must only be used on a DemoBlock whose hash field is zero
    #[allow(dead_code)]
    fn hash(&self) -> Result<BlockHash, BinError> {
        let encoded_data = self.to_bytes()?;
        let hashed_data = digest_256(&encoded_data);
        Ok(H256::from_slice(&hashed_data).into())
    }

    #[allow(dead_code)]
    pub fn new(
        number: BlockNumber,
        timestamp: Timestamp,
        previous_hash: BlockHash,
        applied: Vec<AppliedDemoTransaction>,
    ) -> Result<Self, BinError> {
        let block = Self {
            hash: H256::zero().into(), // Placeholder, will be computed
            number,
            timestamp,
            previous_hash,
            applied,
        };
        Ok(Self {
            hash: block.hash()?,
            ..block
        })
    }
}

const BALANCE_PATH: RefPath = RefPath::assert_from(b"/balance");

const COUNTER_PATH: RefPath = RefPath::assert_from(b"/counter");

fn account_path(account: &PublicKey) -> anyhow::Result<OwnedPath> {
    let path_string = alloc::format!("/{}", hex::encode(account.to_bytes()?));
    Ok(concat(
        &crate::chains::DEMO_SAFE_STORAGE_ROOT_PATH,
        &OwnedPath::try_from(path_string)?,
    )?)
}

fn balance_path(account: &PublicKey) -> anyhow::Result<OwnedPath> {
    Ok(concat(&account_path(account)?, &BALANCE_PATH)?)
}

fn counter_path(account: &PublicKey) -> anyhow::Result<OwnedPath> {
    Ok(concat(&account_path(account)?, &COUNTER_PATH)?)
}

fn read_narith(host: &impl Runtime, path: &OwnedPath) -> anyhow::Result<Narith> {
    Ok(read_optional_nom_value(host, path)?.unwrap_or(0u64.into()))
}

#[derive(Debug, Error)]
enum DemoApplicationError {
    #[error("Bad chain identifier")]
    BadChainId,
    #[error("Bad counter")]
    BadCounter,
    #[error("Invalid signature")]
    InvalidSignature,
    #[error("Insufficient balance")]
    InsufficientBalance,
}

#[allow(dead_code)]
pub fn apply_transaction(
    host: &mut impl Runtime,
    expected_chain_id: U256,
    tx: &DemoTransaction,
) -> anyhow::Result<()> {
    let DemoTransaction { tx, signature } = tx;
    let serialized_tx = tx.to_bytes()?;
    let UnsignedDemoTransaction {
        sender,
        receiver,
        amount,
        counter,
        chain_id,
    } = tx;

    // check chain id
    if U256::from_big_endian(&chain_id.to_bytes()?) != expected_chain_id {
        return Err(DemoApplicationError::BadChainId.into());
    }

    // check and increment counter
    let counter_path = counter_path(sender)?;
    let current_counter = read_narith(host, &counter_path)?;
    if *counter != current_counter {
        return Err(DemoApplicationError::BadCounter.into());
    }
    let new_counter = Narith(current_counter.0 + 1_u64);
    store_bin(&new_counter, host, &counter_path)?;

    // check signature
    let check = sender
        .verify_signature(&signature.clone().into(), &serialized_tx)
        .unwrap_or(false);
    if !check {
        return Err(DemoApplicationError::InvalidSignature.into());
    }

    // transfer amount
    if *sender != *receiver {
        let sender_balance_path = balance_path(sender)?;
        let receiver_balance_path = balance_path(receiver)?;
        let sender_balance: Narith =
            read_optional_nom_value(host, &sender_balance_path)?.unwrap_or(0u64.into());
        let receiver_balance: Narith =
            read_optional_nom_value(host, &receiver_balance_path)?.unwrap_or(0u64.into());
        let new_sender_balance = match sender_balance.0.checked_sub(&amount.0) {
            Some(balance) => Narith(balance),
            None => {
                return Err(DemoApplicationError::InsufficientBalance.into());
            }
        };
        let new_receiver_balance = Narith(receiver_balance.0 + &amount.0);
        store_bin(&new_sender_balance, host, &sender_balance_path)?;
        store_bin(&new_receiver_balance, host, &receiver_balance_path)?;
    }

    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use pretty_assertions::assert_eq;
    use tezos_crypto_rs::hash::{HashTrait, SecretKeyEd25519};

    fn test_tx() -> DemoTransaction {
        let sender = PublicKey::from_b58check(
            "edpkuBknW28nW72KG6RoHtYW7p12T6GKc7nAbwYX5m8Wd9sDVC9yav",
        )
        .unwrap();
        let receiver = PublicKey::from_b58check(
            "edpktzNbDAUjUk697W7gYg2CRuBQjyPxbEg8dLccYYwKSKvkPvjtV9",
        )
        .unwrap();
        let _sk = SecretKeyEd25519::from_b58check(
            "edsk3gUfUPyBSfrS9CCgmCiQsTCHGkviBDusMxDJstFtojtc1zcpsh",
        )
        .unwrap();

        let signature = UnknownSignature::from_b58check("sigoYwQB6Kj2ZPLZg5UDJUDsywDA71AGFAXjGbt6mpRJT429qeS1V8uJQuBgqsrM5MrWaTck4H4WFGFEPQFvhwDBuagHAh72").unwrap();
        let tx = UnsignedDemoTransaction {
            sender,
            receiver,
            amount: 1000.into(),
            counter: 0.into(),
            chain_id: ChainId::try_from_bytes(&(12u32.to_be_bytes())).unwrap(),
        };
        DemoTransaction { tx, signature }
    }

    #[test]
    fn test_demo_transaction_roundtrip() {
        let tx = test_tx();
        let encoded = tx.to_bytes().unwrap();
        let decoded = DemoTransaction::nom_read_exact(&encoded).unwrap();
        assert_eq!(tx, decoded);
        assert_eq!(encoded, hex::decode("004798d2cc98473d7e250c898885718afd2e4efbcb1a1595ab9730761ed830de0f002dc050925cf3a80c0d0fd4589e1d86e2a4e07118e29458a537ed6382cb697d97e807000000000cc364543816ba0d9d28ae609d4f02b6c67a622d19d1513104a9752f82c20c75bff80cfa82cfa29042f81187897bc8e76eb7d4f4e112e0a8eabbe5a0781bc0ac0c").unwrap());
    }
}
