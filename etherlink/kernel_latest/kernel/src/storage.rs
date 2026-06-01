// SPDX-FileCopyrightText: 2023 Nomadic Labs <contact@nomadic-labs.com>
// SPDX-FileCopyrightText: 2023-2025 Functori <contact@functori.com>
// SPDX-FileCopyrightText: 2023 Marigold <contact@marigold.dev>
// SPDX-FileCopyrightText: 2024 Trilitech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

use crate::block_in_progress::BlockInProgress;
use crate::chains::ChainFamily;
use crate::event::Event;
use crate::simulation::SimulationResult;
use crate::tick_model::constants::MAXIMUM_GAS_LIMIT;
use anyhow::Context;
use num_derive::{FromPrimitive, ToPrimitive};
use num_traits::{FromPrimitive, ToPrimitive};
use revm_etherlink::inspectors::call_tracer::CallTracerInput;
use revm_etherlink::inspectors::struct_logger::StructLoggerInput;
use revm_etherlink::inspectors::{TracerInput, CALL_TRACER_CONFIG_PREFIX};
use tezos_crypto_rs::hash::ChainId;
use tezos_crypto_rs::hash::{ContractKt1Hash, HashTrait};
use tezos_data_encoding::nom::NomReader;
use tezos_evm_logging::{log, Level::*};
use tezos_indexable_storage::KeyspaceIndexableStorage;
use tezos_smart_rollup::host::RuntimeError;
use tezos_smart_rollup_core::MAX_FILE_CHUNK_SIZE;
use tezos_smart_rollup_encoding::public_key::PublicKey;
use tezos_smart_rollup_encoding::public_key_hash::PublicKeyHash;
use tezos_smart_rollup_encoding::timestamp::Timestamp;
use tezos_smart_rollup_host::path::*;
use tezos_smart_rollup_host::runtime::ValueType;
use tezos_smart_rollup_host::storage::StorageV1;
use tezos_smart_rollup_keyspace::{Key, KeySpace, KeySpaceLoader, KeySpaceLoaderError};
use tezos_storage::{
    read_b58_kt1, read_u256_le, read_u64_le, store_read_slice, write_u256_le,
    write_u64_le, KT1_B58_SIZE,
};

use crate::error::{Error, StorageError};
use rlp::{Decodable, Encodable, Rlp};
use tezos_ethereum::rlp_helpers::{FromRlpBytes, VersionedEncoding};
use tezos_ethereum::transaction::TransactionHash;

use primitive_types::{H160, U256};

/// Load the `/base` infrastructure keyspace.
///
/// `/base` holds orchestration data written outside the block-execution
/// boundary. Phase 1 of the KeySpace consumer migration threads this handle
/// through `/base` readers/writers in place of `&mut impl StorageV1` + absolute
/// `RefPath`.
///
/// **Scoping contract (per-phase, never across `block::produce`).** `/base` is
/// not a safe root, but `block::block_snapshot_roots` loads `/base/trace` and
/// `/base/__http_trace` — *descendants* of `/base` — as block-snapshot roots.
/// The [`KeySpaceLoader`] single-owner rule rejects holding an ancestor
/// (`/base`) while a descendant (`/base/trace`) is live, so a `/base` handle
/// **must be dropped before `produce` runs** (and reloaded afterwards if
/// needed). Callers therefore load `/base` scoped to a single phase
/// (config/inbox/…), use it, and drop it — rather than holding one handle for
/// the whole kernel run. Each load is cheap (a map lookup + a fresh storage
/// handle).
pub fn load_base_keyspace<Host: KeySpaceLoader>(
    host: &mut Host,
) -> Result<Host::KeySpace, KeySpaceLoaderError> {
    host.load_or_create("/base".parse().expect("`/base` is a valid keyspace name"))
}

/// Load the `/tez/world_state` safe-root keyspace.
///
/// Unlike `/base`, this is a safe root: the block [`Snapshot`] backs it up at
/// block start but **frees the live handle for the duration of the block**, so
/// consumers may transient-load it via the [`KeySpaceLoader`] even mid-`produce`
/// (load, use, drop). Resolved durable paths are unchanged from the former
/// absolute `/tez/world_state/<…>` constants.
///
/// [`Snapshot`]: tezos_evm_runtime::snapshot::Snapshot
pub fn load_tez_world_state_keyspace<Host: KeySpaceLoader>(
    host: &mut Host,
) -> Result<Host::KeySpace, KeySpaceLoaderError> {
    host.load_or_create(
        "/tez/world_state"
            .parse()
            .expect("`/tez/world_state` is a valid keyspace name"),
    )
}

/// KeySpace counterpart of `tezos_storage::store_bin`: serialize a [`BinWriter`]
/// value and `set` it at a keyspace-relative `key`.
fn ks_store_bin<T: tezos_data_encoding::enc::BinWriter>(
    base: &mut impl KeySpace,
    key: &Key,
    value: &T,
) -> Result<(), Error> {
    let mut bytes = Vec::new();
    value
        .bin_write(&mut bytes)
        .map_err(|e| StorageError::KeySpaceMsg(format!("bin_write: {e:?}")))?;
    base.set(key, bytes).map_err(Error::from)
}

/// KeySpace counterpart of `tezos_storage::read_optional_nom_value`: read a
/// [`NomReader`] value at `key`, returning `None` when the key is absent.
fn ks_read_optional_nom<T: for<'a> NomReader<'a>>(
    base: &impl KeySpace,
    key: &Key,
) -> Result<Option<T>, Error> {
    match base.get(key) {
        None => Ok(None),
        Some(bytes) => {
            let (_, value) = T::nom_read(&bytes)
                .map_err(|e| StorageError::KeySpaceMsg(format!("nom_read: {e:?}")))?;
            Ok(Some(value))
        }
    }
}

/// KeySpace counterpart of [`tezos_storage::read_b58_kt1`]: read a base58
/// `KT1` hash stored at a keyspace-relative `key`. Reads at most
/// [`KT1_B58_SIZE`] bytes, matching the original `store_read(path, 0, …)`.
fn read_b58_kt1_key(base: &impl KeySpace, key: &Key) -> Option<ContractKt1Hash> {
    let mut buf = [0u8; KT1_B58_SIZE];
    let n = base.read(key, 0, &mut buf)?;
    let kt1_b58 = String::from_utf8(buf[..n].to_vec()).ok()?;
    ContractKt1Hash::from_b58check(&kt1_b58).ok()
}

#[derive(
    FromPrimitive, ToPrimitive, Copy, Debug, Clone, PartialEq, Eq, PartialOrd, Ord,
)]
#[repr(u64)]
pub enum StorageVersion {
    V11 = 11,
    V12,
    V13,
    V14,
    V15,
    V16,
    V17,
    V18,
    V19,
    V20,
    V21,
    V22,
    V23,
    V24,
    V25,
    V26,
    V27,
    V28,
    V29,
    V30,
    V31,
    V32,
    V33,
    V34,
    V35,
    V36,
    V37,
    V38,
    V39,
    V40,
    V41,
    V42,
    V43,
    V44,
    V45,
    V46,
    V47,
    V48,
    V49,
    V50,
    V51,
    V52,
    V53,
    V54,
    V55,
    V56,
    V57,
    V58,
    V59,
    V60,
}

impl From<StorageVersion> for u64 {
    fn from(value: StorageVersion) -> Self {
        ToPrimitive::to_u64(&value).expect("StorageVersion fits in `u64` primitive")
    }
}

impl StorageVersion {
    pub fn next(self) -> Option<StorageVersion> {
        FromPrimitive::from_u64(u64::from(self) + 1)
    }
}

pub const STORAGE_VERSION: StorageVersion = StorageVersion::V60;

pub const PRIVATE_FLAG_PATH: RefPath = RefPath::assert_from(b"/base/remove_whitelist");

pub const STORAGE_VERSION_PATH: RefPath = RefPath::assert_from(b"/base/storage_version");
pub const LEGACY_STORAGE_VERSION_PATH: RefPath =
    RefPath::assert_from(b"/evm/storage_version");

pub const ADMIN: RefPath = RefPath::assert_from(b"/base/admin");
pub const SEQUENCER_GOVERNANCE: RefPath =
    RefPath::assert_from(b"/evm/world_state/sequencer_governance");
// `kernel_governance`, `kernel_security_governance` and `delayed_bridge` are
// now read through the `/base` keyspace via their `*_KEY` relative keys; the
// absolute path constants were removed with the last reader that used them.

/// Keyspace-relative keys under the `/base` keyspace (Phase 1 of the KeySpace
/// consumer migration). Each shrinks the former absolute `/base/<…>` path to a
/// keyspace-relative `Key`; the reader takes a `/base` [`KeySpace`] handle
/// instead of `&mut impl StorageV1`. The resolved durable path is unchanged
/// (`/base` + key), so existing state stays byte-compatible.
pub const MAXIMUM_ALLOWED_TICKS_KEY: &Key = Key::from_static(b"/maximum_allowed_ticks");
pub const ADMIN_KEY: &Key = Key::from_static(b"/admin");
pub const KERNEL_GOVERNANCE_KEY: &Key = Key::from_static(b"/kernel_governance");
pub const KERNEL_SECURITY_GOVERNANCE_KEY: &Key =
    Key::from_static(b"/kernel_security_governance");
pub const DELAYED_BRIDGE_KEY: &Key = Key::from_static(b"/delayed_bridge");
pub const ENABLE_FA_BRIDGE_KEY: &Key =
    Key::from_static(b"/feature_flags/enable_fa_bridge");
pub const MAX_BLUEPRINT_LOOKAHEAD_IN_SECONDS_KEY: &Key =
    Key::from_static(b"/max_blueprint_lookahead_in_seconds");
pub const ENABLE_DAL_KEY: &Key = Key::from_static(b"/feature_flags/enable_dal");
pub const DAL_SLOTS_KEY: &Key = Key::from_static(b"/dal_slots");
pub const DISABLE_LEGACY_DAL_SIGNALS_KEY: &Key =
    Key::from_static(b"/feature_flags/disable_legacy_dal_signals");
pub const DAL_PUBLISHERS_WHITELIST_KEY: &Key =
    Key::from_static(b"/dal_publishers_whitelist");
pub const KERNEL_VERSION_KEY: &Key = Key::from_static(b"/kernel_version");
pub const L1_LEVEL_KEY: &Key = Key::from_static(b"/l1_level");
pub const INFO_PER_LEVEL_TIMESTAMP_KEY: &Key =
    Key::from_static(b"/info_per_level/timestamp");
pub const DELAYED_INBOX_TIMEOUT_KEY: &Key = Key::from_static(b"/delayed_inbox_timeout");
pub const DELAYED_INBOX_MIN_LEVELS_KEY: &Key =
    Key::from_static(b"/delayed_inbox_min_levels");
pub const KEEP_EVENTS_KEY: &Key = Key::from_static(b"/keep_rollup_events");
/// Keyspace-relative prefix of the rollup-events [`KeyspaceIndexableStorage`]
/// (formerly the absolute `/base/rollup_events`).
pub const ROLLUP_EVENTS_PREFIX: &str = "/rollup_events";
/// Keyspace-relative keys for the simulation IPC scalars (formerly the
/// absolute `/base/evm_simulation_result` / `/base/simulation_http_traces`).
/// These are node-driven IPC channels written outside any block snapshot.
pub const SIMULATION_RESULT_KEY: &Key = Key::from_static(b"/evm_simulation_result");
pub const SIMULATION_HTTP_TRACES_KEY: &Key = Key::from_static(b"/simulation_http_traces");

pub const MAXIMUM_GAS_PER_TRANSACTION: RefPath =
    RefPath::assert_from(b"/evm/world_state/maximum_gas_per_transaction");

// Path to the block in progress, used between reboots
const EVM_BLOCK_IN_PROGRESS: RefPath =
    RefPath::assert_from(b"/evm/world_state/blocks/in_progress");

pub const EVM_TRANSACTIONS_RECEIPTS: RefPath =
    RefPath::assert_from(b"/evm/world_state/transactions_receipts");

pub const EVM_TRANSACTIONS_OBJECTS: RefPath =
    RefPath::assert_from(b"/evm/world_state/transactions_objects");

const EVM_CHAIN_ID: RefPath = RefPath::assert_from(b"/evm/world_state/chain_id");

// `/tez/world_state/chain_id` and `michelson_runtime/sunrise_level` are now
// read/written through the `/tez/world_state` keyspace via the relative keys
// below (Phase 2). `target_sunrise_level` is still read on the raw host: it is
// read by `ExperimentalFeatures::read_from_storage` whose `+ KeySpaceLoader`
// bound would cascade through the `ChainConfigTrait::fetch_hashes_from_delayed_inbox`
// trait method and the blueprint-parsing path.
pub const MICHELSON_RUNTIME_CHAIN_ID_KEY: &Key = Key::from_static(b"/chain_id");
pub const MICHELSON_RUNTIME_SUNRISE_LEVEL_KEY: &Key =
    Key::from_static(b"/michelson_runtime/sunrise_level");

// Path to the Multichain feature flag. If there is nothing at this path,
// a single chain is used.
#[allow(dead_code)]
pub const ENABLE_MULTICHAIN: RefPath =
    RefPath::assert_from(b"/base/feature_flags/enable_multichain");

pub const ENABLE_TEZOS_RUNTIME: RefPath =
    RefPath::assert_from(b"/base/feature_flags/enable_tezos_runtime");

// Target EVM block number for the Michelson runtime sunrise. Written by the
// installer when scheduling a future activation.
const MICHELSON_RUNTIME_TARGET_SUNRISE_LEVEL: RefPath =
    RefPath::assert_from(b"/tez/world_state/michelson_runtime/target_sunrise_level");

pub const ENABLE_MICHELSON_GAS_REFUND: RefPath =
    RefPath::assert_from(b"/base/feature_flags/enable_michelson_gas_refund");

// Per-chain configuration lives under the `/base` keyspace at the dynamic key
// `/chain_configurations/<chain_id>/...`; see `read_chain_family`.

const EVM_MINIMUM_BASE_FEE_PER_GAS: RefPath =
    RefPath::assert_from(b"/evm/world_state/fees/minimum_base_fee_per_gas");
const EVM_MICHELSON_TO_EVM_GAS_MULTIPLIER: RefPath =
    RefPath::assert_from(b"/evm/world_state/fees/michelson_to_evm_gas_multiplier");
const EVM_DA_FEE: RefPath =
    RefPath::assert_from(b"/evm/world_state/fees/da_fee_per_byte");
const BACKLOG_PATH: RefPath = RefPath::assert_from(b"/evm/world_state/fees/backlog");
const BACKLOG_TIMESTAMP_PATH: RefPath =
    RefPath::assert_from(b"/evm/world_state/fees/last_timestamp");

/// The sequencer pool is the designated account that the data-availability fees are sent to.
///
/// This may be updated by the governance mechanism over time. If it is not set, the data-availability
/// fees are instead burned.
pub const SEQUENCER_POOL_PATH: RefPath =
    RefPath::assert_from(b"/evm/world_state/sequencer_pool_address");

const EVM_BURNED_FEES: RefPath = RefPath::assert_from(b"/evm/world_state/fees/burned");

// `evm_simulation_result` / `simulation_http_traces` are now written through
// the `/base` keyspace via `SIMULATION_RESULT_KEY` / `SIMULATION_HTTP_TRACES_KEY`.

/// Flag path enabling per-transaction HTTP trace capture during block
/// replay. The `__` prefix follows the existing convention for node-driven
/// control keys — cf. `/base/__evm_node`, `/base/__simulation/...`,
/// `/base/__delayed_input`: the node writes the key via `alter_evm_state`
/// just before the replay and the kernel reads it exactly once at the top
/// of `block::produce` (outside the `SafeStorage` wrapper), then threads
/// the resulting boolean through `compute_bip` → `compute` →
/// `ChainConfigTrait::apply_transaction` → the three apply sites. The
/// flag therefore has no lifetime beyond a single replay and nothing
/// else in the kernel touches this path.
pub const HTTP_TRACE_ENABLED: RefPath =
    RefPath::assert_from(b"/base/__http_trace_enabled");

/// Storage root under which traces are persisted per transaction.
///
/// The writes happen through the `SafeStorage`-wrapped host (the apply
/// sites have no direct access to the underlying host), so they land in
/// `/tmp/base/__http_trace/traces`. The block-finalization path calls
/// [`SafeStorage::promote_http_trace`] to move that subtree out of
/// `/tmp/` to the real `/base/__http_trace/traces` location. We do *not*
/// add `/base/__http_trace` to the SafeStorage roots — it would force a
/// `store_copy` of the subtree on every block, while HTTP traces only
/// exist during the dedicated per-tx replay driven by
/// [`HTTP_TRACE_ENABLED`].
const HTTP_TRACES_ROOT: RefPath = RefPath::assert_from(b"/base/__http_trace/traces");

// Path to the number of seconds until delayed txs are timed out.

// Path to the number of l1 levels that need to pass for a
// delayed tx to be timed out.

// Path to the tz1 administrating the sequencer. If there is nothing
// at this path, the kernel is in proxy mode.
use revm_etherlink::storage::world_state_handler::SEQUENCER_KEY_PATH;

// Path to the DAL feature flag. If there is nothing at this path, DAL
// is not used.
pub const ENABLE_DAL: RefPath = RefPath::assert_from(b"/base/feature_flags/enable_dal");

// The flag that disables legacy DAL slot import signals is now read through the
// `/base` keyspace via `DISABLE_LEGACY_DAL_SIGNALS_KEY`. When set, the kernel
// ignores `DalSlotImportSignals` external messages and instead relies on
// `DalAttestedSlots` internal messages from the protocol.

// Path to the DAL slot indices to use.
pub const DAL_SLOTS: RefPath = RefPath::assert_from(b"/base/dal_slots");

// The whitelist of authorized DAL publishers (public key hashes) is now read
// through the `/base` keyspace via `DAL_PUBLISHERS_WHITELIST_KEY`.
// NOTE: Empty whitelist means reject all publishers (therefore all slots).

// Path where the input for the tracer is stored by the sequencer.
const TRACER_INPUT: RefPath = RefPath::assert_from(b"/base/trace/input");

// If this path contains a value, the fa bridge is enabled in the kernel.
pub const ENABLE_FA_BRIDGE: RefPath =
    RefPath::assert_from(b"/base/feature_flags/enable_fa_bridge");
// `max_blueprint_lookahead_in_seconds` is now read through the `/base`
// keyspace via `MAX_BLUEPRINT_LOOKAHEAD_IN_SECONDS_KEY`.

pub fn store_simulation_result<T>(
    host: &mut (impl StorageV1 + KeySpaceLoader),
    result: SimulationResult<T, String>,
) -> Result<(), anyhow::Error>
where
    T: Decodable + Encodable,
{
    let encoded = result.to_bytes();
    let mut base = load_base_keyspace(host).map_err(Error::from)?;
    base.set(SIMULATION_RESULT_KEY, encoded)
        .map_err(Error::from)
        .context("Failed to write the simulation result.")
}

pub fn store_simulation_http_traces(
    host: &mut (impl StorageV1 + KeySpaceLoader),
    traces: &[tezosx_journal::HttpTrace],
) -> Result<(), anyhow::Error> {
    let mut stream = rlp::RlpStream::new_list(traces.len());
    for trace in traces {
        stream.append(trace);
    }
    let encoded = stream.out();
    let mut base = load_base_keyspace(host).map_err(Error::from)?;
    base.set(SIMULATION_HTTP_TRACES_KEY, encoded)
        .map_err(Error::from)
        .context("Failed to write the simulation HTTP traces.")
}

/// Returns whether per-transaction HTTP trace capture is enabled for the
/// current kernel run. Called exactly once per block, at the top of
/// `block::produce` (and of `sub_block::handle_run_transaction`) before
/// any `SafeStorage` wrapping, so the lookup is a single host call per
/// block and the result is passed down through the apply chain as a
/// plain boolean. A missing key (the common case) returns `false`; an
/// error is treated as "flag absent" so a transient storage failure
/// cannot crash the replay.
pub fn is_http_trace_enabled(host: &impl StorageV1) -> bool {
    matches!(host.store_has(&HTTP_TRACE_ENABLED), Ok(Some(_)))
}

/// Returns the durable storage path under which the HTTP traces for the
/// transaction `tx_hash` are written when HTTP trace capture is enabled.
pub fn http_traces_path(tx_hash: &TransactionHash) -> Result<OwnedPath, Error> {
    let raw_suffix: Vec<u8> = format!("/{}", hex::encode(tx_hash)).into();
    let suffix = OwnedPath::try_from(raw_suffix)?;
    concat(&HTTP_TRACES_ROOT, &suffix).map_err(Error::from)
}

/// Store the HTTP traces collected for a single transaction during a replay
/// driven by the `http_trace*` RPCs. The traces are RLP-encoded as a list,
/// using the same shape as [`store_simulation_http_traces`] so both outputs
/// share the EVM-node-side decoder.
pub fn store_http_traces_for_tx(
    host: &mut impl StorageV1,
    tx_hash: &TransactionHash,
    traces: &[tezosx_journal::HttpTrace],
) -> Result<(), anyhow::Error> {
    let path = http_traces_path(tx_hash)?;
    let mut stream = rlp::RlpStream::new_list(traces.len());
    for trace in traces {
        stream.append(trace);
    }
    let encoded = stream.out();
    host.store_write_all(&path, &encoded)
        .context("Failed to write the per-transaction HTTP traces.")
}

/// When `enabled` is set and the journal captured at least one HTTP
/// exchange, persist the traces for `tx_hash`. `enabled` comes from a
/// single read of [`HTTP_TRACE_ENABLED`] done once per block outside the
/// `SafeStorage` wrap (see `block::produce`), so the apply sites do not
/// re-read the flag per transaction and the flag itself does not need
/// to live inside the world-state subtree.
///
/// Transactions that performed no cross-runtime HTTP call write nothing
/// — the EVM node side treats a missing key as the empty list, so there
/// is no observable difference and we avoid filling the trace subtree
/// with empty-list entries on blocks where only a minority of
/// transactions perform CRACs. Failures are logged but never
/// propagated, so instrumentation cannot break the replay itself.
pub fn maybe_store_http_traces_for_tx(
    host: &mut impl StorageV1,
    enabled: bool,
    tx_hash: &TransactionHash,
    journal: &tezosx_journal::TezosXJournal,
) {
    if !enabled {
        return;
    }
    let traces = journal.http_traces();
    if traces.is_empty() {
        return;
    }
    if let Err(err) = store_http_traces_for_tx(host, tx_hash, traces) {
        log!(
            Error,
            "Failed to store HTTP traces for tx {}: {:?}",
            hex::encode(tx_hash),
            err
        );
    }
}

const CHUNKED_TRANSACTIONS: RefPath = RefPath::assert_from(b"/chunked_transactions");
const CHUNKED_TRANSACTION_NUM_CHUNKS: RefPath = RefPath::assert_from(b"/num_chunks");
const CHUNKED_HASHES: RefPath = RefPath::assert_from(b"/chunk_hashes");

pub fn chunked_transaction_path(tx_hash: &TransactionHash) -> Result<OwnedPath, Error> {
    let hash = hex::encode(tx_hash);
    let raw_chunked_transaction_path: Vec<u8> = format!("/{hash}").into();
    let chunked_transaction_path = OwnedPath::try_from(raw_chunked_transaction_path)?;
    concat(&CHUNKED_TRANSACTIONS, &chunked_transaction_path).map_err(Error::from)
}

fn chunked_transaction_num_chunks_path(
    chunked_transaction_path: &OwnedPath,
) -> Result<OwnedPath, Error> {
    concat(chunked_transaction_path, &CHUNKED_TRANSACTION_NUM_CHUNKS).map_err(Error::from)
}

pub fn chunked_hashes_transaction_path(
    chunked_transaction_path: &OwnedPath,
) -> Result<OwnedPath, Error> {
    concat(chunked_transaction_path, &CHUNKED_HASHES).map_err(Error::from)
}

pub fn chunked_transaction_hash_exists(
    host: &mut impl StorageV1,
    chunked_transaction_path: &OwnedPath,
    hash: &TransactionHash,
) -> Result<bool, Error> {
    let path = chunked_hashes_transaction_path(chunked_transaction_path)?;
    let value = host.store_read_all(&path)?;
    let rlp = rlp::Rlp::new(value.as_slice());
    for e in rlp.as_list::<Vec<u8>>()? {
        let h = TransactionHash::try_from(e.as_slice())
            .map_err(|_| Error::RlpDecoderError(rlp::DecoderError::RlpInvalidLength))?;
        if h == *hash {
            return Ok(true);
        }
    }
    Ok(false)
}

pub fn transaction_chunk_path(
    chunked_transaction_path: &OwnedPath,
    i: u16,
) -> Result<OwnedPath, Error> {
    let raw_i_path: Vec<u8> = format!("/{i}").into();
    let i_path = OwnedPath::try_from(raw_i_path)?;
    concat(chunked_transaction_path, &i_path).map_err(Error::from)
}

fn is_transaction_complete(
    host: &mut impl StorageV1,
    chunked_transaction_path: &OwnedPath,
    num_chunks: u16,
) -> Result<bool, Error> {
    for i in 0..num_chunks {
        let transaction_chunk_path = transaction_chunk_path(chunked_transaction_path, i)?;
        if host.store_has(&transaction_chunk_path)?.is_none() {
            return Ok(false);
        }
    }
    Ok(true)
}

fn chunked_transaction_num_chunks_by_path(
    host: &mut impl StorageV1,
    chunked_transaction_path: &OwnedPath,
) -> Result<u16, Error> {
    let chunked_transaction_num_chunks_path =
        chunked_transaction_num_chunks_path(chunked_transaction_path)?;
    let mut buffer = [0u8; 2];
    store_read_slice(host, &chunked_transaction_num_chunks_path, &mut buffer, 2)?;
    Ok(u16::from_le_bytes(buffer))
}

pub fn chunked_transaction_num_chunks(
    host: &mut impl StorageV1,
    tx_hash: &TransactionHash,
) -> Result<u16, Error> {
    let chunked_transaction_path = chunked_transaction_path(tx_hash)?;
    chunked_transaction_num_chunks_by_path(host, &chunked_transaction_path)
}

fn store_transaction_chunk_data(
    host: &mut impl StorageV1,
    transaction_chunk_path: &OwnedPath,
    data: Vec<u8>,
) -> Result<(), Error> {
    match host.store_has(transaction_chunk_path)? {
        Some(ValueType::Value | ValueType::ValueWithSubtree) => Ok(()),
        _ => {
            if data.len() > MAX_FILE_CHUNK_SIZE {
                // It comes from an input so it's maximum 4096 bytes (with the message header).
                let (data1, data2) = data.split_at(MAX_FILE_CHUNK_SIZE);
                host.store_write(transaction_chunk_path, data1, 0)?;
                host.store_write(transaction_chunk_path, data2, MAX_FILE_CHUNK_SIZE)
            } else {
                host.store_write(transaction_chunk_path, &data, 0)
            }?;
            Ok(())
        }
    }
}

pub fn read_transaction_chunk_data(
    host: &mut impl StorageV1,
    transaction_chunk_path: &OwnedPath,
) -> Result<Vec<u8>, Error> {
    let data_size = host.store_value_size(transaction_chunk_path)?;

    if data_size > MAX_FILE_CHUNK_SIZE {
        let mut data1 =
            host.store_read(transaction_chunk_path, 0, MAX_FILE_CHUNK_SIZE)?;
        let mut data2 = host.store_read(
            transaction_chunk_path,
            MAX_FILE_CHUNK_SIZE,
            MAX_FILE_CHUNK_SIZE,
        )?;
        let _ = &mut data1.append(&mut data2);
        Ok(data1)
    } else {
        Ok(host.store_read(transaction_chunk_path, 0, MAX_FILE_CHUNK_SIZE)?)
    }
}

fn get_full_transaction(
    host: &mut impl StorageV1,
    chunked_transaction_path: &OwnedPath,
    num_chunks: u16,
) -> Result<Vec<u8>, Error> {
    let mut buffer = Vec::new();
    for i in 0..num_chunks {
        let transaction_chunk_path = transaction_chunk_path(chunked_transaction_path, i)?;
        let mut data = read_transaction_chunk_data(host, &transaction_chunk_path)?;
        let _ = &mut buffer.append(&mut data);
    }
    Ok(buffer)
}

pub fn remove_chunked_transaction(
    host: &mut impl StorageV1,
    tx_hash: &TransactionHash,
) -> Result<(), Error> {
    let chunked_transaction_path = chunked_transaction_path(tx_hash)?;
    let nb_chunks =
        match chunked_transaction_num_chunks_by_path(host, &chunked_transaction_path) {
            Ok(n) => n,
            Err(Error::Storage(StorageError::Runtime(RuntimeError::PathNotFound))) => {
                return Ok(())
            }
            Err(e) => return Err(e),
        };
    for i in 0..nb_chunks {
        let transaction_chunk_path =
            transaction_chunk_path(&chunked_transaction_path, i)?;
        host.store_delete(&transaction_chunk_path)?;
    }
    host.store_delete(&chunked_transaction_num_chunks_path(
        &chunked_transaction_path,
    )?)?;
    host.store_delete(&chunked_hashes_transaction_path(&chunked_transaction_path)?)?;
    Ok(())
}

/// Store the transaction chunk in the storage. Returns the full transaction
/// if the last chunk to store is the last missing chunk.
pub fn store_transaction_chunk(
    host: &mut impl StorageV1,
    tx_hash: &TransactionHash,
    i: u16,
    data: Vec<u8>,
) -> Result<Option<Vec<u8>>, Error> {
    let chunked_transaction_path = chunked_transaction_path(tx_hash)?;
    let num_chunks =
        chunked_transaction_num_chunks_by_path(host, &chunked_transaction_path)?;

    // Store the new transaction chunk.
    let transaction_chunk_path = transaction_chunk_path(&chunked_transaction_path, i)?;
    store_transaction_chunk_data(host, &transaction_chunk_path, data)?;

    // If the chunk was the last one, we gather all the chunks and remove the
    // sub elements.
    if is_transaction_complete(host, &chunked_transaction_path, num_chunks)? {
        let data = get_full_transaction(host, &chunked_transaction_path, num_chunks)?;
        remove_chunked_transaction(host, tx_hash)?;
        Ok(Some(data))
    } else {
        Ok(None)
    }
}

pub fn create_chunked_transaction<Host>(
    host: &mut Host,
    tx_hash: &TransactionHash,
    num_chunks: u16,
    chunk_hashes: Vec<TransactionHash>,
) -> Result<(), Error>
where
    Host: StorageV1,
{
    let chunked_transaction_path = chunked_transaction_path(tx_hash)?;

    // A new chunked transaction creates the `../<tx_hash>/num_chunks`, if there
    // is at least one key, it was already created.
    if chunked_transaction_num_chunks_by_path(host, &chunked_transaction_path)
        .unwrap_or(0)
        > 0
    {
        log!(
            Info,
            "The chunked transaction {} already exist, ignoring the message.\n",
            hex::encode(tx_hash)
        );
        return Ok(());
    }

    let chunked_transaction_num_chunks_path =
        chunked_transaction_num_chunks_path(&chunked_transaction_path)?;
    host.store_write(
        &chunked_transaction_num_chunks_path,
        &u16::to_le_bytes(num_chunks),
        0,
    )?;

    let mut rlp = rlp::RlpStream::new_list(chunk_hashes.len());
    for chunk_hash in chunk_hashes.iter() {
        rlp.append(&chunk_hash.as_slice());
    }
    host.store_write(
        &chunked_hashes_transaction_path(&chunked_transaction_path)?,
        &rlp.out(),
        0,
    )?;
    Ok(())
}

pub fn store_chain_id(host: &mut impl StorageV1, chain_id: U256) -> Result<(), Error> {
    write_u256_le(host, &EVM_CHAIN_ID, chain_id).map_err(Error::from)
}

pub fn read_chain_id(host: &impl StorageV1) -> Result<U256, Error> {
    read_u256_le(host, &EVM_CHAIN_ID).map_err(Error::from)
}

pub fn store_michelson_runtime_chain_id(
    host: &mut (impl StorageV1 + KeySpaceLoader),
    chain_id: &ChainId,
) -> Result<(), Error> {
    let mut tez = load_tez_world_state_keyspace(host)?;
    ks_store_bin(&mut tez, MICHELSON_RUNTIME_CHAIN_ID_KEY, chain_id)
}

pub fn read_michelson_runtime_chain_id(
    host: &mut (impl StorageV1 + KeySpaceLoader),
) -> Result<Option<ChainId>, Error> {
    let tez = load_tez_world_state_keyspace(host)?;
    ks_read_optional_nom(&tez, MICHELSON_RUNTIME_CHAIN_ID_KEY)
}

pub fn read_minimum_base_fee_per_gas(host: &impl StorageV1) -> Result<U256, Error> {
    read_u256_le(host, &EVM_MINIMUM_BASE_FEE_PER_GAS).map_err(Error::from)
}

pub fn read_backlog(host: &impl StorageV1) -> Result<u64, Error> {
    read_u64_le(host, &BACKLOG_PATH).map_err(Error::from)
}

pub fn store_backlog(host: &mut impl StorageV1, value: u64) -> Result<(), Error> {
    write_u64_le(host, &BACKLOG_PATH, value).map_err(Error::from)
}

pub fn read_backlog_timestamp(host: &impl StorageV1) -> Result<u64, Error> {
    read_u64_le(host, &BACKLOG_TIMESTAMP_PATH).map_err(Error::from)
}

pub fn store_backlog_timestamp(
    host: &mut impl StorageV1,
    value: u64,
) -> Result<(), Error> {
    write_u64_le(host, &BACKLOG_TIMESTAMP_PATH, value)?;
    Ok(())
}

pub fn store_minimum_base_fee_per_gas(
    host: &mut impl StorageV1,
    price: U256,
) -> Result<(), Error> {
    write_u256_le(host, &EVM_MINIMUM_BASE_FEE_PER_GAS, price).map_err(Error::from)
}

pub fn read_michelson_to_evm_gas_multiplier(host: &impl StorageV1) -> Result<u64, Error> {
    read_u64_le(host, &EVM_MICHELSON_TO_EVM_GAS_MULTIPLIER).map_err(Error::from)
}

pub fn store_michelson_to_evm_gas_multiplier(
    host: &mut impl StorageV1,
    value: u64,
) -> Result<(), Error> {
    write_u64_le(host, &EVM_MICHELSON_TO_EVM_GAS_MULTIPLIER, value).map_err(Error::from)
}

pub fn store_da_fee(
    host: &mut impl StorageV1,
    base_fee_per_gas: U256,
) -> Result<(), Error> {
    write_u256_le(host, &EVM_DA_FEE, base_fee_per_gas).map_err(Error::from)
}

pub fn read_da_fee(host: &impl StorageV1) -> Result<U256, Error> {
    read_u256_le(host, &EVM_DA_FEE).map_err(Error::from)
}

pub fn update_burned_fees(
    host: &mut impl StorageV1,
    burned_fee: U256,
) -> Result<(), Error> {
    let path = &EVM_BURNED_FEES;
    let current = read_u256_le(host, path).unwrap_or_else(|_| U256::zero());
    let new = current.saturating_add(burned_fee);
    write_u256_le(host, path, new).map_err(Error::from)
}

#[cfg(test)]
pub fn read_burned_fees(host: &mut impl StorageV1) -> U256 {
    let path = &EVM_BURNED_FEES;
    read_u256_le(host, path).unwrap_or_else(|_| U256::zero())
}

pub fn read_sequencer_pool_address<Host>(host: &Host) -> Option<H160>
where
    Host: StorageV1,
{
    let mut bytes = [0; std::mem::size_of::<H160>()];
    let Ok(20) = host.store_read_slice(&SEQUENCER_POOL_PATH, 0, bytes.as_mut_slice())
    else {
        log!(Debug, "No sequencer pool address set");
        return None;
    };
    Some(bytes.into())
}

pub fn store_sequencer_pool_address(
    host: &mut impl StorageV1,
    address: H160,
) -> Result<(), Error> {
    let bytes = address.to_fixed_bytes();
    host.store_write(&SEQUENCER_POOL_PATH, bytes.as_slice(), 0)?;
    Ok(())
}

#[allow(dead_code)]
pub fn read_l1_level(host: &mut (impl StorageV1 + KeySpaceLoader)) -> Result<u32, Error> {
    let base = load_base_keyspace(host)?;
    let bytes = base
        .get(L1_LEVEL_KEY)
        .ok_or(Error::Storage(StorageError::Runtime(
            RuntimeError::PathNotFound,
        )))?;
    let buffer: [u8; 4] = bytes.as_slice().try_into().map_err(|_| {
        Error::Storage(StorageError::InvalidLoadValue {
            expected: 4,
            actual: bytes.len(),
        })
    })?;
    Ok(u32::from_le_bytes(buffer))
}

pub fn store_l1_level(
    host: &mut (impl StorageV1 + KeySpaceLoader),
    level: u32,
) -> Result<(), Error> {
    let mut base = load_base_keyspace(host)?;
    base.set(L1_LEVEL_KEY, level.to_le_bytes())
        .map_err(Error::from)
}

pub fn store_last_info_per_level_timestamp(
    host: &mut (impl StorageV1 + KeySpaceLoader),
    timestamp: Timestamp,
) -> Result<(), Error> {
    let mut base = load_base_keyspace(host)?;
    base.set(INFO_PER_LEVEL_TIMESTAMP_KEY, timestamp.i64().to_le_bytes())
        .map_err(Error::from)
}

pub fn read_last_info_per_level_timestamp(
    host: &mut (impl StorageV1 + KeySpaceLoader),
) -> Result<Timestamp, Error> {
    let base = load_base_keyspace(host)?;
    let bytes = base
        .get(INFO_PER_LEVEL_TIMESTAMP_KEY)
        .ok_or(Error::Storage(StorageError::Runtime(
            RuntimeError::PathNotFound,
        )))?;
    let buffer: [u8; 8] = bytes.as_slice().try_into().map_err(|_| {
        Error::Storage(StorageError::InvalidLoadValue {
            expected: 8,
            actual: bytes.len(),
        })
    })?;
    Ok(i64::from_le_bytes(buffer).into())
}

pub fn read_admin(base: &impl KeySpace) -> Option<ContractKt1Hash> {
    read_b58_kt1_key(base, ADMIN_KEY)
}

pub fn read_sequencer_governance(host: &mut impl StorageV1) -> Option<ContractKt1Hash> {
    read_b58_kt1(host, &SEQUENCER_GOVERNANCE)
}

pub fn read_kernel_governance(base: &impl KeySpace) -> Option<ContractKt1Hash> {
    read_b58_kt1_key(base, KERNEL_GOVERNANCE_KEY)
}

pub fn read_kernel_security_governance(base: &impl KeySpace) -> Option<ContractKt1Hash> {
    read_b58_kt1_key(base, KERNEL_SECURITY_GOVERNANCE_KEY)
}

pub fn read_maximum_allowed_ticks(base: &impl KeySpace) -> Option<u64> {
    let bytes = base.get(MAXIMUM_ALLOWED_TICKS_KEY)?;
    let arr: [u8; 8] = bytes.as_slice().try_into().ok()?;
    Some(u64::from_le_bytes(arr))
}

/// Reads the maximum gas per transaction. If the value cannot found in the storage,
/// we write the kernel default value in the storage. The value becomes accessible
/// from outside the kernel.
pub fn read_or_set_maximum_gas_per_transaction(
    host: &mut impl StorageV1,
) -> anyhow::Result<u64> {
    match read_u64_le(host, &MAXIMUM_GAS_PER_TRANSACTION) {
        Ok(gas_limit) => Ok(gas_limit),
        Err(_) => {
            write_u64_le(host, &MAXIMUM_GAS_PER_TRANSACTION, MAXIMUM_GAS_LIMIT)?;
            Ok(MAXIMUM_GAS_LIMIT)
        }
    }
}

pub fn store_storage_version(
    host: &mut impl StorageV1,
    storage_version: StorageVersion,
) -> Result<(), Error> {
    let storage_version = u64::from(storage_version);
    host.store_write(&STORAGE_VERSION_PATH, &storage_version.to_le_bytes(), 0)
        .map_err(Error::from)?;
    // Clean up legacy path so only /base/storage_version remains.
    let _ = host.store_delete(&LEGACY_STORAGE_VERSION_PATH);
    Ok(())
}

pub fn read_storage_version<Host>(host: &mut Host) -> Result<StorageVersion, Error>
where
    Host: StorageV1,
{
    // Try the new /base/ path first, fall back to legacy /evm/ path
    // only when the new path does not exist yet.
    let size = std::mem::size_of::<u64>();
    let bytes = match host.store_read(&STORAGE_VERSION_PATH, 0, size) {
        Ok(bytes) => bytes,
        Err(RuntimeError::PathNotFound) => {
            host.store_read(&LEGACY_STORAGE_VERSION_PATH, 0, size)?
        }
        Err(e) => return Err(e.into()),
    };
    let slice_of_bytes: [u8; 8] =
        bytes[..].try_into().map_err(|_| Error::InvalidConversion)?;
    let version_u64 = u64::from_le_bytes(slice_of_bytes);
    let version = FromPrimitive::from_u64(version_u64).ok_or(Error::InvalidConversion)?;
    log!(Debug, "Current storage version: {:?}", version);
    Ok(version)
}

pub fn read_kernel_version(base: &impl KeySpace) -> Option<String> {
    let bytes = base.get(KERNEL_VERSION_KEY)?;
    String::from_utf8(bytes).ok()
}

pub fn store_kernel_version(
    base: &mut impl KeySpace,
    kernel_version: &str,
) -> Result<(), Error> {
    base.set(KERNEL_VERSION_KEY, kernel_version.as_bytes())
        .map_err(Error::from)
}

// DO NOT RENAME: function name is used during benchmark
// Never inlined when the kernel is compiled for benchmarks, to ensure the
// function is visible in the profiling results.
#[cfg_attr(feature = "benchmark", inline(never))]
pub fn store_block_in_progress<Host>(
    host: &mut Host,
    bip: &BlockInProgress,
) -> anyhow::Result<()>
where
    Host: StorageV1,
{
    let path = OwnedPath::from(EVM_BLOCK_IN_PROGRESS);
    let bytes = &bip.rlp_bytes();
    log!(
        Benchmarking,
        "Storing Block In Progress of size {}",
        bytes.len()
    );
    host.store_write_all(&path, bytes)
        .context("Failed to store current block in progress")
}

// DO NOT RENAME: function name is used during benchmark
// Never inlined when the kernel is compiled for benchmarks, to ensure the
// function is visible in the profiling results.
#[cfg_attr(feature = "benchmark", inline(never))]
pub fn read_block_in_progress<Host>(
    host: &Host,
) -> anyhow::Result<Option<BlockInProgress>>
where
    Host: StorageV1,
{
    let path = OwnedPath::from(EVM_BLOCK_IN_PROGRESS);
    if let Some(ValueType::Value) = host.store_has(&path)? {
        let bytes = host
            .store_read_all(&path)
            .context("Failed to read current block in progress")?;
        log!(
            Benchmarking,
            "Reading Block In Progress of size {}",
            bytes.len()
        );
        let decoder = Rlp::new(bytes.as_slice());
        let bip = BlockInProgress::decode(&decoder)
            .context("Failed to decode current block in progress")?;
        Ok(Some(bip))
    } else {
        Ok(None)
    }
}

pub fn delete_block_in_progress(host: &mut impl StorageV1) -> anyhow::Result<()> {
    host.store_delete(&EVM_BLOCK_IN_PROGRESS)
        .context("Failed to delete block in progress")
}

pub fn sequencer(host: &impl StorageV1) -> anyhow::Result<Option<PublicKey>> {
    if host.store_has(&SEQUENCER_KEY_PATH)?.is_some() {
        let bytes = host.store_read_all(&SEQUENCER_KEY_PATH)?;
        let Ok(tz1_b58) = String::from_utf8(bytes) else {
            return Ok(None);
        };
        let Ok(tz1) = PublicKey::from_b58check(&tz1_b58) else {
            return Ok(None);
        };
        Ok(Some(tz1))
    } else {
        Ok(None)
    }
}

/// Whether the DAL feature flag is set. `is_evm_node` is threaded in rather
/// than read from a host because the flag is read from the `/base` keyspace:
/// when run from the EVM node the DAL feature is always considered disabled.
pub fn enable_dal(base: &impl KeySpace, is_evm_node: bool) -> bool {
    base.contains(ENABLE_DAL_KEY) && !is_evm_node
}

pub fn enable_tezos_runtime(host: &impl StorageV1) -> bool {
    Some(ValueType::Value) == host.store_has(&ENABLE_TEZOS_RUNTIME).unwrap_or(None)
}

pub fn read_michelson_runtime_target_sunrise_level(
    host: &impl StorageV1,
) -> Option<U256> {
    read_u256_le(host, &MICHELSON_RUNTIME_TARGET_SUNRISE_LEVEL).ok()
}

pub fn store_michelson_runtime_sunrise_level(
    host: &mut (impl StorageV1 + KeySpaceLoader),
    level: U256,
) -> Result<(), Error> {
    let mut tez = load_tez_world_state_keyspace(host)?;
    let mut buf = [0u8; 32];
    level.to_little_endian(&mut buf);
    tez.set(MICHELSON_RUNTIME_SUNRISE_LEVEL_KEY, buf)
        .map_err(Error::from)
}

pub fn read_michelson_runtime_sunrise_level(
    host: &mut (impl StorageV1 + KeySpaceLoader),
) -> Option<U256> {
    let tez = load_tez_world_state_keyspace(host).ok()?;
    let bytes = tez.get(MICHELSON_RUNTIME_SUNRISE_LEVEL_KEY)?;
    Some(U256::from_little_endian(&bytes))
}

pub fn enable_michelson_gas_refund(host: &impl StorageV1) -> bool {
    Ok(Some(ValueType::Value)) == host.store_has(&ENABLE_MICHELSON_GAS_REFUND)
}

pub fn tweak_dal_activation(
    host: &mut impl StorageV1,
    activate_dal: bool,
) -> anyhow::Result<()> {
    if activate_dal {
        host.store_write(&ENABLE_DAL, &[], 0)?
    } else {
        host.store_delete(&ENABLE_DAL)?
    }
    Ok(())
}

pub fn store_dal_slots(host: &mut impl StorageV1, slots: &[u8]) -> anyhow::Result<()> {
    Ok(host.store_write_all(&DAL_SLOTS, slots)?)
}

/// Returns true if legacy DAL slot import signals are disabled.
/// When disabled, the kernel ignores `DalSlotImportSignals` external messages
/// and instead relies on `DalAttestedSlots` internal messages.
pub fn is_legacy_dal_signals_disabled(
    host: &mut (impl StorageV1 + KeySpaceLoader),
) -> anyhow::Result<bool> {
    let base = load_base_keyspace(host).map_err(Error::from)?;
    Ok(base.contains(DISABLE_LEGACY_DAL_SIGNALS_KEY))
}

pub fn dal_slots(base: &impl KeySpace) -> Option<Vec<u8>> {
    base.get(DAL_SLOTS_KEY)
}

/// Read the whitelist of authorized DAL publishers from storage.
/// Returns an empty vector if no whitelist is configured.
/// The whitelist is stored as an RLP-encoded list of binary-encoded public key hashes.
///
/// NOTE: An empty whitelist means NO publishers are authorized
/// The kernel will reject all DAL slots if the whitelist is empty.
pub fn read_dal_publishers_whitelist(
    host: &mut (impl StorageV1 + KeySpaceLoader),
) -> anyhow::Result<Vec<tezos_smart_rollup_encoding::public_key_hash::PublicKeyHash>> {
    let base = load_base_keyspace(host).map_err(Error::from)?;
    if let Some(rlp_bytes) = base.get(DAL_PUBLISHERS_WHITELIST_KEY) {
        let rlp = rlp::Rlp::new(&rlp_bytes);

        let mut whitelist = Vec::new();
        for item in rlp.iter() {
            let pkh_bytes = item.as_val::<Vec<u8>>()?;
            let (remaining, pkh) = PublicKeyHash::nom_read(&pkh_bytes).map_err(|e| {
                anyhow::anyhow!("Failed to decode public key hash: {:?}", e)
            })?;
            if !remaining.is_empty() {
                return Err(anyhow::anyhow!(
                    "Unexpected trailing bytes after public key hash"
                ));
            }
            whitelist.push(pkh);
        }
        Ok(whitelist)
    } else {
        Ok(Vec::new())
    }
}

pub fn remove_sequencer(host: &mut impl StorageV1) -> anyhow::Result<()> {
    host.store_delete(&SEQUENCER_KEY_PATH).map_err(Into::into)
}

pub fn store_sequencer(
    host: &mut impl StorageV1,
    public_key: &PublicKey,
) -> anyhow::Result<()> {
    let pk_b58 = PublicKey::to_b58check(public_key);
    let bytes = String::as_bytes(&pk_b58);
    host.store_write(&SEQUENCER_KEY_PATH, bytes, 0)
        .map_err(Into::into)
}

pub fn clear_events<Host>(host: &mut Host) -> anyhow::Result<()>
where
    Host: StorageV1 + KeySpaceLoader,
{
    let mut base = load_base_keyspace(host).map_err(Error::from)?;
    if base.contains(KEEP_EVENTS_KEY) {
        base.delete(KEEP_EVENTS_KEY);
        Ok(())
    } else {
        KeyspaceIndexableStorage::new(ROLLUP_EVENTS_PREFIX)
            .clear(&mut base)
            .map_err(Into::into)
    }
}

pub fn store_event(
    host: &mut (impl StorageV1 + KeySpaceLoader),
    event: &Event,
) -> anyhow::Result<()> {
    let mut base = load_base_keyspace(host).map_err(Error::from)?;
    KeyspaceIndexableStorage::new(ROLLUP_EVENTS_PREFIX)
        .push_value(&mut base, &event.rlp_bytes())
        .map_err(Into::into)
}

pub fn delayed_inbox_timeout(
    host: &mut (impl StorageV1 + KeySpaceLoader),
) -> anyhow::Result<u64> {
    // The default timeout is 12 hours
    let default_timeout = 43200;
    let base = load_base_keyspace(host).map_err(Error::from)?;
    match base.get(DELAYED_INBOX_TIMEOUT_KEY) {
        Some(bytes) => {
            let buffer: [u8; 8] = bytes.as_slice().try_into().map_err(|_| {
                Error::Storage(StorageError::InvalidLoadValue {
                    expected: 8,
                    actual: bytes.len(),
                })
            })?;
            let timeout = u64::from_le_bytes(buffer);
            log!(
                Debug,
                "Using delayed inbox timeout of {} seconds ({} hours)",
                timeout,
                timeout / 3600
            );
            Ok(timeout)
        }
        None => {
            log!(
                Debug,
                "Using default delayed inbox timeout of {} seconds ({} hours)",
                default_timeout,
                default_timeout / 3600
            );
            Ok(default_timeout)
        }
    }
}

pub fn delayed_inbox_min_levels(
    host: &mut (impl StorageV1 + KeySpaceLoader),
) -> anyhow::Result<u32> {
    let default_min_levels = 720;
    let base = load_base_keyspace(host).map_err(Error::from)?;
    match base.get(DELAYED_INBOX_MIN_LEVELS_KEY) {
        Some(bytes) => {
            let buffer: [u8; 4] = bytes.as_slice().try_into().map_err(|_| {
                Error::Storage(StorageError::InvalidLoadValue {
                    expected: 4,
                    actual: bytes.len(),
                })
            })?;
            let min_levels = u32::from_le_bytes(buffer);
            log!(Debug, "Using delayed inbox minimum levels: {}", min_levels);
            Ok(min_levels)
        }
        None => {
            log!(
                Debug,
                "Using default delayed inbox minimum levels: {}",
                default_min_levels
            );
            Ok(default_min_levels)
        }
    }
}

pub fn read_tracer_input<Host>(host: &mut Host) -> anyhow::Result<Option<TracerInput>>
where
    Host: StorageV1,
{
    if let Some(ValueType::Value) = host.store_has(&TRACER_INPUT).map_err(Error::from)? {
        let bytes = host
            .store_read_all(&TRACER_INPUT)
            .context("Cannot read tracer input")?;

        let tracer = if bytes[0] == CALL_TRACER_CONFIG_PREFIX {
            let call_tracer_input: CallTracerInput =
                FromRlpBytes::from_rlp_bytes(&bytes[1..])?;
            TracerInput::CallTracer(call_tracer_input)
        } else {
            let struct_logger_input: StructLoggerInput =
                FromRlpBytes::from_rlp_bytes(&bytes)?;
            TracerInput::StructLogger(struct_logger_input)
        };
        log!(Debug, "Tracer input found: {:?}", tracer);

        // Consume the input: it is a one-shot request for this run only.
        // Under the former `SafeStorage` model, `promote_trace`'s
        // move-replace of `/base/trace` destroyed `/base/trace/input` on
        // commit; the Option A model keeps the (kept-on-commit) `/base/trace`
        // subtree, so without this delete a committed traced block would leave
        // the input lingering and the next run could re-trace on stale input.
        // `/base/trace` is ephemeral IPC and not part of the state hash, so
        // clearing it here is not consensus-sensitive.
        host.store_delete(&TRACER_INPUT)
            .context("Cannot clear tracer input")?;

        Ok(Some(tracer))
    } else {
        Ok(None)
    }
}

pub fn is_enable_fa_bridge(base: &impl KeySpace) -> bool {
    // The flag is a presence marker stored as a plain value; `contains`
    // treats a (theoretical) value-with-subtree as present too, which cannot
    // occur for this leaf flag.
    base.contains(ENABLE_FA_BRIDGE_KEY)
}

pub fn max_blueprint_lookahead_in_seconds(base: &impl KeySpace) -> Option<i64> {
    let bytes = base.get(MAX_BLUEPRINT_LOOKAHEAD_IN_SECONDS_KEY)?;
    let arr: [u8; 8] = bytes.as_slice().try_into().ok()?;
    Some(i64::from_le_bytes(arr))
}

// Storage functions related to a chain configuration

pub fn read_chain_family(
    host: &mut (impl StorageV1 + KeySpaceLoader),
    chain_id: U256,
) -> anyhow::Result<ChainFamily> {
    // Per-chain config lives at the dynamic `/base` key
    // `/chain_configurations/<chain_id>/chain_family`; the resolved durable
    // path is unchanged from the former absolute
    // `/base/chain_configurations/<chain_id>/chain_family`.
    let key_bytes: Vec<u8> =
        format!("/chain_configurations/{chain_id}/chain_family").into_bytes();
    let key = Key::from_bytes(&key_bytes)
        .map_err(|e| anyhow::anyhow!("Invalid chain config key: {e:?}"))?;
    let base = load_base_keyspace(host).map_err(Error::from)?;
    let bytes = base.get(key).ok_or_else(|| {
        anyhow::anyhow!("Cannot read chain family for chain {chain_id}")
    })?;
    let chain_family = String::from_utf8(bytes)?;
    Ok(chain_family.into())
}

/// Smart Contract of the delayed bridge
///
/// This smart contract is used to submit transactions to the rollup
/// when in sequencer mode
pub fn read_delayed_transaction_bridge(base: &impl KeySpace) -> Option<ContractKt1Hash> {
    read_b58_kt1_key(base, DELAYED_BRIDGE_KEY)
}

#[cfg(test)]
mod tests {
    use tezos_evm_runtime::runtime::MockKernelHost;
    use tezos_smart_rollup_host::storage::StorageV1;
    use tezosx_journal::{CracId, TezosXJournal};

    #[test]
    fn update_burned_fees() {
        // Arrange
        let mut host = MockKernelHost::default();

        let fst = 17.into();
        let snd = 19.into();

        // Act
        let result_fst = super::update_burned_fees(&mut host, fst);
        let result_snd = super::update_burned_fees(&mut host, snd);

        // Assert
        assert!(result_fst.is_ok());
        assert!(result_snd.is_ok());

        let burned = super::read_burned_fees(&mut host);
        assert_eq!(fst + snd, burned);
    }

    #[test]
    fn http_trace_flag_default_off() {
        let host = MockKernelHost::default();
        assert!(!super::is_http_trace_enabled(&host));
    }

    #[test]
    fn http_trace_flag_on_once_written() {
        let mut host = MockKernelHost::default();
        host.store_write_all(&super::HTTP_TRACE_ENABLED, &[1u8])
            .unwrap();
        assert!(super::is_http_trace_enabled(&host));
    }

    #[test]
    fn maybe_store_http_traces_is_noop_when_disabled() {
        let mut host = MockKernelHost::default();
        let tx_hash = [7u8; 32];
        let journal = TezosXJournal::new(
            CracId::new(0, 0),
            tezos_crypto_rs::hash::OperationHash::default(),
        );
        super::maybe_store_http_traces_for_tx(&mut host, false, &tx_hash, &journal);
        let path = super::http_traces_path(&tx_hash).unwrap();
        assert!(matches!(host.store_has(&path), Ok(None)));
    }

    #[test]
    fn maybe_store_http_traces_is_noop_when_journal_empty() {
        // When the flag is on but the journal captured no HTTP exchange,
        // we write nothing — a missing key is equivalent to the empty list
        // on the reader side, and skipping avoids writing one RLP-encoded
        // empty list per non-CRAC transaction on every replayed block.
        let mut host = MockKernelHost::default();
        let tx_hash = [42u8; 32];
        let journal = TezosXJournal::new(
            CracId::new(0, 0),
            tezos_crypto_rs::hash::OperationHash::default(),
        );
        super::maybe_store_http_traces_for_tx(&mut host, true, &tx_hash, &journal);
        let path = super::http_traces_path(&tx_hash).unwrap();
        assert!(matches!(host.store_has(&path), Ok(None)));
    }

    #[test]
    fn maybe_store_http_traces_persists_rlp_when_journal_has_trace() {
        // Happy path: enabled, journal captured one HTTP exchange.
        // [maybe_store_http_traces_for_tx] writes an RLP-encoded
        // one-element list under [http_traces_path(tx_hash)], which is what
        // the EVM node expects to decode through [Simulation.decode_http_traces].
        let mut host = MockKernelHost::default();

        let mut journal = TezosXJournal::new(
            CracId::new(0, 0),
            tezos_crypto_rs::hash::OperationHash::default(),
        );
        let request = http::Request::builder()
            .method("GET")
            .uri("http://tezos/KT1abc/default")
            .header("X-Tezos-Sender", "KT1sender")
            .body(b"hello".to_vec())
            .unwrap();
        journal.record_request(&request);
        let response = http::Response::builder()
            .status(200)
            .header("X-Tezos-Gas-Consumed", "42")
            .body(b"world".to_vec())
            .unwrap();
        journal.record_response(response);
        assert_eq!(journal.http_traces().len(), 1);

        let tx_hash = [0xABu8; 32];
        super::maybe_store_http_traces_for_tx(&mut host, true, &tx_hash, &journal);

        let path = super::http_traces_path(&tx_hash).unwrap();
        let bytes = host.store_read_all(&path).unwrap();
        // Non-empty: the empty-list RLP encoding is a single 0xc0 byte.
        assert!(
            bytes.len() > 1,
            "expected a non-trivial RLP payload, got {bytes:?}"
        );

        // Decoding the payload as an RLP list of [HttpTrace] yields the one
        // exchange we recorded.
        let rlp = rlp::Rlp::new(&bytes);
        assert!(rlp.is_list());
        let decoded: Vec<tezosx_journal::HttpTrace> = rlp.as_list().unwrap();
        assert_eq!(decoded.len(), 1);
        assert_eq!(decoded[0].method, "GET");
        assert_eq!(decoded[0].url, "http://tezos/KT1abc/default");
        assert_eq!(decoded[0].response_status, 200);
        assert_eq!(decoded[0].response_body, b"world".to_vec());
    }

    #[test]
    fn maybe_store_http_traces_preserves_order_on_multi_trace_journal() {
        // A realistic CRAC-heavy transaction performs several sequential
        // HTTP calls in the same journal. Exercise the
        // [RlpStream::new_list(traces.len())] path with two top-level
        // exchanges and confirm the persisted list round-trips through RLP
        // while preserving the order in which the journal recorded them
        // (first call first).
        let mut host = MockKernelHost::default();

        let mut journal = TezosXJournal::new(
            CracId::new(0, 0),
            tezos_crypto_rs::hash::OperationHash::default(),
        );

        // First exchange: GET /first.
        let req1 = http::Request::builder()
            .method("GET")
            .uri("http://tezos/KT1abc/first")
            .body(b"".to_vec())
            .unwrap();
        journal.record_request(&req1);
        let resp1 = http::Response::builder()
            .status(200)
            .body(b"r1".to_vec())
            .unwrap();
        journal.record_response(resp1);

        // Second exchange: POST /second.
        let req2 = http::Request::builder()
            .method("POST")
            .uri("http://tezos/KT1abc/second")
            .body(b"payload".to_vec())
            .unwrap();
        journal.record_request(&req2);
        let resp2 = http::Response::builder()
            .status(204)
            .body(b"r2".to_vec())
            .unwrap();
        journal.record_response(resp2);

        assert_eq!(journal.http_traces().len(), 2);

        let tx_hash = [0xCDu8; 32];
        super::maybe_store_http_traces_for_tx(&mut host, true, &tx_hash, &journal);

        let path = super::http_traces_path(&tx_hash).unwrap();
        let bytes = host.store_read_all(&path).unwrap();
        let rlp = rlp::Rlp::new(&bytes);
        let decoded: Vec<tezosx_journal::HttpTrace> = rlp.as_list().unwrap();

        assert_eq!(decoded.len(), 2);
        assert_eq!(decoded[0].method, "GET");
        assert_eq!(decoded[0].url, "http://tezos/KT1abc/first");
        assert_eq!(decoded[0].response_status, 200);
        assert_eq!(decoded[0].response_body, b"r1".to_vec());
        assert_eq!(decoded[1].method, "POST");
        assert_eq!(decoded[1].url, "http://tezos/KT1abc/second");
        assert_eq!(decoded[1].response_status, 204);
        assert_eq!(decoded[1].request_body, b"payload".to_vec());
        assert_eq!(decoded[1].response_body, b"r2".to_vec());
    }
}
