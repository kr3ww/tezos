// SPDX-FileCopyrightText: 2024 Nomadic Labs <contact@nomadic-labs.com>
// SPDX-FileCopyrightText: 2025 Functori <contact@functori.com>
//
// SPDX-License-Identifier: MIT

//! EVM Node Entrypoints.
//!
//! The module contain functions that may be called by the evm node
//! only. It allows to call specific functions of the kernel without
//! using the inbox and a specific message.

use crate::{
    apply::{ExecutionResult, RuntimeExecutionInfo, WITHDRAWAL_OUTBOX_QUEUE},
    block_in_progress::BlockInProgress,
    blueprint_storage::read_current_blueprint_header,
    chains::{ChainConfigTrait, EvmChainConfig},
    configuration::fetch_pure_evm_config,
    delayed_inbox::DelayedInbox,
    storage::read_chain_id,
    sub_block,
    transaction::Transaction,
};
use primitive_types::{H160, H256, U256};
use std::collections::VecDeque;
use tezos_data_encoding::enc::BinWriter;
use tezos_ethereum::rlp_helpers::FromRlpBytes;
use tezos_evm_logging::{log, Level::*};
use tezos_evm_runtime::runtime::KernelHost;
use tezos_smart_rollup::outbox::OutboxQueue;
use tezos_smart_rollup_host::{path::RefPath, storage::StorageV1};

#[cfg(target_arch = "wasm32")]
use tezos_smart_rollup_core::rollup_host::RollupHost;

const DELAYED_INPUT_PATH: RefPath = RefPath::assert_from(b"/__delayed_input");

const TEZOSX_SIMULATION_INPUT: RefPath =
    RefPath::assert_from(b"/evm/world_state/tezosx_simulation/input");
const TEZOSX_SIMULATION_RESULT: RefPath =
    RefPath::assert_from(b"/evm/world_state/tezosx_simulation/result");

#[cfg(target_arch = "wasm32")]
#[no_mangle]
pub extern "C" fn populate_delayed_inbox() {
    let mut sdk_host = unsafe { RollupHost::new() };
    populate_delayed_inbox_with_durable_storage(&mut sdk_host);
}

#[allow(dead_code)]
pub fn populate_delayed_inbox_with_durable_storage<Host>(host: &mut Host)
where
    Host: tezos_smart_rollup_host::runtime::Runtime,
{
    let mut host: KernelHost<Host, &mut Host> = KernelHost::init(host);
    let payload = host.store_read_all(&DELAYED_INPUT_PATH).unwrap();
    let transaction = Transaction::from_rlp_bytes(&payload).unwrap().into();
    let mut delayed_inbox = DelayedInbox::new(&mut host).unwrap();
    delayed_inbox
        .save_transaction(&mut host, transaction, 0.into(), 0u32)
        .unwrap();
}

#[cfg(target_arch = "wasm32")]
#[no_mangle]
pub extern "C" fn single_tx_execution() {
    let mut sdk_host = unsafe { RollupHost::new() };
    single_tx_execution_fn(&mut sdk_host);
}

#[allow(dead_code)]
pub fn single_tx_execution_fn<Host>(host: &mut Host)
where
    Host: tezos_smart_rollup_host::runtime::Runtime,
{
    let mut host: KernelHost<Host, &mut Host> = KernelHost::init(host);
    let tx_input = match sub_block::read_single_tx_execution_input(&mut host) {
        Ok(Some(input)) => input,
        Ok(None) => {
            log!(
                host,
                Error,
                "No single transaction execution input found in storage"
            );
            return;
        }
        Err(err) => {
            log!(
                host,
                Error,
                "Error while reading single transaction execution input: {:?}",
                err
            );
            return;
        }
    };
    match sub_block::handle_run_transaction(&mut host, tx_input) {
        Ok(()) => (),
        Err(err) => {
            log!(
                host,
                Error,
                "Error during single transaction execution: {:?}",
                err
            );
        }
    }
}

#[cfg(target_arch = "wasm32")]
#[no_mangle]
pub extern "C" fn assemble_block() {
    let mut sdk_host = unsafe { RollupHost::new() };
    assemble_block_fn(&mut sdk_host);
}

#[allow(dead_code)]
pub fn assemble_block_fn<Host>(host: &mut Host)
where
    Host: tezos_smart_rollup_host::runtime::Runtime,
{
    let mut host: KernelHost<Host, &mut Host> = KernelHost::init(host);
    let assemble_block_input = match sub_block::read_assemble_block_input(&mut host) {
        Ok(Some(input)) => input,
        Ok(None) => {
            log!(host, Error, "No assemble block input found in storage");
            return;
        }
        Err(err) => {
            log!(
                host,
                Error,
                "Error while reading assemble block input: {:?}",
                err
            );
            return;
        }
    };
    match sub_block::assemble_block(&mut host, assemble_block_input) {
        Ok(()) => (),
        Err(err) => {
            log!(host, Error, "Error while assembling block: {:?}", err);
        }
    }
}

#[cfg(target_arch = "wasm32")]
#[no_mangle]
pub extern "C" fn tezosx_simulate() {
    let mut sdk_host = unsafe { RollupHost::new() };
    tezosx_simulate_fn(&mut sdk_host);
}

#[allow(dead_code)]
pub fn tezosx_simulate_fn<Host>(host: &mut Host)
where
    Host: tezos_smart_rollup_host::runtime::Runtime,
{
    let mut host: KernelHost<Host, &mut Host> = KernelHost::init(host);
    let input = match host.store_read_all(&TEZOSX_SIMULATION_INPUT) {
        Ok(bytes) => {
            if let Err(err) = host.store_delete(&TEZOSX_SIMULATION_INPUT) {
                log!(
                    host,
                    Error,
                    "Error deleting tezos simulation input: {:?}",
                    err
                );
                return;
            }
            bytes
        }
        Err(err) => {
            log!(
                host,
                Error,
                "Error reading tezos simulation input: {:?}",
                err
            );
            return;
        }
    };
    if input.is_empty() {
        log!(host, Error, "Tezos simulation: empty input");
        return;
    }
    let skip_signature_check = input[0] == 0;
    let transaction_bytes = &input[1..];

    log!(
        host,
        Debug,
        "TezosX simulation starts, skip signature flag: {skip_signature_check:?}, \
         input length: {:?}",
        transaction_bytes.len()
    );

    // Build context: chain config, block constants, outbox queue.
    let eth_chain_id = match read_chain_id(&host) {
        Ok(id) => id,
        Err(err) => {
            log!(
                host,
                Error,
                "Tezos simulation: failed to read chain id: {:?}",
                err
            );
            return;
        }
    };
    let evm_config = fetch_pure_evm_config(&mut host, eth_chain_id);
    let blueprint_header = match read_current_blueprint_header(&host) {
        Ok(h) => h,
        Err(err) => {
            log!(
                host,
                Error,
                "Tezos simulation: failed to read blueprint header: {:?}",
                err
            );
            return;
        }
    };
    let registry = evm_config.init_registry();

    // Parse the transaction bytes as a TezosX transaction (blueprint
    // version 1 format: tag byte + raw bytes).
    let transaction = match EvmChainConfig::transaction_from_bytes(
        &mut host,
        transaction_bytes,
        1,
    ) {
        Ok(tx) => tx,
        Err(err) => {
            log!(
                host,
                Error,
                "Tezos simulation: failed to parse transaction: {:?}",
                err
            );
            return;
        }
    };

    let block_in_progress = BlockInProgress {
        number: blueprint_header.number,
        tx_queue: VecDeque::new(),
        valid_txs: vec![],
        delayed_txs: vec![],
        cumulative_gas: U256::zero(),
        index: 0,
        ethereum_parent_hash: H256::zero(),
        logs_bloom: Default::default(),
        logs_offset: 0,
        timestamp: blueprint_header.timestamp,
        base_fee_per_gas: U256::zero(),
        cumulative_execution_gas: U256::zero(),
        cumulative_receipts: vec![],
        cumulative_tx_objects: vec![],
        cumulative_tezos_operation_receipts: Default::default(),
        tezos_parent_hash: H256::zero(),
    };

    let block_constants = match evm_config.constants(
        &block_in_progress,
        U256::zero(),
        H160::zero(),
    ) {
        Ok(c) => c,
        Err(err) => {
            log!(
                host,
                Error,
                "Tezos simulation: failed to build block constants: {:?}",
                err
            );
            return;
        }
    };

    let outbox_queue =
        OutboxQueue::new(&WITHDRAWAL_OUTBOX_QUEUE, u32::MAX)
            .expect("WITHDRAWAL_OUTBOX_QUEUE is a valid path");

    let execution_result = match evm_config.apply_transaction(
        &block_in_progress,
        &mut host,
        &registry,
        &outbox_queue,
        &block_constants,
        transaction,
        0,
        None,
        None,
        skip_signature_check,
    ) {
        Ok(result) => result,
        Err(err) => {
            log!(
                host,
                Error,
                "Tezos simulation: operation execution failed: {:?}",
                err
            );
            return;
        }
    };

    let applied_operation = match execution_result {
        ExecutionResult::Valid(RuntimeExecutionInfo::Tezos(op)) => op,
        ExecutionResult::Valid(RuntimeExecutionInfo::Ethereum(_)) => {
            log!(
                host,
                Error,
                "Tezos simulation: unexpected Ethereum execution result"
            );
            return;
        }
        ExecutionResult::Invalid => {
            log!(
                host,
                Error,
                "Tezos simulation: operation was invalid"
            );
            return;
        }
    };

    log!(
        host,
        Debug,
        "TezosX simulation finished, result: {:?}",
        applied_operation
    );
    match applied_operation.to_bytes() {
        Ok(bytes) => {
            if let Err(err) =
                host.store_write_all(&TEZOSX_SIMULATION_RESULT, &bytes)
            {
                log!(
                    host,
                    Error,
                    "Error writing tezos simulation result: {:?}",
                    err
                );
            }
        }
        Err(err) => {
            log!(
                host,
                Error,
                "Tezos simulation: failed to serialize result: {:?}",
                err
            );
        }
    }
}
