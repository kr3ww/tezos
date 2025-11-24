// SPDX-FileCopyrightText: 2025 Nomadic Labs <contact@nomadic-labs.com>
//
// SPDX-License-Identifier: MIT

use crate::Runtime;
use num_traits::CheckedSub;
use primitive_types::U256;
use tezos_crypto_rs::{
    hash::{ChainId, UnknownSignature},
    PublicKeySignatureVerifier,
};
use tezos_data_encoding::{enc::BinWriter, nom::NomReader, types::Narith};
use tezos_smart_rollup::types::PublicKey;
use tezos_smart_rollup_host::path::{concat, OwnedPath, RefPath};
use tezos_storage::{read_optional_nom_value, store_bin};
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
