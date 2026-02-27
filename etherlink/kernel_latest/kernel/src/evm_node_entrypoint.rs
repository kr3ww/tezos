// SPDX-FileCopyrightText: 2024 Nomadic Labs <contact@nomadic-labs.com>
// SPDX-FileCopyrightText: 2025 Functori <contact@functori.com>
//
// SPDX-License-Identifier: MIT

//! EVM Node Entrypoints.
//!
//! The module contain functions that may be called by the evm node
//! only. It allows to call specific functions of the kernel without
//! using the inbox and a specific message.

use crate::{delayed_inbox::DelayedInbox, sub_block, transaction::Transaction};
use tezos_ethereum::rlp_helpers::FromRlpBytes;
use tezos_evm_logging::{log, Level::*, Verbosity};
use tezos_evm_runtime::runtime::KernelHost;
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
    tezosx_simulate_fn(&mut sdk_host, WasmInternalHost());
}

#[allow(dead_code)]
pub fn tezosx_simulate_fn<Host, I>(host: &mut Host, internal: I)
where
    Host: tezos_smart_rollup_host::runtime::Runtime,
    I: InternalRuntime,
{
    let mut host: KernelHost<Host, &mut Host, I> = KernelHost::init(host, internal);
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
    // Scaffold: read check-signature flag (1 byte) + little-endian u64,
    // compute successor, write back.
    if input.len() != 9 {
        log!(
            host,
            Error,
            "Tezos simulation: expected 9 bytes, got {}",
            input.len()
        );
        return;
    }
    let _check_signature = input[0] != 0;
    let n = u64::from_le_bytes(input[1..9].try_into().unwrap());
    let result = n.wrapping_add(1);
    if let Err(err) =
        host.store_write_all(&TEZOSX_SIMULATION_RESULT, &result.to_le_bytes())
    {
        log!(
            host,
            Error,
            "Error writing tezos simulation result: {:?}",
            err
        );
    }
}
