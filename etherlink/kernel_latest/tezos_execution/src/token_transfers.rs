use crate::balance_updates::{
    compute_storage_balance_updates, COST_PER_BYTES, ORIGINATION_COST,
};
use crate::{
    account_storage::TezlinkAccount,
    balance_updates::{compute_fees_balance_updates, compute_transfer_balance_updates},
};
use num_traits::ops::checked::CheckedSub;
use tezos_data_encoding::types::Narith;
use tezos_evm_logging::{log, Level::*};
use tezos_evm_runtime::runtime::Runtime;
use tezos_smart_rollup::types::Contract;
use tezos_smart_rollup::types::PublicKeyHash;
use tezos_tezlink::operation_result::ValidityError;
use tezos_tezlink::operation_result::{BalanceTooLow, BalanceUpdate, TransferError};

pub struct AppliedBalanceChanges {
    pub new_src_balance: Narith,
    pub new_dest_balance: Narith,
}

fn debit_source(
    host: &mut impl Runtime,
    src_contract: &Contract,
    src_account: &mut impl TezlinkAccount,
    src_balance: &Narith,
    amount: &num_bigint::BigUint,
) -> Result<Narith, TransferError> {
    let new_src_balance = match src_balance.0.checked_sub(amount) {
        None => {
            log!(host, Debug, "Balance is too low");
            return Err(TransferError::BalanceTooLow(BalanceTooLow {
                contract: src_contract.clone(),
                balance: src_balance.clone(),
                amount: amount.into(),
            }));
        }
        Some(new_source_balance) => new_source_balance.into(),
    };
    src_account
        .set_balance(host, &new_src_balance)
        .map_err(|_| TransferError::FailedToApplyBalanceChanges)?;
    Ok(new_src_balance)
}

/// Applies balance changes by updating both source and destination accounts.
fn apply_balance_changes(
    host: &mut impl Runtime,
    src_contract: &Contract,
    src_account: &mut impl TezlinkAccount,
    src_balance: &Narith,
    dest_account: &mut impl TezlinkAccount,
    amount: &num_bigint::BigUint,
) -> Result<AppliedBalanceChanges, TransferError> {
    let new_src_balance =
        debit_source(host, src_contract, src_account, src_balance, amount)?;

    let dest_balance = dest_account
        .balance(host)
        .map_err(|_| TransferError::FailedToFetchDestinationBalance)?
        .0;
    let new_dest_balance = (&dest_balance + amount).into();
    dest_account
        .set_balance(host, &new_dest_balance)
        .map_err(|_| TransferError::FailedToUpdateDestinationBalance)?;

    log!(
        host,
        Debug,
        "Transfer: OK - the new balance of the source is {:?} and the new balance of the destination is {:?}",
    new_src_balance, new_dest_balance);
    Ok(AppliedBalanceChanges {
        new_src_balance,
        new_dest_balance,
    })
}

pub fn transfer_tokens(
    host: &mut impl Runtime,
    src_contract: &Contract,
    src_account: &mut impl TezlinkAccount,
    src_balance: &Narith,
    dest_account: &mut impl TezlinkAccount,
    dest_contract: &Contract,
    amount: &Narith,
) -> Result<(Vec<BalanceUpdate>, AppliedBalanceChanges), TransferError> {
    // If the amount we transfer is zero, we don't want to generate any balance updates
    if amount.eq(&0u64.into()) {
        let dest_balance = dest_account
            .balance(host)
            .map_err(|_| TransferError::FailedToFetchDestinationBalance)?;
        return Ok((
            vec![],
            AppliedBalanceChanges {
                new_src_balance: src_balance.clone(),
                new_dest_balance: dest_balance,
            },
        ));
    }

    let (src_update, dest_update) =
        compute_transfer_balance_updates(src_contract, dest_contract, amount)
            .map_err(|_| TransferError::FailedToComputeBalanceUpdate)?;

    let applied_balance_changes = apply_balance_changes(
        host,
        src_contract,
        src_account,
        src_balance,
        dest_account,
        &amount.0,
    )?;

    Ok((vec![src_update, dest_update], applied_balance_changes))
}

pub fn pay_validation_fees(
    host: &mut impl Runtime,
    source: &PublicKeyHash,
    account: &mut impl TezlinkAccount,
    new_balance: &Narith,
    fees: &Narith,
) -> Result<(BalanceUpdate, BalanceUpdate), ValidityError> {
    let (src_update, dest_update) = compute_fees_balance_updates(source, fees)
        .map_err(|_| ValidityError::FailedToComputeFeeBalanceUpdate)?;

    account
        .set_balance(host, new_balance)
        .map_err(|_| ValidityError::FailedToUpdateBalance)?;

    Ok((src_update, dest_update))
}

pub fn pay_origination_fees(
    host: &mut impl Runtime,
    src_contract: &Contract,
    source: &PublicKeyHash,
    account: &mut impl TezlinkAccount,
    balance: &Narith,
) -> Result<(BalanceUpdate, BalanceUpdate, Narith), TransferError> {
    let (src_update, dest_update, storage_fees) =
        compute_storage_balance_updates(source, ORIGINATION_COST)
            .map_err(|_| TransferError::FailedToComputeBalanceUpdate)?;

    let new_balance =
        debit_source(host, src_contract, account, balance, &storage_fees.into())?;

    Ok((src_update, dest_update, new_balance))
}

pub fn pay_contract_storage_fees(
    host: &mut impl Runtime,
    src_contract: &Contract,
    source: &PublicKeyHash,
    account: &mut impl TezlinkAccount,
    balance: &Narith,
    size: u64,
) -> Result<(BalanceUpdate, BalanceUpdate, Narith), TransferError> {
    let cost = size * COST_PER_BYTES;
    let (src_update, dest_update, storage_fees) =
        compute_storage_balance_updates(source, cost)
            .map_err(|_| TransferError::FailedToComputeBalanceUpdate)?;

    let new_balance =
        debit_source(host, src_contract, account, balance, &storage_fees.into())?;

    Ok((src_update, dest_update, new_balance))
}
