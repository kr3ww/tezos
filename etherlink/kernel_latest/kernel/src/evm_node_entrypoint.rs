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
    chains::{encode_entrypoints_result, TEZLINK_SAFE_STORAGE_ROOT_PATH},
    delayed_inbox::DelayedInbox,
    sub_block,
    transaction::Transaction,
};
use tezos_ethereum::rlp_helpers::FromRlpBytes;
use tezos_evm_logging::{log, Level::*, Verbosity};
use tezos_evm_runtime::runtime::KernelHost;
use tezos_execution::context::{self, Context as _};
use tezos_smart_rollup_host::{path::RefPath, storage::StorageV1};

#[cfg(target_arch = "wasm32")]
use tezos_smart_rollup_core::rollup_host::RollupHost;

const DELAYED_INPUT_PATH: RefPath = RefPath::assert_from(b"/__delayed_input");

pub(crate) const TEZOSX_SIMULATION_INPUT: RefPath =
    RefPath::assert_from(b"/evm/world_state/tezosx_simulation/input");
pub(crate) const TEZOSX_SIMULATION_RESULT: RefPath =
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
    // First byte is a dispatch tag:
    //   0x01 — query entrypoints for a contract address
    if input.is_empty() {
        log!(host, Error, "Tezos X simulation: empty input");
        return;
    }
    match input[0] {
        0x01 => handle_query_entrypoints(&mut host, &input[1..]),
        tag => log!(
            host,
            Error,
            "Tezos X simulation: unknown dispatch tag 0x{:02x}",
            tag
        ),
    }
}

/// Tag 0x01: query the entrypoints of a contract.
///
/// Input: binary-encoded contract AddressHash (22 bytes).
/// Output: serialised entrypoints written to [`TEZOSX_SIMULATION_RESULT`].
fn handle_query_entrypoints<Host, R>(host: &mut KernelHost<R, Host>, payload: &[u8])
where
    R: tezos_smart_rollup_host::runtime::Runtime,
    Host: std::borrow::BorrowMut<R> + std::borrow::Borrow<R>,
{
    let address = match mir::ast::AddressHash::try_from(payload) {
        Ok(a) => a,
        Err(err) => {
            log!(
                host,
                Error,
                "Tezos X simulation: invalid AddressHash payload ({} bytes): {:?}",
                payload.len(),
                err
            );
            return;
        }
    };
    let context =
        match context::TezlinkContext::from_root(&TEZLINK_SAFE_STORAGE_ROOT_PATH) {
            Ok(c) => c,
            Err(err) => {
                log!(host, Error, "Tezos X simulation: context error: {:?}", err);
                return;
            }
        };
    let entrypoints =
        tezos_execution::get_contract_entrypoint(&*host, &context, &address);
    let result = encode_entrypoints_result(entrypoints);
    if let Err(err) = host.store_write_all(&TEZOSX_SIMULATION_RESULT, &result) {
        log!(
            host,
            Error,
            "Error writing tezos simulation result: {:?}",
            err
        );
    }
}
