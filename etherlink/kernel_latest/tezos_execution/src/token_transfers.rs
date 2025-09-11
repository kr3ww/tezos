// SPDX-FileCopyrightText: 2025 Nomadic Labs <contact@nomadic-labs.com>
// SPDX-FileCopyrightText: 2025 Functori <contact@functori.com>
//
// SPDX-License-Identifier: MIT

use crate::{
    account_storage::{TezlinkAccount, TezlinkImplicitAccount},
    balance_updates::{compute_fees_balance_updates, compute_transfer_balance_updates},
};
use num_traits::ops::checked::CheckedSub;
use tezos_data_encoding::types::Narith;
use tezos_evm_logging::{log, Level::*};
use tezos_evm_runtime::runtime::Runtime;
use tezos_tezlink::operation_result::{
    BalanceTooLow, BalanceUpdate, TransferError, ValidityError,
};

/// Applies balance changes by updating both source and destination accounts.
pub(crate) fn apply_balance_changes(
    host: &mut impl Runtime,
    giver_account: &impl TezlinkAccount,
    receiver_account: &impl TezlinkAccount,
    amount: &num_bigint::BigUint,
) -> Result<(), TransferError> {
    let giver_balance = giver_account
        .balance(host)
        .map_err(|_| TransferError::FailedToFetchSenderBalance)?;
    let new_giver_balance = match giver_balance.0.checked_sub(amount) {
        None => {
            log!(host, Debug, "Balance is too low");
            return Err(TransferError::BalanceTooLow(BalanceTooLow {
                contract: giver_account.contract(),
                balance: giver_balance,
                amount: amount.into(),
            }));
        }
        Some(new_source_balance) => new_source_balance.into(),
    };
    giver_account
        .set_balance(host, &new_giver_balance)
        .map_err(|_| TransferError::FailedToApplyBalanceChanges)?;
    let receiver_balance = receiver_account
        .balance(host)
        .map_err(|_| TransferError::FailedToFetchDestinationBalance)?
        .0;
    let new_receiver_balance = (&receiver_balance + amount).into();
    receiver_account
        .set_balance(host, &new_receiver_balance)
        .map_err(|_| TransferError::FailedToUpdateDestinationBalance)?;

    log!(
        host,
        Debug,
        "Transfer: OK - the new balance of the giver is {:?} and the new balance of the receiver is {:?}",
    new_giver_balance, new_receiver_balance);

    Ok(())
}

pub(crate) fn transfer_tez<Host: Runtime>(
    host: &mut Host,
    giver_account: &impl TezlinkAccount,
    amount: &Narith,
    receiver_account: &impl TezlinkAccount,
) -> Result<Vec<BalanceUpdate>, TransferError> {
    let balance_updates =
        compute_transfer_balance_updates(giver_account, receiver_account, amount)
            .map_err(|_| TransferError::FailedToComputeBalanceUpdate)?;

    apply_balance_changes(host, giver_account, receiver_account, &amount.0)?;

    Ok(balance_updates)
}

pub(crate) fn burn_tez(
    host: &mut impl Runtime,
    account: &impl TezlinkAccount,
    amount: &num_bigint::BigUint,
) -> Result<Narith, TransferError> {
    let balance = account
        .balance(host)
        .map_err(|_| TransferError::FailedToFetchSenderBalance)?;
    let new_balance = match balance.0.checked_sub(amount) {
        None => {
            log!(host, Debug, "Balance is too low");
            return Err(TransferError::BalanceTooLow(BalanceTooLow {
                contract: account.contract(),
                balance: balance.clone(),
                amount: amount.into(),
            }));
        }
        Some(new_balance) => new_balance.into(),
    };
    account
        .set_balance(host, &new_balance)
        .map_err(|_| TransferError::FailedToApplyBalanceChanges)?;
    Ok(new_balance)
}

/// Generates the balance updates for the validation fees payment
/// and write on the disk the new balance given in parameter
pub(crate) fn debit_validation_fees(
    host: &mut impl Runtime,
    account: &TezlinkImplicitAccount,
    new_balance: &Narith,
    fees: &Narith,
) -> Result<Vec<BalanceUpdate>, ValidityError> {
    let (src_update, dest_update) = compute_fees_balance_updates(account, fees)
        .map_err(|_| ValidityError::FailedToComputeFeeBalanceUpdate)?;

    account
        .set_balance(host, new_balance)
        .map_err(|_| ValidityError::FailedToUpdateBalance)?;

    Ok(vec![src_update, dest_update])
}
