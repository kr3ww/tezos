// SPDX-FileCopyrightText: 2025 Nomadic Labs <contact@nomadic-labs.com>
// SPDX-FileCopyrightText: 2025 Functori <contact@functori.com>
//
// SPDX-License-Identifier: MIT

use num_bigint::BigInt;
use tezos_data_encoding::types::Narith;
use tezos_smart_rollup::types::{Contract, PublicKeyHash};
use tezos_tezlink::operation_result::{Balance, BalanceUpdate, UpdateOrigin};

/// Those two constants come from the protocol and are for now mandatory for Tzkt to
/// index correctly Tezlink
/// (src/proto_023_PtSeouLo/lib_parameters/default_parameters.ml)
const ORIGINATION_SIZE: u64 = 257;
pub const COST_PER_BYTES: u64 = 250;
pub const ORIGINATION_COST: u64 = ORIGINATION_SIZE * COST_PER_BYTES;

/// This error is for now never used, we're planning on
/// refactoring the error system so it's just a place holder
/// instead of panic when functions fails
#[allow(dead_code)]
pub enum BalanceUpdateError {
    Fees(&'static str),
    Transfer(&'static str),
}

/// Prepares balance updates when accounting fees in the format expected by the Tezos operation.
pub fn compute_fees_balance_updates(
    source: &PublicKeyHash,
    amount: &Narith,
) -> Result<(BalanceUpdate, BalanceUpdate), BalanceUpdateError> {
    let source_delta = BigInt::from_biguint(num_bigint::Sign::Minus, amount.into());
    let block_fees = BigInt::from_biguint(num_bigint::Sign::Plus, amount.into());

    let src_update = BalanceUpdate {
        balance: Balance::Account(Contract::Implicit(source.clone())),
        changes: source_delta
            .try_into()
            .map_err(|_| BalanceUpdateError::Fees("Can't convert BigInt to i64"))?,
        update_origin: UpdateOrigin::BlockApplication,
    };

    let block_fees = BalanceUpdate {
        balance: Balance::BlockFees,
        changes: block_fees
            .try_into()
            .map_err(|_| BalanceUpdateError::Fees("Can't convert BigInt to i64"))?,
        update_origin: UpdateOrigin::BlockApplication,
    };

    Ok((src_update, block_fees))
}

/// Prepares balance updates in the format expected by the Tezos operation.
pub fn compute_transfer_balance_updates(
    src: &Contract,
    dest: &Contract,
    amount: &Narith,
) -> Result<(BalanceUpdate, BalanceUpdate), BalanceUpdateError> {
    let src_delta = BigInt::from_biguint(num_bigint::Sign::Minus, amount.into());
    let dest_delta = BigInt::from_biguint(num_bigint::Sign::Plus, amount.into());

    let src_update = BalanceUpdate {
        balance: Balance::Account(src.clone()),
        changes: src_delta
            .try_into()
            .map_err(|_| BalanceUpdateError::Transfer("Can't convert BigInt to i64"))?,
        update_origin: UpdateOrigin::BlockApplication,
    };

    let dest_update = BalanceUpdate {
        balance: Balance::Account(dest.clone()),
        changes: dest_delta
            .try_into()
            .map_err(|_| BalanceUpdateError::Transfer("Can't convert BigInt to i64"))?,
        update_origin: UpdateOrigin::BlockApplication,
    };

    Ok((src_update, dest_update))
}

/// Prepares balance updates when accounting fees in the format expected by the Tezos operation.
pub fn compute_storage_balance_updates(
    source: &PublicKeyHash,
    fee: u64,
) -> Result<(BalanceUpdate, BalanceUpdate, u64), BalanceUpdateError> {
    let source_delta = BigInt::from_biguint(num_bigint::Sign::Minus, fee.into());
    let block_fees = BigInt::from_biguint(num_bigint::Sign::Plus, fee.into());

    let src_update = BalanceUpdate {
        balance: Balance::Account(Contract::Implicit(source.clone())),
        changes: source_delta
            .try_into()
            .map_err(|_| BalanceUpdateError::Fees("Can't convert BigInt to i64"))?,
        update_origin: UpdateOrigin::BlockApplication,
    };

    let block_fees = BalanceUpdate {
        balance: Balance::StorageFees,
        changes: block_fees
            .try_into()
            .map_err(|_| BalanceUpdateError::Fees("Can't convert BigInt to i64"))?,
        update_origin: UpdateOrigin::BlockApplication,
    };

    Ok((src_update, block_fees, fee))
}
