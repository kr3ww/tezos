// SPDX-FileCopyrightText: 2025 Nomadic Labs <contact@nomadic-labs.com>
// SPDX-FileCopyrightText: 2025 Functori <contact@functori.com>
//
// SPDX-License-Identifier: MIT

use crate::account_storage::{TezlinkAccount, TezlinkImplicitAccount};
use num_bigint::{BigInt, BigUint};
use tezos_data_encoding::types::Narith;
use tezos_tezlink::operation_result::{Balance, BalanceUpdate, UpdateOrigin};

// Values from src/proto_023_PtSeouLo/lib_parameters/default_parameters.ml.
pub const ORIGINATION_SIZE: u64 = 257;
pub const COST_PER_BYTES: u64 = 250;
pub const ORIGINATION_COST: u64 = ORIGINATION_SIZE * COST_PER_BYTES;

/// Prepares balance updates when accounting fees in the format expected by the Tezos operation.
pub fn compute_fees_balance_updates(
    source: &TezlinkImplicitAccount,
    amount: &Narith,
) -> Result<
    (BalanceUpdate, BalanceUpdate),
    num_bigint::TryFromBigIntError<num_bigint::BigInt>,
> {
    let source_delta = BigInt::from_biguint(num_bigint::Sign::Minus, amount.into());
    let block_fees = BigInt::from_biguint(num_bigint::Sign::Plus, amount.into());

    let source_update = BalanceUpdate {
        balance: Balance::Account(source.contract()),
        changes: source_delta.try_into()?,
        update_origin: UpdateOrigin::BlockApplication,
    };

    let block_fees = BalanceUpdate {
        balance: Balance::BlockFees,
        changes: block_fees.try_into()?,
        update_origin: UpdateOrigin::BlockApplication,
    };

    Ok((source_update, block_fees))
}

/// Prepares balance updates when transferring assests in the format expected by the Tezos operation.
pub fn compute_transfer_balance_updates(
    giver: &impl TezlinkAccount,
    receiver: &impl TezlinkAccount,
    amount: &Narith,
) -> Result<Vec<BalanceUpdate>, num_bigint::TryFromBigIntError<num_bigint::BigInt>> {
    if amount.eq(&0_u64.into()) {
        return Ok(vec![]);
    };

    let giver_delta = BigInt::from_biguint(num_bigint::Sign::Minus, amount.into());
    let receiver_delta = BigInt::from_biguint(num_bigint::Sign::Plus, amount.into());

    let giver_update = BalanceUpdate {
        balance: Balance::Account(giver.contract()),
        changes: giver_delta.try_into()?,
        update_origin: UpdateOrigin::BlockApplication,
    };

    let receiver_update = BalanceUpdate {
        balance: Balance::Account(receiver.contract()),
        changes: receiver_delta.try_into()?,
        update_origin: UpdateOrigin::BlockApplication,
    };

    Ok(vec![giver_update, receiver_update])
}

/// Prepares balance updates when accounting storage fees in the format expected by the Tezos operation.
pub fn compute_storage_balance_updates(
    source: &TezlinkImplicitAccount,
    fee: BigUint,
) -> Result<Vec<BalanceUpdate>, num_bigint::TryFromBigIntError<num_bigint::BigInt>> {
    let source_delta = BigInt::from_biguint(num_bigint::Sign::Minus, fee.clone());
    let block_fees = BigInt::from_biguint(num_bigint::Sign::Plus, fee);

    let source_update = BalanceUpdate {
        balance: Balance::Account(source.contract()),
        changes: source_delta.try_into()?,
        update_origin: UpdateOrigin::BlockApplication,
    };

    let block_fees = BalanceUpdate {
        balance: Balance::StorageFees,
        changes: block_fees.try_into()?,
        update_origin: UpdateOrigin::BlockApplication,
    };

    Ok(vec![source_update, block_fees])
}
