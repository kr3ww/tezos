// SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>
//
// SPDX-License-Identifier: MIT

//! TezosX-specific functionality for cross-runtime operations.
//!
//! This module contains functions and utilities used by TezosX for
//! operations that span multiple runtimes (e.g., creating Ethereum aliases
//! for Tezos addresses).

use revm::{
    context::result::EVMError,
    context_interface::ContextTr,
    handler::{EthFrame, Handler},
    primitives::{hardfork::SpecId, Address, Bytes, U256},
    ExecuteCommitEvm,
};
use tezos_ethereum::block::BlockConstants;
use tezos_evm_logging::tracing::instrument;
use tezos_evm_runtime::runtime::Runtime;
use tezos_smart_rollup_host::path::{concat, OwnedPath, RefPath};
use tezosx_interfaces::{Registry, RuntimeId};

use crate::{
    block_env, database::EtherlinkVMDB, evm, tx_env, Error, ExecutionOutcome, GasData,
};

/// Path to the sequencer pool address (coinbase).
const SEQUENCER_POOL_PATH: RefPath = RefPath::assert_from(b"/evm/sequencer_pool_address");

/// Read the sequencer pool address (coinbase) from storage.
///
/// Returns `None` if the address is not set.
pub fn read_sequencer_pool_address(host: &impl Runtime) -> Option<primitive_types::H160> {
    let mut bytes = [0u8; 20];
    match host.store_read_slice(&SEQUENCER_POOL_PATH, 0, bytes.as_mut_slice()) {
        Ok(20) => Some(bytes.into()),
        _ => None,
    }
}

pub mod custom_deploy;

pub use custom_deploy::CustomDeployHandler;

// Path where accounts informations are stored.
const ACCOUNTS_PATH: RefPath = RefPath::assert_from(b"/evm/world_state/eth_accounts");

/// Store an alias mapping from a native address to its alias in a target runtime.
pub fn store_alias(
    host: &mut impl Runtime,
    native_address: &Address,
    runtime_id: RuntimeId,
    alias: &[u8],
) -> Result<(), Error> {
    let address_bytes = native_address.0;
    let path = OwnedPath::try_from(format!(
        "/aliases/{:x}/{:x}",
        address_bytes,
        <RuntimeId as Into<u8>>::into(runtime_id)
    ))
    .map_err(|e| Error::Custom(e.to_string()))?;
    host.store_write_all(
        &concat(&ACCOUNTS_PATH, &path).map_err(|e| Error::Custom(e.to_string()))?,
        alias,
    )?;
    Ok(())
}

/// Retrieve an alias for a native address in a target runtime, if it exists.
pub fn get_alias(
    host: &impl Runtime,
    native_address: &Address,
    runtime_id: RuntimeId,
) -> Result<Option<Vec<u8>>, Error> {
    let address_bytes = native_address.0;
    let path = OwnedPath::try_from(format!(
        "/aliases/{:x}/{:x}",
        address_bytes,
        <RuntimeId as Into<u8>>::into(runtime_id)
    ))
    .map_err(|e| Error::Custom(e.to_string()))?;
    match host.store_read_all(
        &concat(&ACCOUNTS_PATH, &path).map_err(|e| Error::Custom(e.to_string()))?,
    ) {
        Ok(bytes) => Ok(Some(bytes)),
        Err(tezos_smart_rollup_host::runtime::RuntimeError::PathNotFound) => Ok(None),
        Err(e) => Err(Error::Runtime(e)),
    }
}

/// Dedicated caller address for TezosX internal transactions.
///
/// This address is used when the actual caller doesn't have an Ethereum-format
/// address (e.g., when creating aliases for Tezos addresses). We use a specific
/// non-zero address because the zero address is reserved for simulation.
pub const TEZOSX_CALLER_ADDRESS: Address = Address::new([
    0x7e, 0x20, 0x58, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
    0x00, 0x00, 0x00, 0x00, 0x00, 0x01,
]);

/// Runs a contract creation transaction that deploys the contract at a specific address.
///
/// This function is similar to `run_transaction` but uses a custom handler that
/// deploys the contract at the given `deploy_address` instead of the address
/// calculated from the caller's nonce.
///
/// This is used by TezosX for internal operations like alias creation, where
/// the contract must be deployed at a pre-calculated deterministic address.
///
/// # Arguments
///
/// * `deploy_address` - The address where the contract should be deployed
/// * Other arguments are the same as `run_transaction`
///
/// # Note
///
/// This function always uses zero value since internal TezosX transactions
/// don't transfer value during contract creation.
#[allow(clippy::too_many_arguments)]
#[instrument(skip_all)]
pub fn run_transaction_at_address<'a, Host: Runtime, T: Registry>(
    host: &'a mut Host,
    registry: &'a T,
    spec_id: SpecId,
    block_constants: &'a BlockConstants,
    caller: Address,
    call_data: Bytes,
    gas_data: GasData,
    deploy_address: Address,
) -> Result<ExecutionOutcome, EVMError<Error>> {
    let block_env = block_env(block_constants)?;
    let tx = tx_env(
        host,
        caller,
        None, // destination must be None for contract creation
        &gas_data,
        U256::ZERO, // no value transfer for internal TezosX transactions
        call_data,
        revm::context::transaction::AccessList(vec![]),
        None, // no authorization list
        block_constants.chain_id.as_u64(),
    )?;

    let db = EtherlinkVMDB::new(host, registry, block_constants)?;

    let mut evm = evm(
        db,
        &block_env,
        &tx,
        gas_data.maximum_gas_per_transaction,
        crate::precompiles::provider::EtherlinkPrecompiles::new(),
        block_constants.chain_id.as_u64(),
        spec_id,
        false, // not a simulation
    );

    // Use our custom handler that deploys at the specified address
    let mut handler: CustomDeployHandler<_, EVMError<Error>, EthFrame> =
        CustomDeployHandler::new(deploy_address);
    let result = handler.run(&mut evm)?;

    // Finalize and commit the state changes (like transact_commit does)
    evm.commit_inner();

    let withdrawals = evm.db_mut().take_withdrawals();

    if !evm.db_mut().commit_status() {
        return Err(EVMError::Custom(
            "Committing ended up in an incorrect state change: reverting.".to_owned(),
        ));
    }

    Ok(ExecutionOutcome {
        result,
        withdrawals,
    })
}
