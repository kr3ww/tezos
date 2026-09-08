// SPDX-FileCopyrightText: 2024-2025 Functori <contact@functori.com>
//
// SPDX-License-Identifier: MIT

//! Where the tracers persist their output: the `/trace` subtree of the
//! `/base` keyspace, one entry per traced transaction, or a single entry for
//! a whole block traced without a transaction hash.

use super::error::InspectorError;
use super::struct_logger::StructLog;

use revm::primitives::B256;
use tezos_evm_logging::{log, Level::Debug};
use tezos_indexable_storage::KeyspaceIndexableStorage;
use tezos_smart_rollup_keyspace::extensions::KeySpaceExtNum;
use tezos_smart_rollup_keyspace::{Key, KeySpace};

/// Root of the traces inside the `/base` keyspace; resolves to `/base/trace`.
const TRACE: Key = Key::from_static(b"/trace");
const CALL_TRACE: Key = Key::from_static(b"/call_trace");
const STRUCT_LOGS: Key = Key::from_static(b"/struct_logs");
const GAS: Key = Key::from_static(b"/gas");
const FAILED: Key = Key::from_static(b"/failed");
const RETURN_VALUE: Key = Key::from_static(b"/return_value");

/// Key of `field` in the trace of transaction `hash`, or in the trace of the
/// whole block when there is no hash.
pub fn trace_tx_key(hash: &Option<B256>, field: &Key) -> Result<Key, InspectorError> {
    let trace_tx_key = match hash {
        None => TRACE,
        Some(hash) => TRACE.concat(format!("/{}", hex::encode(hash)))?,
    };
    Ok(trace_tx_key.concat(field)?)
}

/// Appends `traces`, RLP-encoded, to the call-trace list of `hash`.
pub fn flush_call_traces(
    store: &mut impl KeySpace,
    traces: &[impl rlp::Encodable],
    hash: &Option<B256>,
) -> Result<(), InspectorError> {
    let call_trace_storage =
        KeyspaceIndexableStorage::new(trace_tx_key(hash, &CALL_TRACE)?);

    let encoded: Vec<Vec<u8>> = traces.iter().map(|t| rlp::encode(t).to_vec()).collect();
    call_trace_storage.push_values(store, &encoded)?;

    Ok(())
}

/// Records the gas the traced transaction `hash` used, little-endian.
pub fn store_trace_gas(
    store: &mut impl KeySpace,
    gas: u64,
    hash: &Option<B256>,
) -> Result<(), InspectorError> {
    store.store_le(&trace_tx_key(hash, &GAS)?, gas)?;
    Ok(())
}

/// Records whether the traced transaction `hash` failed, as one byte.
pub fn store_trace_failed(
    store: &mut impl KeySpace,
    is_success: bool,
    hash: &Option<B256>,
) -> Result<(), InspectorError> {
    store.store_le(&trace_tx_key(hash, &FAILED)?, u8::from(!is_success))?;
    log!(Debug, "Store trace info: is_success {is_success}");
    Ok(())
}

/// Records the return value of the traced transaction `hash`.
pub fn store_return_value(
    store: &mut impl KeySpace,
    value: &[u8],
    hash: &Option<B256>,
) -> Result<(), InspectorError> {
    store.set(&trace_tx_key(hash, &RETURN_VALUE)?, value)?;
    log!(Debug, "Store trace info: value {value:?}");
    Ok(())
}

/// Appends `struct_log`, RLP-encoded, to the struct-log list of `hash`.
pub fn store_struct_log(
    store: &mut impl KeySpace,
    struct_log: &StructLog,
    hash: &Option<B256>,
) -> Result<(), InspectorError> {
    let encoded_strug_log = rlp::encode(struct_log);

    let struct_logs_storage =
        KeyspaceIndexableStorage::new(trace_tx_key(hash, &STRUCT_LOGS)?);
    struct_logs_storage.push_value(store, &encoded_strug_log)?;

    log!(Debug, "Store struct log: {encoded_strug_log:?}");
    Ok(())
}
