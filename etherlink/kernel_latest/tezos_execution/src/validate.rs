// SPDX-FileCopyrightText: 2025 Functori <contact@functori.com>
//
// SPDX-License-Identifier: MIT

use tezos_data_encoding::types::Narith;
use tezos_evm_logging::{log, Level::*, Verbosity};
use tezos_evm_runtime::{runtime::Runtime, safe_storage::SafeStorage};
use tezos_smart_rollup::types::PublicKey;
use tezos_tezlink::{
    operation::{
        verify_signature, ManagerOperation, Operation, OperationContent, RevealContent,
    },
    operation_result::{CounterError, ValidityError},
};

use crate::{
    account_storage::{Manager, TezlinkAccount, TezlinkImplicitAccount},
    context, ApplyKernelError,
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
    ) -> Result<Result<(), ValidityError>, tezos_storage::error::Error> {
        let contract_counter = self.counter(host)?;
        // The provided counter value must be the successor of the manager's counter.
        let expected_counter = Narith(&contract_counter.0 + 1_u64);

        if &expected_counter == counter {
            Ok(Ok(()))
        } else if expected_counter.0 > counter.0 {
            let error = CounterError {
                expected: expected_counter,
                found: counter.clone(),
            };
            log!(
                host,
                tezos_evm_logging::Level::Debug,
                "Invalid operation: Source counter is in the past"
            );
            Ok(Err(ValidityError::CounterInThePast(error)))
        } else {
            let error = CounterError {
                expected: expected_counter,
                found: counter.clone(),
            };
            log!(
                host,
                tezos_evm_logging::Level::Debug,
                "Invalid operation: Source counter is in the future"
            );
            Ok(Err(ValidityError::CounterInTheFuture(error)))
        }
    }

    pub fn get_manager_key(
        &self,
        host: &impl Runtime,
    ) -> Result<Result<PublicKey, ValidityError>, tezos_storage::error::Error> {
        let manager = self.manager(host).ok();
        match manager {
            None => Ok(Err(ValidityError::MissingManagerContract)),
            Some(Manager::NotRevealed(public_key_hash)) => {
                Ok(Err(ValidityError::UnrevealedManagerKey(public_key_hash)))
            }
            Some(Manager::Revealed(public_key)) => Ok(Ok(public_key)),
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
) -> Result<Result<PublicKey, ValidityError>, ApplyKernelError> {
    match content {
        OperationContent::Reveal(RevealContent { pk, proof: _ }) => Ok(Ok(pk.clone())),
        _ => Ok(account.get_manager_key(host)?),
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

pub fn filter_valid_operations<Host: Runtime>(
    host: &mut Host,
    context: &context::Context,
    operation: Operation,
) -> Result<Vec<ManagerOperation<OperationContent>>, ApplyKernelError> {
    let mut valid_operations: Vec<ManagerOperation<OperationContent>> = vec![];
    let mut safe_host = SafeStorage {
        host,
        world_state: context::contracts::root(context).unwrap(),
    };

    let mut source = None;
    let mut account = None;

    for (i, op) in operation.clone().content.into_iter().enumerate() {
        log!(safe_host, Debug, "Verifying that the operation is valid");

        safe_host.start()?;

        let manager_operation: ManagerOperation<OperationContent> = op.clone().into();

        if i == 0 {
            source = Some(manager_operation.source.clone());
            account = Some(TezlinkImplicitAccount::from_public_key_hash(
                context,
                &source.clone().unwrap(),
            )?);
            let pk = match get_revealed_key(
                &safe_host,
                &account.clone().unwrap(),
                &manager_operation.operation,
            )? {
                Err(_err) => {
                    // Retrieve public key failed, return the error
                    todo!();
                }
                Ok(pk) => pk,
            };

            if !verify_signature(
                &pk,
                &operation.branch,
                operation.content.clone(),
                operation.signature.clone(),
            )? {
                log!(
                    safe_host,
                    Debug,
                    "Dropping full batch because the signature is invalid."
                );

                safe_host.revert()?;

                return Ok(vec![]);
            };
        } else if source.clone().unwrap() != manager_operation.source {
            log!(
                safe_host,
                Debug,
                "Dropping operation #{} because expected source to be {} but found {}.",
                i,
                source.clone().unwrap(),
                manager_operation.source
            );
            safe_host.revert()?;
            continue;
        }

        log!(
            safe_host,
            Debug,
            "Run Tezos Manager Operation #{} from {}",
            i,
            source.clone().unwrap()
        );

        let validity_result = is_valid_tezlink_operation(
            &mut safe_host,
            &mut account.clone().unwrap(),
            manager_operation.clone(),
        )?;

        let new_balance = match validity_result {
            Ok(new_balance) => new_balance,
            Err(validity_err) => {
                log!(
                    safe_host,
                    Debug,
                    "Operation is invalid: {:?}, exiting apply_operation",
                    validity_err
                );
                safe_host.revert()?;
                continue;
            }
        };

        log!(safe_host, Debug, "Operation is valid");

        log!(safe_host, Debug, "Updates balance to pay fees");
        account
            .clone()
            .unwrap()
            .set_balance(&mut safe_host, &new_balance)?;

        safe_host.promote()?;
        safe_host.promote_trace()?;

        valid_operations.push(manager_operation);
    }
    Ok(valid_operations)
}

pub fn is_valid_tezlink_operation<Host: Runtime>(
    host: &mut Host,
    account: &mut TezlinkImplicitAccount,
    operation: ManagerOperation<OperationContent>,
) -> Result<Result<Narith, ValidityError>, ApplyKernelError> {
    // Account must exist in the durable storage
    if !account.allocated(host)? {
        log!(
            host,
            tezos_evm_logging::Level::Debug,
            "Invalid operation: Source is not allocated"
        );
        return Ok(Err(ValidityError::EmptyImplicitContract));
    }

    if let Err(err) = account.check_counter_increment(host, &operation.counter)? {
        // Counter verification failed, return the error
        return Ok(Err(err));
    }

    // TODO: hard gas limit per operation is a Tezos constant, for now we took the one from ghostnet
    if let Err(err) = check_gas_limit(&1040000_u64.into(), &operation.gas_limit) {
        // Gas limit verification failed, return the error
        log!(
            host,
            tezos_evm_logging::Level::Debug,
            "Invalid operation: Gas limit is too high"
        );
        return Ok(Err(err));
    }

    // TODO: hard storage limit per operation is a Tezos constant, for now we took the one from ghostnet
    if let Err(err) = check_storage_limit(&60000_u64.into(), &operation.storage_limit) {
        // Storage limit verification failed, return the error
        log!(
            host,
            tezos_evm_logging::Level::Debug,
            "Invalid operation: Storage limit is too high"
        );
        return Ok(Err(err));
    }

    // The manager account must be solvent to pay the announced fees.
    let new_balance = match account.simulate_spending(host, &operation.fee)? {
        Some(new_balance) => new_balance,
        None => {
            log!(
                host,
                tezos_evm_logging::Level::Debug,
                "Invalid operation: Can't pay the fees"
            );
            return Ok(Err(ValidityError::CantPayFees(operation.fee)));
        }
    };

    account.increment_counter(host)?;
    Ok(Ok(new_balance))
}
