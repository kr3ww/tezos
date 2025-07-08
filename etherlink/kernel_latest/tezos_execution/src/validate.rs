// SPDX-FileCopyrightText: 2025 Functori <contact@functori.com>
//
// SPDX-License-Identifier: MIT

use tezos_evm_runtime::runtime::Runtime;
use tezos_tezlink::{
    operation::{ManagerOperation, OperationContent},
    operation_result::ValidityError,
};

use crate::{
    account_storage::{TezlinkAccount, TezlinkImplicitAccount},
    ApplyKernelError,
};

pub fn is_valid_tezlink_operation<Host: Runtime>(
    host: &Host,
    account: &TezlinkImplicitAccount,
    operation: &ManagerOperation<OperationContent>,
) -> Result<Result<(), ValidityError>, ApplyKernelError> {
    // Account must exist in the durable storage
    if !account.allocated(host)? {
        return Ok(Err(ValidityError::EmptyImplicitContract));
    }

    if let Err(err) = account.check_counter_increment(host, &operation.counter)? {
        // Counter verification failed, return the error
        return Ok(Err(err));
    }

    // The manager account must be solvent to pay the announced fees.
    // TODO: account balance should not be stored as U256
    let balance = account.balance(host)?;

    if balance.0 < operation.fee.0 {
        return Ok(Err(ValidityError::CantPayFees(balance)));
    }

    Ok(Ok(()))
}
