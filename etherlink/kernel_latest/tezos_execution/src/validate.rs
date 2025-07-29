// SPDX-FileCopyrightText: 2025 Functori <contact@functori.com>
//
// SPDX-License-Identifier: MIT

use tezos_crypto_rs::hash::UnknownSignature;
use tezos_data_encoding::types::Narith;
use tezos_evm_runtime::runtime::Runtime;
use tezos_smart_rollup::types::PublicKey;
use tezos_tezlink::enc_wrappers::BlockHash;
use tezos_tezlink::{
    operation::{verify_signature, ManagerOperation, OperationContent, RevealContent},
    operation_result::{CounterError, OperationError, ValidityError},
};

use crate::{
    account_storage::{Manager, TezlinkImplicitAccount},
    ApplyKernelError,
};

impl TezlinkImplicitAccount {
    /// Inspired from `contract_storage.ml` in the Tezos protocol
    /// This function verifies that the counter given in argument is the
    /// successor of the stored counter. If not, it returns the appropriate
    /// error.
    pub fn check_counter_increment(
        &self,
        host: &impl Runtime,
        counter: &Narith,
    ) -> Result<(), OperationError> {
        let contract_counter = self.counter(host)?;
        // The provided counter value must be the successor of the manager's counter.
        let expected_counter = Narith(&contract_counter.0 + 1_u64);

        if &expected_counter == counter {
            Ok(())
        } else if expected_counter.0 > counter.0 {
            let error = CounterError {
                expected: expected_counter,
                found: counter.clone(),
            };
            Err(ValidityError::CounterInThePast(error).into())
        } else {
            let error = CounterError {
                expected: expected_counter,
                found: counter.clone(),
            };
            Err(ValidityError::CounterInTheFuture(error).into())
        }
    }

    pub fn get_manager_key(
        &self,
        host: &impl Runtime,
    ) -> Result<PublicKey, OperationError> {
        let manager = self.manager(host).ok();
        match manager {
            None => Err(ValidityError::MissingManagerContract.into()),
            Some(Manager::NotRevealed(public_key_hash)) => {
                Err(ValidityError::UnrevealedManagerKey(public_key_hash).into())
            }
            Some(Manager::Revealed(public_key)) => Ok(public_key),
        }
    }
}

/// In order to validate an operation, we need to check its signature,
/// which requires obtaining the public key of the source.
/// In all cases except Reveal, we obtain the public key from the context.
/// However, the purpose of Reveal is to register the public key in the context,
/// making it a special case. In this case, we obtain the public key
/// from the operation's payload.
fn get_revealed_key<Host: Runtime>(
    host: &Host,
    account: &TezlinkImplicitAccount,
    content: &OperationContent,
) -> Result<PublicKey, OperationError> {
    match content {
        OperationContent::Reveal(RevealContent { pk, proof: _ }) => Ok(pk.clone()),
        _ => account.get_manager_key(host),
    }
}

// Inspired from `check_gas_limit` in `src/proto_alpha/lib_protocol/gas_limit_repr.ml`
fn check_gas_limit(
    hard_gas_limit_per_operation: &Narith,
    gas_limit: &Narith,
) -> Result<(), ValidityError> {
    if gas_limit.0 <= hard_gas_limit_per_operation.0 {
        Ok(())
    } else {
        Err(ValidityError::GasLimitTooHigh)
    }
}

// Inspired from `check_storage_limit` in `src/proto_alpha/lib_protocol/validate.ml`
fn check_storage_limit(
    hard_storage_limit_per_operation: &Narith,
    storage_limit: &Narith,
) -> Result<(), ValidityError> {
    if storage_limit.0 <= hard_storage_limit_per_operation.0 {
        Ok(())
    } else {
        Err(ValidityError::StorageLimitTooHigh)
    }
}

pub fn is_valid_tezlink_operation<Host: Runtime>(
    host: &Host,
    account: &TezlinkImplicitAccount,
    branch: &BlockHash,
    operation: ManagerOperation<OperationContent>,
    signature: UnknownSignature,
) -> Result<Narith, OperationError> {
    // Account must exist in the durable storage
    if !account.allocated(host)? {
        return Err(ValidityError::EmptyImplicitContract.into());
    }

    account.check_counter_increment(host, &operation.counter)?;

    let pk = get_revealed_key(host, account, &operation.operation)?;

    check_gas_limit(&1040000_u64.into(), &operation.gas_limit)?;

    check_storage_limit(&60000_u64.into(), &operation.storage_limit)?;

    // The manager account must be solvent to pay the announced fees.
    let new_balance = match account.simulate_spending(host, &operation.fee)? {
        Some(new_balance) => new_balance,
        None => {
            return Err(ValidityError::CantPayFees(operation.fee).into());
        }
    };

    let verify = verify_signature(&pk, branch, &operation.into(), signature)
        .map_err(|e| ApplyKernelError::BinaryError(e.to_string()))?;

    if verify {
        Ok(new_balance)
    } else {
        Err(ValidityError::InvalidSignature.into())
    }
}
