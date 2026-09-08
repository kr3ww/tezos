// SPDX-FileCopyrightText: 2023 Nomadic Labs <contact@nomadic-labs.com>
// SPDX-FileCopyrightText: 2023-2025 Functori <contact@functori.com>
// SPDX-FileCopyrightText: 2023 Marigold <contact@marigold.dev>
// SPDX-FileCopyrightText: 2024 Trilitech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

use crate::block_in_progress::BlockInProgress;
use crate::event::Event;
use crate::simulation::SimulationResult;
use crate::tick_model::constants::MAXIMUM_GAS_LIMIT;
use anyhow::Context;
use evm_inspectors::call_tracer::CallTracerInput;
use evm_inspectors::struct_logger::StructLoggerInput;
use evm_inspectors::TracerInput;
use evm_inspectors::CALL_TRACER_CONFIG_PREFIX;
use num_derive::{FromPrimitive, ToPrimitive};
use num_traits::{FromPrimitive, ToPrimitive};
use tezos_crypto_rs::hash::ChainId;
use tezos_crypto_rs::hash::ContractKt1Hash;
use tezos_data_encoding::nom::NomReader;
use tezos_evm_logging::{log, Level::*};
use tezos_indexable_storage::KeyspaceIndexableStorage;
use tezos_smart_rollup::host::RuntimeError;
use tezos_smart_rollup_encoding::public_key::PublicKey;
use tezos_smart_rollup_encoding::public_key_hash::PublicKeyHash;
use tezos_smart_rollup_encoding::timestamp::Timestamp;
use tezos_smart_rollup_host::path::*;
use tezos_smart_rollup_keyspace::extensions::{
    KeySpaceExtBin, KeySpaceExtNum, KeySpaceExtRlp,
};
use tezos_smart_rollup_keyspace::{Key, KeySpace};
use tezos_storage::get_b58_kt1;

use crate::error::Error;
use rlp::{Decodable, Encodable};
use tezos_ethereum::keyspace::KeySpaceExtU256;
use tezos_ethereum::rlp_helpers::{FromRlpBytes, VersionedEncoding};
use tezos_ethereum::transaction::TransactionHash;

use primitive_types::{H160, U256};

#[derive(
    FromPrimitive, ToPrimitive, Copy, Debug, Clone, PartialEq, Eq, PartialOrd, Ord,
)]
#[repr(u64)]
pub enum StorageVersion {
    // V47 is the lowest storage version any live network holds. Keep the
    // variant (its migration body is cleared) so `read_storage_version` can map
    // the on-chain `47` and step to V48; otherwise `FromPrimitive::from_u64`
    // fails with `InvalidConversion` and migration aborts. Pre-V47 variants are
    // dropped as no live network is below V47. Don't remove until all are >= V48.
    V47 = 47,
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
    V61,
    V62,
    V63,
    V64,
    V65,
    V66,
    V67,
    V68,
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

pub const STORAGE_VERSION: StorageVersion = StorageVersion::V68;

pub const PRIVATE_FLAG_KEY: Key = Key::from_static(b"/remove_whitelist");

// Legacy storage version path, outside the `/base` keyspace. Only read once,
// by `init_storage_versioning` at stage zero, which promotes the recorded
// value into `/base` and clears this path.
pub const LEGACY_STORAGE_VERSION_PATH: RefPath =
    RefPath::assert_from(b"/evm/storage_version");

// Key to the storage version, inside the `/base` keyspace. Resolves to the
// durable path `/base/storage_version`.
pub(crate) const STORAGE_VERSION_KEY: Key = Key::from_static(b"/storage_version");

// Key to the kernel version, inside the `/base` keyspace. Resolves to the
// durable path `/base/kernel_version`.
const KERNEL_VERSION_KEY: Key = Key::from_static(b"/kernel_version");

// Key to the admin, inside the `/base` keyspace. Resolves to the durable path
// `/base/admin`. Both the reveal-storage bootstrap writer and the readers go
// through the `/base` keyspace.
pub(crate) const ADMIN_KEY: Key = Key::from_static(b"/admin");
// The sequencer-governance contract is written by the installer at its
// absolute path; the kernel reads it through the `/evm/world_state` keyspace
// at this relative key.
const SEQUENCER_GOVERNANCE_KEY: Key = Key::from_static(b"/sequencer_governance");
const KERNEL_GOVERNANCE_KEY: Key = Key::from_static(b"/kernel_governance");
const KERNEL_SECURITY_GOVERNANCE_KEY: Key =
    Key::from_static(b"/kernel_security_governance");
const DELAYED_BRIDGE_KEY: Key = Key::from_static(b"/delayed_bridge");

const MAXIMUM_ALLOWED_TICKS_KEY: Key = Key::from_static(b"/maximum_allowed_ticks");

const STAGE_ONE_WITNESS_KEY: Key = Key::from_static(b"/stage_one_witness");

// The per-transaction gas ceiling is read and written through the
// `/evm/world_state` keyspace at this relative key.
const MAXIMUM_GAS_PER_TRANSACTION_KEY: Key =
    Key::from_static(b"/maximum_gas_per_transaction");

// Key of the block in progress, inside the `/evm/world_state` keyspace, kept
// between reboots. Resolves to `/evm/world_state/blocks/in_progress`.
const BLOCK_IN_PROGRESS_KEY: Key = Key::from_static(b"/blocks/in_progress");

/// Relative key of the rollup events index inside the `/base` keyspace. It
/// resolves to the absolute durable path `/base/rollup_events`, where the
/// push-only counter (`length`) and indexed values are stored.
const EVENTS_KEY: Key = Key::from_static(b"/rollup_events");

// The EVM chain id is read and written through the `/evm/world_state`
// keyspace at this relative key.
const EVM_CHAIN_ID_KEY: Key = Key::from_static(b"/chain_id");

// The Michelson runtime's chain id is read and written through the
// `/tez/world_state` keyspace at this relative key.
const MICHELSON_RUNTIME_CHAIN_ID_KEY: Key = Key::from_static(b"/chain_id");

// The absolute form remains for its writers (migrations and tests write the
// flag through the raw host); the reader goes through the `/base` keyspace.
#[cfg(test)]
pub const ENABLE_TEZOS_RUNTIME: RefPath =
    RefPath::assert_from(b"/base/feature_flags/enable_tezos_runtime");
const ENABLE_TEZOS_RUNTIME_KEY: Key =
    Key::from_static(b"/feature_flags/enable_tezos_runtime");

// Target EVM block number for the Michelson runtime sunrise. Written by the
// installer when scheduling a future activation; the kernel reads it through
// the `/tez/world_state` keyspace at this relative key.
const MICHELSON_RUNTIME_TARGET_SUNRISE_LEVEL_KEY: Key =
    Key::from_static(b"/michelson_runtime/target_sunrise_level");

// EVM block number where the Michelson runtime first started producing
// Tezos blocks. Written once by the kernel at the sunrise block, through
// the `/tez/world_state` keyspace at this relative key.
const MICHELSON_RUNTIME_SUNRISE_LEVEL_KEY: Key =
    Key::from_static(b"/michelson_runtime/sunrise_level");

// Key to the Michelson gas-refund feature flag, inside the `/base` keyspace.
// Written by the installer/node; the reader goes through the `/base` keyspace.
// Resolves to `/base/feature_flags/enable_michelson_gas_refund`.
const ENABLE_MICHELSON_GAS_REFUND_KEY: Key =
    Key::from_static(b"/feature_flags/enable_michelson_gas_refund");

// Debug Features
const ENABLE_DEBUG_PRECOMPILES_KEY: Key =
    Key::from_static(b"/debug_features_flags/enable_debug_precompiles");
// EOF Debug Features

// The minimum base fee per gas is read and written through the
// `/evm/world_state` keyspace at this relative key.
const MINIMUM_BASE_FEE_PER_GAS_KEY: Key =
    Key::from_static(b"/fees/minimum_base_fee_per_gas");
// The Michelson-to-EVM gas multiplier is read and written through the
// `/evm/world_state` keyspace at this relative key.
const MICHELSON_TO_EVM_GAS_MULTIPLIER_KEY: Key =
    Key::from_static(b"/fees/michelson_to_evm_gas_multiplier");
// The data-availability fee is read and written through the
// `/evm/world_state` keyspace at this relative key.
const DA_FEE_KEY: Key = Key::from_static(b"/fees/da_fee_per_byte");
// The gas-price backlog and the timestamp of its last update are read and
// written through the `/evm/world_state` keyspace at these relative keys.
const BACKLOG_KEY: Key = Key::from_static(b"/fees/backlog");
const BACKLOG_TIMESTAMP_KEY: Key = Key::from_static(b"/fees/last_timestamp");

/// The sequencer pool is the designated account that the data-availability fees are sent to.
///
/// This may be updated by the governance mechanism over time. If it is not set, the data-availability
/// fees are instead burned.
// The sequencer pool address is read and written through the
// `/evm/world_state` keyspace at this relative key.
const SEQUENCER_POOL_KEY: Key = Key::from_static(b"/sequencer_pool_address");

/// Key to the last L1 level seen, inside the `/base` keyspace. Resolves to
/// the durable path `/base/l1_level`.
const L1_LEVEL_KEY: Key = Key::from_static(b"/l1_level");

// The burned fees accumulator is read and written through the
// `/evm/world_state` keyspace at this relative key.
const BURNED_FEES_KEY: Key = Key::from_static(b"/fees/burned");

/// Key to the last info per level timestamp seen, inside the `/base`
/// keyspace. Resolves to the durable path `/base/info_per_level/timestamp`.
const INFO_PER_LEVEL_TIMESTAMP_KEY: Key = Key::from_static(b"/info_per_level/timestamp");

// Key to the simulation result, inside the `/base` keyspace. Resolves to the
// durable path `/base/evm_simulation_result`.
const SIMULATION_RESULT_KEY: Key = Key::from_static(b"/evm_simulation_result");
// Key to the aggregate simulation HTTP traces, inside the `/base` keyspace.
// Resolves to the durable path `/base/simulation_http_traces`.
const SIMULATION_HTTP_TRACES_KEY: Key = Key::from_static(b"/simulation_http_traces");

/// Flag path enabling per-transaction HTTP trace capture during block
/// replay. The `__` prefix follows the existing convention for node-driven
/// control keys, like `/base/__evm_node`, `/base/__simulation/...` and
/// `/base/__delayed_input`: the node writes the key via `alter_evm_state`
/// just before the replay, and each entry point (`block::produce`, the
/// single-transaction run, the simulations) reads it once and threads the
/// resulting boolean down to the apply sites. The flag therefore has no
/// lifetime beyond a single replay. Resolves to the durable path
/// `/base/__http_trace_enabled`.
const HTTP_TRACE_ENABLED_KEY: Key = Key::from_static(b"/__http_trace_enabled");

/// Root of the per-transaction HTTP traces inside the `/base` keyspace;
/// resolves to `/base/__http_trace/traces`. Only the dedicated per-tx replay
/// driven by [`HTTP_TRACE_ENABLED_KEY`] writes it.
const HTTP_TRACES_ROOT: Key = Key::from_static(b"/__http_trace/traces");

// Key to the number of seconds until delayed txs are timed out, inside the
// `/base` keyspace. Resolves to the durable path `/base/delayed_inbox_timeout`.
const DELAYED_INBOX_TIMEOUT_KEY: Key = Key::from_static(b"/delayed_inbox_timeout");

// Key to the number of l1 levels that need to pass for a delayed tx to be
// timed out, inside the `/base` keyspace. Resolves to the durable path
// `/base/delayed_inbox_min_levels`.
const DELAYED_INBOX_MIN_LEVELS_KEY: Key = Key::from_static(b"/delayed_inbox_min_levels");

// Path to the tz1 administrating the sequencer. If there is nothing
// at this path, the kernel is in proxy mode.
use revm_etherlink::storage::world_state_handler::SEQUENCER_KEY;

// Key to the one-shot "keep rollup events" flag, inside the `/base` keyspace.
// Written by the installer/node; the reader goes through the `/base` keyspace.
// Resolves to the durable path `/base/keep_rollup_events`.
const KEEP_EVENTS_KEY: Key = Key::from_static(b"/keep_rollup_events");

// Key to the DAL feature flag, inside the `/base` keyspace. If there is
// nothing at this key, DAL is not used. Both reader (`enable_dal`) and writer
// (`tweak_dal_activation`, migration only) go through the keyspace; the key
// resolves to the durable path `/base/feature_flags/enable_dal`.
const ENABLE_DAL_KEY: Key = Key::from_static(b"/feature_flags/enable_dal");

// Key to the flag that disables legacy DAL slot import signals.
// If there is something at this key, the kernel ignores DalSlotImportSignals
// external messages and instead relies on DalAttestedSlots internal messages
// from the protocol.
const DISABLE_LEGACY_DAL_SIGNALS_KEY: Key =
    Key::from_static(b"/feature_flags/disable_legacy_dal_signals");

// Key to the DAL slot indices to use, inside the `/base` keyspace. Both
// reader (`dal_slots`) and writer (`store_dal_slots`, migration only) go
// through the keyspace; the key resolves to the durable path `/base/dal_slots`.
const DAL_SLOTS_KEY: Key = Key::from_static(b"/dal_slots");

// Key to the whitelist of authorized DAL publishers (public key hashes).
// These are the keys authorized to publish DAL slots that the kernel will accept.
// NOTE: Empty whitelist means reject all publishers (therefore all slots).
const DAL_PUBLISHERS_WHITELIST_KEY: Key = Key::from_static(b"/dal_publishers_whitelist");

// Key to the tracer input, inside the `/base` keyspace. Written by the
// sequencer/node. Resolves to the durable path `/base/trace/input`.
const TRACER_INPUT_KEY: Key = Key::from_static(b"/trace/input");

#[cfg(test)]
pub const ENABLE_FA_BRIDGE: RefPath =
    RefPath::assert_from(b"/base/feature_flags/enable_fa_bridge");

const ENABLE_FA_BRIDGE_KEY: Key = Key::from_static(b"/feature_flags/enable_fa_bridge");

const MAX_BLUEPRINT_LOOKAHEAD_IN_SECONDS_KEY: Key =
    Key::from_static(b"/max_blueprint_lookahead_in_seconds");

pub fn store_simulation_result<T>(
    base: &mut impl KeySpace,
    result: SimulationResult<T, String>,
) -> Result<(), anyhow::Error>
where
    T: Decodable + Encodable,
{
    let encoded = result.to_bytes();
    base.set(&SIMULATION_RESULT_KEY, encoded)
        .context("Failed to write the simulation result.")
}

pub fn store_simulation_http_traces(
    base: &mut impl KeySpace,
    traces: &[tezosx_journal::HttpTrace],
) -> Result<(), anyhow::Error> {
    let mut stream = rlp::RlpStream::new_list(traces.len());
    for trace in traces {
        stream.append(trace);
    }
    let encoded = stream.out();
    base.set(&SIMULATION_HTTP_TRACES_KEY, encoded)
        .context("Failed to write the simulation HTTP traces.")
}

/// Returns whether per-transaction HTTP trace capture is enabled for the
/// current kernel run. Called once per entry point, at the top of
/// `block::produce` and of `sub_block::handle_run_transaction`, so the
/// lookup is a single host call per replay and the result is passed down
/// through the apply chain as a plain boolean. A missing key (the common
/// case) returns `false`.
pub fn is_http_trace_enabled(base: &impl KeySpace) -> bool {
    base.contains(&HTTP_TRACE_ENABLED_KEY)
}

/// Returns the key of the HTTP traces of the transaction `tx_hash`, inside
/// the `/base` keyspace.
fn http_traces_key(tx_hash: &TransactionHash) -> Result<Key, Error> {
    HTTP_TRACES_ROOT
        .concat(format!("/{}", hex::encode(tx_hash)))
        .map_err(Error::from)
}

/// Store the HTTP traces collected for a single transaction during a replay
/// driven by the `http_trace*` RPCs. The traces are RLP-encoded as a list,
/// using the same shape as [`store_simulation_http_traces`] so both outputs
/// share the EVM-node-side decoder.
pub fn store_http_traces_for_tx(
    base: &mut impl KeySpace,
    tx_hash: &TransactionHash,
    traces: &[tezosx_journal::HttpTrace],
) -> Result<(), anyhow::Error> {
    let key = http_traces_key(tx_hash)?;
    let mut stream = rlp::RlpStream::new_list(traces.len());
    for trace in traces {
        stream.append(trace);
    }
    let encoded = stream.out();
    base.set(&key, encoded)
        .context("Failed to write the per-transaction HTTP traces.")
}

/// When `enabled` is set and the journal captured at least one HTTP
/// exchange, persist the traces for `tx_hash`. `enabled` comes from a
/// single read of [`HTTP_TRACE_ENABLED_KEY`] done once per block (see
/// `block::produce`), so the apply sites do not re-read the flag per
/// transaction.
///
/// Transactions that performed no cross-runtime HTTP call write nothing
/// — the EVM node side treats a missing key as the empty list, so there
/// is no observable difference and we avoid filling the trace subtree
/// with empty-list entries on blocks where only a minority of
/// transactions perform CRACs. Failures are logged but never
/// propagated, so instrumentation cannot break the replay itself.
pub fn maybe_store_http_traces_for_tx(
    base: &mut impl KeySpace,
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
    if let Err(err) = store_http_traces_for_tx(base, tx_hash, traces) {
        log!(
            Error,
            "Failed to store HTTP traces for tx {}: {:?}",
            hex::encode(tx_hash),
            err
        );
    }
}

/// Root of the chunked transactions inside the `/base` keyspace; resolves to
/// `/base/chunked_transactions`. Each transaction being reassembled has a
/// subtree named by its hash: the announced `/num_chunks` and
/// `/chunk_hashes`, and one key per chunk received.
const CHUNKED_TRANSACTIONS_KEY: Key = Key::from_static(b"/chunked_transactions");
const CHUNKED_TRANSACTION_NUM_CHUNKS: Key = Key::from_static(b"/num_chunks");
const CHUNKED_HASHES: Key = Key::from_static(b"/chunk_hashes");

/// Key of the subtree of the chunked transaction `tx_hash`.
pub fn chunked_transaction_key(tx_hash: &TransactionHash) -> Result<Key, Error> {
    CHUNKED_TRANSACTIONS_KEY
        .concat(format!("/{}", hex::encode(tx_hash)))
        .map_err(Error::from)
}

fn chunked_transaction_num_chunks_key(
    chunked_transaction_key: &Key,
) -> Result<Key, Error> {
    chunked_transaction_key
        .concat(&CHUNKED_TRANSACTION_NUM_CHUNKS)
        .map_err(Error::from)
}

fn chunked_hashes_transaction_key(chunked_transaction_key: &Key) -> Result<Key, Error> {
    chunked_transaction_key
        .concat(&CHUNKED_HASHES)
        .map_err(Error::from)
}

/// Whether `hash` is one of the chunk hashes announced for the chunked
/// transaction at `chunked_transaction_key`. `false` when none was announced.
pub fn chunked_transaction_hash_exists(
    base: &impl KeySpace,
    chunked_transaction_key: &Key,
    hash: &TransactionHash,
) -> Result<bool, Error> {
    let Some(value) = base.get(&chunked_hashes_transaction_key(chunked_transaction_key)?)
    else {
        return Ok(false);
    };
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

/// Key of chunk `i` of the chunked transaction at `chunked_transaction_key`.
pub fn transaction_chunk_key(
    chunked_transaction_key: &Key,
    i: u16,
) -> Result<Key, Error> {
    chunked_transaction_key
        .concat(format!("/{i}"))
        .map_err(Error::from)
}

fn is_transaction_complete(
    base: &impl KeySpace,
    chunked_transaction_key: &Key,
    num_chunks: u16,
) -> Result<bool, Error> {
    for i in 0..num_chunks {
        if !base.contains(&transaction_chunk_key(chunked_transaction_key, i)?) {
            return Ok(false);
        }
    }
    Ok(true)
}

fn chunked_transaction_num_chunks_by_key(
    base: &impl KeySpace,
    chunked_transaction_key: &Key,
) -> Result<Option<u16>, Error> {
    Ok(base.get_le(&chunked_transaction_num_chunks_key(
        chunked_transaction_key,
    )?))
}

/// Returns the number of chunks announced for the chunked transaction
/// `tx_hash`, `None` when it was never announced.
pub fn chunked_transaction_num_chunks(
    base: &impl KeySpace,
    tx_hash: &TransactionHash,
) -> Result<Option<u16>, Error> {
    chunked_transaction_num_chunks_by_key(base, &chunked_transaction_key(tx_hash)?)
}

/// Stores `data` as the chunk at `transaction_chunk_key`, unless one is
/// already there: a chunk received twice keeps its first content.
fn store_transaction_chunk_data(
    base: &mut impl KeySpace,
    transaction_chunk_key: &Key,
    data: Vec<u8>,
) -> Result<(), Error> {
    if !base.contains(transaction_chunk_key) {
        base.set(transaction_chunk_key, data)?;
    }
    Ok(())
}

/// Returns the chunk at `transaction_chunk_key`, `None` when it was not
/// received.
pub fn read_transaction_chunk_data(
    base: &impl KeySpace,
    transaction_chunk_key: &Key,
) -> Option<Vec<u8>> {
    base.get(transaction_chunk_key)
}

fn get_full_transaction(
    base: &impl KeySpace,
    chunked_transaction_key: &Key,
    num_chunks: u16,
) -> Result<Vec<u8>, Error> {
    let mut buffer = Vec::new();
    for i in 0..num_chunks {
        let mut data = read_transaction_chunk_data(
            base,
            &transaction_chunk_key(chunked_transaction_key, i)?,
        )
        .ok_or_else(|| {
            Error::Internal(format!("chunk {i} of a complete transaction is missing"))
        })?;
        buffer.append(&mut data);
    }
    Ok(buffer)
}

/// Drops the chunked transaction `tx_hash`, chunks and announcement alike.
/// Nothing to drop is not an error.
pub fn remove_chunked_transaction(
    base: &mut impl KeySpace,
    tx_hash: &TransactionHash,
) -> Result<(), Error> {
    let chunked_transaction_key = chunked_transaction_key(tx_hash)?;
    let Some(nb_chunks) =
        chunked_transaction_num_chunks_by_key(base, &chunked_transaction_key)?
    else {
        return Ok(());
    };
    for i in 0..nb_chunks {
        base.delete(&transaction_chunk_key(&chunked_transaction_key, i)?);
    }
    base.delete(&chunked_transaction_num_chunks_key(
        &chunked_transaction_key,
    )?);
    base.delete(&chunked_hashes_transaction_key(&chunked_transaction_key)?);
    Ok(())
}

/// Stores chunk `i` of the chunked transaction `tx_hash`, announced with
/// `num_chunks` chunks. Returns the reassembled transaction, and drops its
/// chunks, when `data` was the last missing one.
pub fn store_transaction_chunk(
    base: &mut impl KeySpace,
    tx_hash: &TransactionHash,
    num_chunks: u16,
    i: u16,
    data: Vec<u8>,
) -> Result<Option<Vec<u8>>, Error> {
    let chunked_transaction_key = chunked_transaction_key(tx_hash)?;

    // Store the new transaction chunk.
    let transaction_chunk_key = transaction_chunk_key(&chunked_transaction_key, i)?;
    store_transaction_chunk_data(base, &transaction_chunk_key, data)?;

    // If the chunk was the last one, we gather all the chunks and remove the
    // sub elements.
    if is_transaction_complete(base, &chunked_transaction_key, num_chunks)? {
        let data = get_full_transaction(base, &chunked_transaction_key, num_chunks)?;
        remove_chunked_transaction(base, tx_hash)?;
        Ok(Some(data))
    } else {
        Ok(None)
    }
}

/// Announces the chunked transaction `tx_hash`: `num_chunks` chunks whose
/// hashes are `chunk_hashes`. A transaction already announced keeps its
/// first announcement.
pub fn create_chunked_transaction(
    base: &mut impl KeySpace,
    tx_hash: &TransactionHash,
    num_chunks: u16,
    chunk_hashes: Vec<TransactionHash>,
) -> Result<(), Error> {
    let chunked_transaction_key = chunked_transaction_key(tx_hash)?;

    // A new chunked transaction creates the `../<tx_hash>/num_chunks`, if there
    // is at least one key, it was already created.
    if chunked_transaction_num_chunks_by_key(base, &chunked_transaction_key)?.unwrap_or(0)
        > 0
    {
        log!(
            Info,
            "The chunked transaction {} already exist, ignoring the message.\n",
            hex::encode(tx_hash)
        );
        return Ok(());
    }

    base.store_le(
        &chunked_transaction_num_chunks_key(&chunked_transaction_key)?,
        num_chunks,
    )?;

    let mut rlp = rlp::RlpStream::new_list(chunk_hashes.len());
    for chunk_hash in chunk_hashes.iter() {
        rlp.append(&chunk_hash.as_slice());
    }
    base.set(
        &chunked_hashes_transaction_key(&chunked_transaction_key)?,
        rlp.out(),
    )?;
    Ok(())
}

pub fn store_evm_chain_id(
    evm_world_state: &mut impl KeySpace,
    evm_chain_id: U256,
) -> Result<(), Error> {
    evm_world_state
        .store_u256_le(&EVM_CHAIN_ID_KEY, evm_chain_id)
        .map_err(Error::from)
}

pub fn read_evm_chain_id(evm_world_state: &impl KeySpace) -> Option<U256> {
    evm_world_state.get_u256_le(&EVM_CHAIN_ID_KEY)
}

pub fn store_michelson_runtime_chain_id(
    tez_world_state: &mut impl KeySpace,
    chain_id: &ChainId,
) -> Result<(), Error> {
    tez_world_state
        .store_bin(&MICHELSON_RUNTIME_CHAIN_ID_KEY, chain_id)
        .map_err(Error::from)
}

pub fn read_michelson_runtime_chain_id(
    tez_world_state: &impl KeySpace,
) -> Result<Option<ChainId>, Error> {
    tez_world_state
        .read_nom(&MICHELSON_RUNTIME_CHAIN_ID_KEY)
        .map_err(Error::from)
}

pub fn read_minimum_base_fee_per_gas(evm_world_state: &impl KeySpace) -> Option<U256> {
    evm_world_state.get_u256_le(&MINIMUM_BASE_FEE_PER_GAS_KEY)
}

pub fn read_backlog(evm_world_state: &impl KeySpace) -> Option<u64> {
    evm_world_state.get_le(&BACKLOG_KEY)
}

pub fn store_backlog(
    evm_world_state: &mut impl KeySpace,
    value: u64,
) -> Result<(), Error> {
    evm_world_state
        .store_le(&BACKLOG_KEY, value)
        .map_err(Error::from)
}

pub fn read_backlog_timestamp(evm_world_state: &impl KeySpace) -> Option<u64> {
    evm_world_state.get_le(&BACKLOG_TIMESTAMP_KEY)
}

pub fn store_backlog_timestamp(
    evm_world_state: &mut impl KeySpace,
    value: u64,
) -> Result<(), Error> {
    evm_world_state
        .store_le(&BACKLOG_TIMESTAMP_KEY, value)
        .map_err(Error::from)
}

pub fn store_minimum_base_fee_per_gas(
    evm_world_state: &mut impl KeySpace,
    price: U256,
) -> Result<(), Error> {
    evm_world_state
        .store_u256_le(&MINIMUM_BASE_FEE_PER_GAS_KEY, price)
        .map_err(Error::from)
}

pub fn read_michelson_to_evm_gas_multiplier(
    evm_world_state: &impl KeySpace,
) -> Option<u64> {
    evm_world_state.get_le(&MICHELSON_TO_EVM_GAS_MULTIPLIER_KEY)
}

pub fn store_michelson_to_evm_gas_multiplier(
    evm_world_state: &mut impl KeySpace,
    value: u64,
) -> Result<(), Error> {
    evm_world_state
        .store_le(&MICHELSON_TO_EVM_GAS_MULTIPLIER_KEY, value)
        .map_err(Error::from)
}

pub fn store_da_fee(
    evm_world_state: &mut impl KeySpace,
    base_fee_per_gas: U256,
) -> Result<(), Error> {
    evm_world_state
        .store_u256_le(&DA_FEE_KEY, base_fee_per_gas)
        .map_err(Error::from)
}

pub fn read_da_fee(evm_world_state: &impl KeySpace) -> Option<U256> {
    evm_world_state.get_u256_le(&DA_FEE_KEY)
}

pub fn update_burned_fees(
    evm_world_state: &mut impl KeySpace,
    burned_fee: U256,
) -> Result<(), Error> {
    let current = evm_world_state.get_u256_le_or(&BURNED_FEES_KEY, U256::zero());
    let new = current.saturating_add(burned_fee);
    evm_world_state
        .store_u256_le(&BURNED_FEES_KEY, new)
        .map_err(Error::from)
}

#[cfg(test)]
pub fn read_burned_fees(evm_world_state: &impl KeySpace) -> U256 {
    evm_world_state.get_u256_le_or(&BURNED_FEES_KEY, U256::zero())
}

pub fn read_sequencer_pool_address(evm_world_state: &impl KeySpace) -> Option<H160> {
    let Some(bytes) = evm_world_state
        .get_prefix_exact::<{ std::mem::size_of::<H160>() }>(&SEQUENCER_POOL_KEY)
    else {
        log!(Debug, "No sequencer pool address set");
        return None;
    };
    Some(bytes.into())
}

pub fn store_sequencer_pool_address(
    evm_world_state: &mut impl KeySpace,
    address: H160,
) -> Result<(), Error> {
    let bytes = address.to_fixed_bytes();
    evm_world_state.write(&SEQUENCER_POOL_KEY, 0, bytes)?;
    Ok(())
}

/// The error a missing key reads as, for the integer accessors that require
/// one to be present.
fn path_not_found() -> tezos_storage::error::Error {
    tezos_storage::error::Error::Runtime(RuntimeError::PathNotFound)
}

#[allow(dead_code)]
pub fn read_l1_level(base: &impl KeySpace) -> Result<u32, Error> {
    base.get_le(&L1_LEVEL_KEY)
        .ok_or_else(|| path_not_found().into())
}

pub fn store_l1_level(base: &mut impl KeySpace, level: u32) -> Result<(), Error> {
    base.store_le(&L1_LEVEL_KEY, level)?;
    Ok(())
}

pub fn store_last_info_per_level_timestamp(
    base: &mut impl KeySpace,
    timestamp: Timestamp,
) -> Result<(), Error> {
    base.store_le(&INFO_PER_LEVEL_TIMESTAMP_KEY, timestamp.i64())?;
    Ok(())
}

pub fn read_last_info_per_level_timestamp(
    base: &impl KeySpace,
) -> Result<Timestamp, Error> {
    let timestamp: i64 = base
        .get_le(&INFO_PER_LEVEL_TIMESTAMP_KEY)
        .ok_or_else(path_not_found)?;
    Ok(timestamp.into())
}

pub fn read_admin(base: &impl KeySpace) -> Option<ContractKt1Hash> {
    get_b58_kt1(base, &ADMIN_KEY)
}

pub fn read_sequencer_governance(
    evm_world_state: &impl KeySpace,
) -> Option<ContractKt1Hash> {
    get_b58_kt1(evm_world_state, &SEQUENCER_GOVERNANCE_KEY)
}

pub fn read_kernel_governance(base: &impl KeySpace) -> Option<ContractKt1Hash> {
    get_b58_kt1(base, &KERNEL_GOVERNANCE_KEY)
}

pub fn read_kernel_security_governance(base: &impl KeySpace) -> Option<ContractKt1Hash> {
    get_b58_kt1(base, &KERNEL_SECURITY_GOVERNANCE_KEY)
}

pub fn read_maximum_allowed_ticks(base: &impl KeySpace) -> Option<u64> {
    base.get_le(&MAXIMUM_ALLOWED_TICKS_KEY)
}

pub fn enter_stage_one(base: &mut impl KeySpace) -> Result<(), Error> {
    base.set(&STAGE_ONE_WITNESS_KEY, b"").map_err(Error::from)
}

pub fn leave_stage_one(base: &mut impl KeySpace) -> Result<(), Error> {
    base.delete(&STAGE_ONE_WITNESS_KEY);
    Ok(())
}

pub fn inside_stage_one(base: &impl KeySpace) -> bool {
    base.contains(&STAGE_ONE_WITNESS_KEY)
}

/// Reads the maximum gas per transaction. If the value cannot found in the storage,
/// we write the kernel default value in the storage. The value becomes accessible
/// from outside the kernel.
pub fn read_or_set_maximum_gas_per_transaction(
    evm_world_state: &mut impl KeySpace,
) -> anyhow::Result<u64> {
    match evm_world_state.get_le(&MAXIMUM_GAS_PER_TRANSACTION_KEY) {
        Some(gas_limit) => Ok(gas_limit),
        None => {
            evm_world_state
                .store_le(&MAXIMUM_GAS_PER_TRANSACTION_KEY, MAXIMUM_GAS_LIMIT)?;
            Ok(MAXIMUM_GAS_LIMIT)
        }
    }
}

pub fn store_storage_version(
    base: &mut impl KeySpace,
    storage_version: StorageVersion,
) -> Result<(), Error> {
    let storage_version = u64::from(storage_version);
    base.store_le(&STORAGE_VERSION_KEY, storage_version)?;
    Ok(())
}

#[cfg(test)]
pub fn read_storage_version(base: &impl KeySpace) -> Result<StorageVersion, Error> {
    // The version is reconciled into `/base` by `init_storage_versioning` at
    // stage zero, so every read here goes through the keyspace alone.
    let version_u64: u64 = base
        .get_le(&STORAGE_VERSION_KEY)
        .ok_or_else(path_not_found)?;
    let version = FromPrimitive::from_u64(version_u64).ok_or(Error::InvalidConversion)?;
    log!(Debug, "Current storage version: {:?}", version);
    Ok(version)
}

pub fn read_kernel_version(base: &impl KeySpace) -> Result<String, Error> {
    match base.get(&KERNEL_VERSION_KEY) {
        Some(bytes) => {
            let kernel_version =
                std::str::from_utf8(&bytes).map_err(|_| Error::InvalidConversion)?;
            Ok(kernel_version.to_owned())
        }
        None => Err(RuntimeError::PathNotFound.into()),
    }
}

pub fn store_kernel_version(
    base: &mut impl KeySpace,
    kernel_version: &str,
) -> Result<(), Error> {
    base.set(&KERNEL_VERSION_KEY, kernel_version.as_bytes())
        .map_err(Error::from)
}

/// Stores `bip` as the block in progress, for the next run to resume. Errors
/// when the keyspace write fails.
// DO NOT RENAME: function name is used during benchmark
// Never inlined when the kernel is compiled for benchmarks, to ensure the
// function is visible in the profiling results.
#[cfg_attr(feature = "benchmark", inline(never))]
pub fn store_block_in_progress(
    evm_world_state: &mut impl KeySpace,
    bip: &BlockInProgress,
) -> anyhow::Result<()> {
    evm_world_state
        .store_rlp(&BLOCK_IN_PROGRESS_KEY, bip)
        .context("Failed to store current block in progress")?;
    log!(
        Benchmarking,
        "Storing Block In Progress of size {}",
        evm_world_state
            .value_length(&BLOCK_IN_PROGRESS_KEY)
            .unwrap_or_default()
    );
    Ok(())
}

/// Returns the block in progress a previous run left, `None` when there is
/// none. Errors when the stored bytes do not decode as one.
// DO NOT RENAME: function name is used during benchmark
// Never inlined when the kernel is compiled for benchmarks, to ensure the
// function is visible in the profiling results.
#[cfg_attr(feature = "benchmark", inline(never))]
pub fn read_block_in_progress(
    evm_world_state: &impl KeySpace,
) -> anyhow::Result<Option<BlockInProgress>> {
    let bip = evm_world_state
        .read_rlp(&BLOCK_IN_PROGRESS_KEY)
        .context("Failed to decode current block in progress")?;
    if bip.is_some() {
        log!(
            Benchmarking,
            "Reading Block In Progress of size {}",
            evm_world_state
                .value_length(&BLOCK_IN_PROGRESS_KEY)
                .unwrap_or_default()
        );
    }
    Ok(bip)
}

/// Drops the block in progress. Having none to drop is not an error.
pub fn delete_block_in_progress(evm_world_state: &mut impl KeySpace) {
    evm_world_state.delete(&BLOCK_IN_PROGRESS_KEY);
}

pub fn sequencer(evm_world_state: &impl KeySpace) -> Option<PublicKey> {
    let bytes = evm_world_state.get(&SEQUENCER_KEY)?;
    let tz1_b58 = String::from_utf8(bytes).ok()?;
    PublicKey::from_b58check(&tz1_b58).ok()
}

pub fn enable_dal(base: &impl KeySpace, is_evm_node: bool) -> bool {
    // When run from the EVM node, the DAL feature is always considered as
    // disabled. The flag is passed as a boolean because it is read through
    // the raw host at bootstrap, before any keyspace exists.
    base.contains(&ENABLE_DAL_KEY) && !is_evm_node
}

pub fn enable_tezos_runtime(base: &impl KeySpace) -> bool {
    base.contains(&ENABLE_TEZOS_RUNTIME_KEY)
}

pub fn read_michelson_runtime_target_sunrise_level(
    tez_world_state: &impl KeySpace,
) -> Option<U256> {
    tez_world_state.get_u256_le(&MICHELSON_RUNTIME_TARGET_SUNRISE_LEVEL_KEY)
}

pub fn store_michelson_runtime_sunrise_level(
    tez_world_state: &mut impl KeySpace,
    level: U256,
) -> Result<(), Error> {
    tez_world_state
        .store_u256_le(&MICHELSON_RUNTIME_SUNRISE_LEVEL_KEY, level)
        .map_err(Error::from)
}

pub fn read_michelson_runtime_sunrise_level(
    tez_world_state: &impl KeySpace,
) -> Option<U256> {
    tez_world_state.get_u256_le(&MICHELSON_RUNTIME_SUNRISE_LEVEL_KEY)
}

pub fn enable_debug_precompiles(base: &impl KeySpace) -> bool {
    base.contains(&ENABLE_DEBUG_PRECOMPILES_KEY)
}

pub fn enable_michelson_gas_refund(base: &impl KeySpace) -> bool {
    base.contains(&ENABLE_MICHELSON_GAS_REFUND_KEY)
}

/// Returns true if legacy DAL slot import signals are disabled.
/// When disabled, the kernel ignores `DalSlotImportSignals` external messages
/// and instead relies on `DalAttestedSlots` internal messages.
pub fn is_legacy_dal_signals_disabled(base: &impl KeySpace) -> bool {
    base.contains(&DISABLE_LEGACY_DAL_SIGNALS_KEY)
}

pub fn dal_slots(base: &impl KeySpace) -> Option<Vec<u8>> {
    base.get(&DAL_SLOTS_KEY)
}

/// Read the whitelist of authorized DAL publishers from storage.
/// Returns an empty vector if no whitelist is configured.
/// The whitelist is stored as an RLP-encoded list of binary-encoded public key hashes.
///
/// NOTE: An empty whitelist means NO publishers are authorized
/// The kernel will reject all DAL slots if the whitelist is empty.
pub fn read_dal_publishers_whitelist(
    base: &impl KeySpace,
) -> anyhow::Result<Vec<tezos_smart_rollup_encoding::public_key_hash::PublicKeyHash>> {
    if let Some(rlp_bytes) = base.get(&DAL_PUBLISHERS_WHITELIST_KEY) {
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

pub fn remove_sequencer(evm_world_state: &mut impl KeySpace) {
    evm_world_state.delete(&SEQUENCER_KEY);
}

pub fn store_sequencer(
    evm_world_state: &mut impl KeySpace,
    public_key: &PublicKey,
) -> anyhow::Result<()> {
    let pk_b58 = PublicKey::to_b58check(public_key);
    evm_world_state
        .set(&SEQUENCER_KEY, String::as_bytes(&pk_b58))
        .map_err(Into::into)
}

pub fn clear_events(base: &mut impl KeySpace) -> anyhow::Result<()> {
    // The `keep_rollup_events` flag and the events index both live under the
    // `/base` keyspace, so the threaded handle covers the whole operation.
    if base.contains(&KEEP_EVENTS_KEY) {
        // One-shot flag: keep this run's events and consume the flag so they
        // are cleared on the next call.
        base.delete(&KEEP_EVENTS_KEY);
        Ok(())
    } else {
        let index = KeyspaceIndexableStorage::new(EVENTS_KEY);
        index.clear(base).map_err(Into::into)
    }
}

pub fn store_event(base: &mut impl KeySpace, event: &Event) -> anyhow::Result<()> {
    let index = KeyspaceIndexableStorage::new(EVENTS_KEY);
    index
        .push_value(base, &event.rlp_bytes())
        .map_err(Into::into)
}

pub fn delayed_inbox_timeout(base: &impl KeySpace) -> anyhow::Result<u64> {
    // The default timeout is 12 hours
    let default_timeout: u64 = 43200;
    let timeout: u64 = base.get_le_or(&DELAYED_INBOX_TIMEOUT_KEY, default_timeout);
    if timeout == default_timeout {
        log!(
            Debug,
            "Using default delayed inbox timeout of {} seconds ({} hours)",
            default_timeout,
            default_timeout / 3600
        );
    } else {
        log!(
            Debug,
            "Using delayed inbox timeout of {} seconds ({} hours)",
            timeout,
            timeout / 3600
        );
    }
    Ok(timeout)
}

pub fn delayed_inbox_min_levels(base: &impl KeySpace) -> anyhow::Result<u32> {
    let default_min_levels: u32 = 720;
    let min_levels: u32 =
        base.get_le_or(&DELAYED_INBOX_MIN_LEVELS_KEY, default_min_levels);
    if min_levels == default_min_levels {
        log!(
            Debug,
            "Using default delayed inbox minimum levels: {}",
            default_min_levels
        );
    } else {
        log!(Debug, "Using delayed inbox minimum levels: {}", min_levels);
    }
    Ok(min_levels)
}

pub fn read_tracer_input(base: &impl KeySpace) -> anyhow::Result<Option<TracerInput>> {
    match base.get(&TRACER_INPUT_KEY) {
        Some(bytes) => {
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

            Ok(Some(tracer))
        }
        None => Ok(None),
    }
}

pub fn is_enable_fa_bridge(base: &impl KeySpace) -> bool {
    base.contains(&ENABLE_FA_BRIDGE_KEY)
}

pub fn max_blueprint_lookahead_in_seconds(base: &impl KeySpace) -> anyhow::Result<i64> {
    Ok(base
        .get_le(&MAX_BLUEPRINT_LOOKAHEAD_IN_SECONDS_KEY)
        .ok_or_else(path_not_found)?)
}

/// Smart Contract of the delayed bridge
///
/// This smart contract is used to submit transactions to the rollup
/// when in sequencer mode
pub fn read_delayed_transaction_bridge(base: &impl KeySpace) -> Option<ContractKt1Hash> {
    get_b58_kt1(base, &DELAYED_BRIDGE_KEY)
}

#[cfg(test)]
mod tests {
    use tezos_data_encoding::enc::BinWriter;
    use tezos_evm_runtime::runtime_keyspaces::RuntimeKeyspaces;
    use tezos_smart_rollup_encoding::public_key_hash::PublicKeyHash;
    use tezos_smart_rollup_host::path::RefPath;
    use tezos_smart_rollup_host::storage::StorageV1;
    use tezos_smart_rollup_keyspace::KeySpace;
    use tezosx_journal::TezosXHashes;
    use tezosx_journal::{CracId, TezosXJournal};

    use crate::storage::DAL_SLOTS_KEY;
    use crate::storage::ENABLE_DAL_KEY;
    use crate::storage::ENABLE_FA_BRIDGE;

    // Canonical durable path of the storage version: the writer/reader go
    // through the `/base` keyspace via [`super::STORAGE_VERSION_KEY`]; tests
    // assert against this resolved absolute form.
    const STORAGE_VERSION_PATH: RefPath = RefPath::assert_from(b"/base/storage_version");

    fn tweak_dal_activation(
        base: &mut impl KeySpace,
        activate_dal: bool,
    ) -> anyhow::Result<()> {
        // The reader (`enable_dal`) tests key presence, so an empty value enables
        // the flag and deleting it disables it.
        if activate_dal {
            base.set(&ENABLE_DAL_KEY, b"")?;
        } else {
            base.delete(&ENABLE_DAL_KEY);
        }
        Ok(())
    }

    fn store_dal_slots(base: &mut impl KeySpace, slots: &[u8]) -> anyhow::Result<()> {
        base.set(&DAL_SLOTS_KEY, slots)?;
        Ok(())
    }

    // RLP-encode a list of public key hashes the way the DAL publishers
    // whitelist is stored: an RLP list whose items are the binary-encoded PKHs.
    fn encode_dal_publishers_whitelist(pkhs: &[PublicKeyHash]) -> Vec<u8> {
        let mut stream = rlp::RlpStream::new_list(pkhs.len());
        for pkh in pkhs {
            let mut pkh_bytes = Vec::new();
            pkh.bin_write(&mut pkh_bytes).unwrap();
            stream.append(&pkh_bytes);
        }
        stream.out().to_vec()
    }

    // Byte-compat check for the values migrated to the `/base` keyspace:
    // each value written through the raw host at its historical absolute
    // path must be read back through the keyspace reader, proving the
    // resolved durable paths never moved.
    #[test]
    fn base_keyspace_readers_resolve_to_absolute_paths() {
        let mut rk = RuntimeKeyspaces::default();
        let kt1 = tezos_crypto_rs::hash::ContractKt1Hash::from_base58_check(
            "KT18amZmM5W7qDWVt2pH6uj7sCEd3kbzLrHT",
        )
        .unwrap();
        let kt1_bytes = kt1.to_base58_check().into_bytes();

        for path in [
            b"/base/admin".as_slice(),
            b"/base/kernel_governance",
            b"/base/kernel_security_governance",
            b"/base/delayed_bridge",
        ] {
            rk.host_mut()
                .store_write_all(&RefPath::assert_from(path), &kt1_bytes)
                .unwrap();
        }
        rk.host_mut()
            .store_write_all(
                &RefPath::assert_from(b"/base/maximum_allowed_ticks"),
                &42u64.to_le_bytes(),
            )
            .unwrap();
        rk.host_mut()
            .store_write_all(
                &RefPath::assert_from(b"/base/max_blueprint_lookahead_in_seconds"),
                &300i64.to_le_bytes(),
            )
            .unwrap();
        rk.host_mut()
            .store_write_all(&ENABLE_FA_BRIDGE, &[1u8])
            .unwrap();

        // DAL readers go through `/base`; seed their durable paths raw here
        // so the reader side is exercised against a known on-chain layout.
        rk.host_mut()
            .store_write_all(
                &RefPath::assert_from(b"/base/feature_flags/enable_dal"),
                &[1u8],
            )
            .unwrap();
        rk.host_mut()
            .store_write_all(
                &RefPath::assert_from(b"/base/feature_flags/disable_legacy_dal_signals"),
                &[1u8],
            )
            .unwrap();
        rk.host_mut()
            .store_write_all(&RefPath::assert_from(b"/base/dal_slots"), &[3u8, 7u8])
            .unwrap();
        let pkh =
            PublicKeyHash::from_b58check("tz1KqTpEZ7Yob7QbPE4Hy4Wo8fHG8LhKxZSx").unwrap();
        rk.host_mut()
            .store_write_all(
                &RefPath::assert_from(b"/base/dal_publishers_whitelist"),
                &encode_dal_publishers_whitelist(&[pkh.clone()]),
            )
            .unwrap();

        assert_eq!(super::read_admin(rk.base()), Some(kt1.clone()));
        assert_eq!(super::read_kernel_governance(rk.base()), Some(kt1.clone()));
        assert_eq!(
            super::read_kernel_security_governance(rk.base()),
            Some(kt1.clone())
        );
        assert_eq!(super::read_delayed_transaction_bridge(rk.base()), Some(kt1));
        assert_eq!(super::read_maximum_allowed_ticks(rk.base()), Some(42));
        assert_eq!(
            super::max_blueprint_lookahead_in_seconds(rk.base()).unwrap(),
            300
        );
        assert!(super::is_enable_fa_bridge(rk.base()));
        assert!(super::enable_dal(rk.base(), false));
        // EVM node always sees the DAL feature as disabled.
        assert!(!super::enable_dal(rk.base(), true));
        assert!(super::is_legacy_dal_signals_disabled(rk.base()));
        assert_eq!(super::dal_slots(rk.base()), Some(vec![3u8, 7u8]));
        assert_eq!(
            super::read_dal_publishers_whitelist(rk.base()).unwrap(),
            vec![pkh]
        );
    }

    // Sibling of `base_keyspace_readers_resolve_to_absolute_paths`: on a fresh
    // `/base` keyspace every migrated reader must report its absent value
    // (`None` / error / `false` / empty whitelist). A reader resolving to a
    // wrong-but-present key, or defaulting to a "present" value when the key is
    // missing, would slip past the positive test but is caught here.
    #[test]
    fn base_keyspace_readers_on_empty_base_return_absent() {
        let rk = RuntimeKeyspaces::default();

        assert_eq!(super::read_admin(rk.base()), None);
        assert_eq!(super::read_kernel_governance(rk.base()), None);
        assert_eq!(super::read_kernel_security_governance(rk.base()), None);
        assert_eq!(super::read_delayed_transaction_bridge(rk.base()), None);
        assert_eq!(super::read_maximum_allowed_ticks(rk.base()), None);
        assert!(super::max_blueprint_lookahead_in_seconds(rk.base()).is_err());
        assert!(!super::is_enable_fa_bridge(rk.base()));
        assert!(!super::enable_dal(rk.base(), false));
        assert!(!super::is_legacy_dal_signals_disabled(rk.base()));
        assert_eq!(super::dal_slots(rk.base()), None);
        // An absent whitelist decodes to the empty list, which the kernel
        // treats as "reject all publishers".
        assert!(super::read_dal_publishers_whitelist(rk.base())
            .unwrap()
            .is_empty());
    }

    // The steady-state scalars now go through the `/base` keyspace on both
    // sides. This round-trip proves keyspace writer and reader agree and that
    // the value still lands at the historical absolute path.
    #[test]
    fn base_keyspace_scalar_writers_resolve_to_absolute_paths() {
        use tezos_smart_rollup_encoding::timestamp::Timestamp;

        let mut rk = RuntimeKeyspaces::default();

        super::store_l1_level(rk.base_mut(), 99).unwrap();
        assert_eq!(super::read_l1_level(rk.base()).unwrap(), 99);
        // The keyspace writer must land at the historical absolute path.
        assert_eq!(
            rk.host_mut()
                .store_read_all(&RefPath::assert_from(b"/base/l1_level"))
                .unwrap(),
            99u32.to_le_bytes()
        );

        super::store_last_info_per_level_timestamp(rk.base_mut(), Timestamp::from(123))
            .unwrap();
        assert_eq!(
            super::read_last_info_per_level_timestamp(rk.base()).unwrap(),
            Timestamp::from(123)
        );
        assert_eq!(
            rk.host_mut()
                .store_read_all(&RefPath::assert_from(b"/base/info_per_level/timestamp"))
                .unwrap(),
            123i64.to_le_bytes()
        );
    }

    // The Michelson runtime target sunrise level is written by the installer
    // at its absolute path; the kernel reader goes through the
    // `/tez/world_state` keyspace. This proves the relative key resolves to
    // the historical durable location.
    #[test]
    fn michelson_runtime_target_sunrise_level_reads_the_installer_path() {
        use primitive_types::U256;

        let mut rk = RuntimeKeyspaces::default();

        assert_eq!(
            super::read_michelson_runtime_target_sunrise_level(rk.tez_world_state()),
            None
        );

        let mut bytes = [0u8; 32];
        U256::from(7).to_little_endian(&mut bytes);
        rk.host_mut()
            .store_write_all(
                &RefPath::assert_from(
                    b"/tez/world_state/michelson_runtime/target_sunrise_level",
                ),
                &bytes,
            )
            .unwrap();

        assert_eq!(
            super::read_michelson_runtime_target_sunrise_level(rk.tez_world_state()),
            Some(U256::from(7))
        );
    }

    // The Michelson runtime sunrise level goes through the `/tez/world_state`
    // keyspace. This proves the keyspace writer lands at the historical
    // absolute path and round-trips through the keyspace reader.
    #[test]
    fn michelson_runtime_sunrise_level_resolves_to_absolute_path() {
        use primitive_types::U256;

        let mut rk = RuntimeKeyspaces::default();

        assert_eq!(
            super::read_michelson_runtime_sunrise_level(rk.tez_world_state()),
            None
        );

        super::store_michelson_runtime_sunrise_level(
            rk.tez_world_state_mut(),
            U256::from(11),
        )
        .unwrap();

        let mut expected = [0u8; 32];
        U256::from(11).to_little_endian(&mut expected);
        assert_eq!(
            rk.host_mut()
                .store_read_all(&RefPath::assert_from(
                    b"/tez/world_state/michelson_runtime/sunrise_level",
                ))
                .unwrap(),
            expected
        );
        assert_eq!(
            super::read_michelson_runtime_sunrise_level(rk.tez_world_state()),
            Some(U256::from(11))
        );
    }

    // The gas-price backlog pair goes through the `/evm/world_state`
    // keyspace. This proves the keyspace writers land at the historical
    // absolute paths and round-trip through the keyspace readers.
    #[test]
    fn gas_price_backlog_resolves_to_absolute_paths() {
        let mut rk = RuntimeKeyspaces::default();

        assert_eq!(super::read_backlog(rk.evm_world_state()), None);

        super::store_backlog(rk.evm_world_state_mut(), 42).unwrap();
        super::store_backlog_timestamp(rk.evm_world_state_mut(), 7).unwrap();

        assert_eq!(
            rk.host_mut()
                .store_read_all(&RefPath::assert_from(b"/evm/world_state/fees/backlog"))
                .unwrap(),
            42u64.to_le_bytes()
        );
        assert_eq!(
            rk.host_mut()
                .store_read_all(&RefPath::assert_from(
                    b"/evm/world_state/fees/last_timestamp"
                ))
                .unwrap(),
            7u64.to_le_bytes()
        );
        assert_eq!(super::read_backlog(rk.evm_world_state()), Some(42));
        assert_eq!(super::read_backlog_timestamp(rk.evm_world_state()), Some(7));
    }

    // The Michelson-to-EVM gas multiplier goes through the
    // `/evm/world_state` keyspace. This proves the keyspace writer lands at
    // the historical absolute path and round-trips through the reader.
    #[test]
    fn michelson_to_evm_gas_multiplier_resolves_to_absolute_path() {
        let mut rk = RuntimeKeyspaces::default();

        assert_eq!(
            super::read_michelson_to_evm_gas_multiplier(rk.evm_world_state()),
            None
        );

        super::store_michelson_to_evm_gas_multiplier(rk.evm_world_state_mut(), 12)
            .unwrap();

        assert_eq!(
            rk.host_mut()
                .store_read_all(&RefPath::assert_from(
                    b"/evm/world_state/fees/michelson_to_evm_gas_multiplier"
                ))
                .unwrap(),
            12u64.to_le_bytes()
        );
        assert_eq!(
            super::read_michelson_to_evm_gas_multiplier(rk.evm_world_state()),
            Some(12)
        );
    }

    // The minimum base fee per gas goes through the `/evm/world_state`
    // keyspace. This proves the keyspace writer lands at the historical
    // absolute path and round-trips through the keyspace reader.
    #[test]
    fn minimum_base_fee_per_gas_resolves_to_absolute_path() {
        use primitive_types::U256;

        let mut rk = RuntimeKeyspaces::default();

        assert_eq!(
            super::read_minimum_base_fee_per_gas(rk.evm_world_state()),
            None
        );

        super::store_minimum_base_fee_per_gas(rk.evm_world_state_mut(), U256::from(21))
            .unwrap();

        let mut expected = [0u8; 32];
        U256::from(21).to_little_endian(&mut expected);
        assert_eq!(
            rk.host_mut()
                .store_read_all(&RefPath::assert_from(
                    b"/evm/world_state/fees/minimum_base_fee_per_gas"
                ))
                .unwrap(),
            expected
        );
        assert_eq!(
            super::read_minimum_base_fee_per_gas(rk.evm_world_state()),
            Some(U256::from(21))
        );
    }

    // The data-availability fee goes through the `/evm/world_state`
    // keyspace. This proves the keyspace writer lands at the historical
    // absolute path and round-trips through the keyspace reader.
    #[test]
    fn da_fee_resolves_to_absolute_path() {
        use primitive_types::U256;

        let mut rk = RuntimeKeyspaces::default();

        assert_eq!(super::read_da_fee(rk.evm_world_state()), None);

        super::store_da_fee(rk.evm_world_state_mut(), U256::from(4)).unwrap();

        let mut expected = [0u8; 32];
        U256::from(4).to_little_endian(&mut expected);
        assert_eq!(
            rk.host_mut()
                .store_read_all(&RefPath::assert_from(
                    b"/evm/world_state/fees/da_fee_per_byte"
                ))
                .unwrap(),
            expected
        );
        assert_eq!(
            super::read_da_fee(rk.evm_world_state()),
            Some(U256::from(4))
        );
    }

    // The EVM chain id goes through the `/evm/world_state` keyspace. This
    // proves the keyspace writer lands at the historical absolute path and
    // round-trips through the keyspace reader.
    #[test]
    fn evm_chain_id_resolves_to_absolute_path() {
        use primitive_types::U256;

        let mut rk = RuntimeKeyspaces::default();

        assert_eq!(super::read_evm_chain_id(rk.evm_world_state()), None);

        super::store_evm_chain_id(rk.evm_world_state_mut(), U256::from(128123)).unwrap();

        let mut expected = [0u8; 32];
        U256::from(128123).to_little_endian(&mut expected);
        assert_eq!(
            rk.host_mut()
                .store_read_all(&RefPath::assert_from(b"/evm/world_state/chain_id"))
                .unwrap(),
            expected
        );
        assert_eq!(
            super::read_evm_chain_id(rk.evm_world_state()),
            Some(U256::from(128123))
        );
    }

    // The per-transaction gas ceiling goes through the `/evm/world_state`
    // keyspace. This proves the read-or-set accessor lands at the historical
    // absolute path and round-trips.
    #[test]
    fn maximum_gas_per_transaction_resolves_to_absolute_path() {
        let mut rk = RuntimeKeyspaces::default();

        // First use writes the default at the durable location...
        let first =
            super::read_or_set_maximum_gas_per_transaction(rk.evm_world_state_mut())
                .unwrap();
        assert_eq!(
            rk.host_mut()
                .store_read_all(&RefPath::assert_from(
                    b"/evm/world_state/maximum_gas_per_transaction"
                ))
                .unwrap(),
            first.to_le_bytes()
        );

        // ...and the reader takes a raw host write into account.
        rk.host_mut()
            .store_write_all(
                &RefPath::assert_from(b"/evm/world_state/maximum_gas_per_transaction"),
                &42u64.to_le_bytes(),
            )
            .unwrap();
        assert_eq!(
            super::read_or_set_maximum_gas_per_transaction(rk.evm_world_state_mut())
                .unwrap(),
            42
        );
    }

    // The sequencer-governance contract is written by the installer at its
    // absolute path; the kernel reader goes through the `/evm/world_state`
    // keyspace. This proves the relative key resolves to the historical
    // durable location.
    #[test]
    fn sequencer_governance_reads_the_installer_path() {
        use tezos_crypto_rs::hash::ContractKt1Hash;

        let mut rk = RuntimeKeyspaces::default();

        assert_eq!(super::read_sequencer_governance(rk.evm_world_state()), None);

        let kt1 = "KT18amZmM5W7qDWVt2pH6uj7sCEd3kbzLrHT";
        rk.host_mut()
            .store_write_all(
                &RefPath::assert_from(b"/evm/world_state/sequencer_governance"),
                kt1.as_bytes(),
            )
            .unwrap();

        assert_eq!(
            super::read_sequencer_governance(rk.evm_world_state()),
            ContractKt1Hash::from_base58_check(kt1).ok()
        );
    }

    // The sequencer key goes through the `/evm/world_state` keyspace. This
    // proves the keyspace writer lands at the historical absolute path and
    // round-trips through the keyspace reader.
    #[test]
    fn sequencer_key_resolves_to_absolute_path() {
        const KEY: &str = "edpkuBknW28nW72KG6RoHtYW7p12T6GKc7nAbwYX5m8Wd9sDVC9yav";

        let mut rk = RuntimeKeyspaces::default();

        assert_eq!(super::sequencer(rk.evm_world_state()), None);

        let public_key = super::PublicKey::from_b58check(KEY).unwrap();
        super::store_sequencer(rk.evm_world_state_mut(), &public_key).unwrap();

        assert_eq!(
            rk.host_mut()
                .store_read_all(&RefPath::assert_from(b"/evm/world_state/sequencer"))
                .unwrap(),
            KEY.as_bytes()
        );
        assert_eq!(super::sequencer(rk.evm_world_state()), Some(public_key));

        // Removing it takes the key back to absent.
        super::remove_sequencer(rk.evm_world_state_mut());
        assert_eq!(super::sequencer(rk.evm_world_state()), None);
    }

    // The sequencer pool address goes through the `/evm/world_state`
    // keyspace. This proves the keyspace writer lands at the historical
    // absolute path and round-trips through the keyspace reader.
    #[test]
    fn sequencer_pool_address_resolves_to_absolute_path() {
        use primitive_types::H160;

        let mut rk = RuntimeKeyspaces::default();

        assert_eq!(
            super::read_sequencer_pool_address(rk.evm_world_state()),
            None
        );

        let pool = H160::from_low_u64_be(7);
        super::store_sequencer_pool_address(rk.evm_world_state_mut(), pool).unwrap();

        assert_eq!(
            rk.host_mut()
                .store_read_all(&RefPath::assert_from(
                    b"/evm/world_state/sequencer_pool_address"
                ))
                .unwrap(),
            pool.to_fixed_bytes()
        );
        assert_eq!(
            super::read_sequencer_pool_address(rk.evm_world_state()),
            Some(pool)
        );
    }

    // The Michelson runtime chain id goes through the `/tez/world_state`
    // keyspace. This proves the keyspace writer lands at the historical
    // absolute path and round-trips through the keyspace reader.
    #[test]
    fn michelson_runtime_chain_id_resolves_to_absolute_path() {
        use tezos_crypto_rs::hash::ChainId;

        let mut rk = RuntimeKeyspaces::default();
        let chain_id = ChainId::from([1u8, 2, 3, 4]);

        super::store_michelson_runtime_chain_id(rk.tez_world_state_mut(), &chain_id)
            .unwrap();

        assert!(rk
            .host_mut()
            .store_read_all(&RefPath::assert_from(b"/tez/world_state/chain_id"))
            .is_ok());
        assert_eq!(
            super::read_michelson_runtime_chain_id(rk.tez_world_state()).unwrap(),
            Some(chain_id)
        );
    }

    // The DAL writers (migration-only) now go through the `/base` keyspace,
    // matching their already-keyspace readers. This proves the keyspace
    // writer lands at the historical absolute path and round-trips through
    // the reader, and that disabling deletes the flag.
    #[test]
    fn base_keyspace_dal_writers_resolve_to_absolute_paths() {
        let mut rk = RuntimeKeyspaces::default();

        let enable_dal_path = RefPath::assert_from(b"/base/feature_flags/enable_dal");
        let dal_slots_path = RefPath::assert_from(b"/base/dal_slots");

        tweak_dal_activation(rk.base_mut(), true).unwrap();
        assert!(rk.host_mut().store_read_all(&enable_dal_path).is_ok());
        assert!(super::enable_dal(rk.base(), false));

        tweak_dal_activation(rk.base_mut(), false).unwrap();
        assert!(rk.host_mut().store_read_all(&enable_dal_path).is_err());
        assert!(!super::enable_dal(rk.base(), false));

        store_dal_slots(rk.base_mut(), &[0, 1, 2]).unwrap();
        assert_eq!(
            rk.host_mut().store_read_all(&dal_slots_path).unwrap(),
            vec![0, 1, 2]
        );
        assert_eq!(super::dal_slots(rk.base()), Some(vec![0, 1, 2]));
    }

    // The read-only config readers (set by the installer/node, read by the
    // kernel) now go through the `/base` keyspace. Each value seeded at its
    // historical absolute path must read back through the migrated reader,
    // proving the resolved durable paths never moved.
    #[test]
    fn base_keyspace_config_readers_resolve_to_absolute_paths() {
        let mut rk = RuntimeKeyspaces::default();

        rk.host_mut()
            .store_write_all(
                &RefPath::assert_from(b"/base/delayed_inbox_timeout"),
                &3600u64.to_le_bytes(),
            )
            .unwrap();
        rk.host_mut()
            .store_write_all(
                &RefPath::assert_from(b"/base/delayed_inbox_min_levels"),
                &120u32.to_le_bytes(),
            )
            .unwrap();
        rk.host_mut()
            .store_write_all(
                &RefPath::assert_from(b"/base/feature_flags/enable_tezos_runtime"),
                &[1u8],
            )
            .unwrap();
        rk.host_mut()
            .store_write_all(
                &RefPath::assert_from(b"/base/feature_flags/enable_michelson_gas_refund"),
                &[1u8],
            )
            .unwrap();

        assert_eq!(super::delayed_inbox_timeout(rk.base()).unwrap(), 3600);
        assert_eq!(super::delayed_inbox_min_levels(rk.base()).unwrap(), 120);
        assert!(super::enable_tezos_runtime(rk.base()));
        assert!(super::enable_michelson_gas_refund(rk.base()));
    }

    // On a fresh `/base`, the delayed-inbox scalars fall back to their
    // historical defaults and the flags read `false` — a reader resolving to a
    // wrong key, or defaulting to a "present" value, would be caught here.
    #[test]
    fn base_keyspace_config_readers_on_empty_base_use_defaults() {
        let rk = RuntimeKeyspaces::default();

        assert_eq!(super::delayed_inbox_timeout(rk.base()).unwrap(), 43200);
        assert_eq!(super::delayed_inbox_min_levels(rk.base()).unwrap(), 720);
        assert!(!super::enable_tezos_runtime(rk.base()));
        assert!(!super::enable_michelson_gas_refund(rk.base()));
    }

    // `clear_events` reads the one-shot `keep_rollup_events` flag through the
    // `/base` keyspace and, when set, consumes it (keeping this run's events).
    #[test]
    fn clear_events_consumes_keep_flag_through_keyspace() {
        let mut rk = RuntimeKeyspaces::default();
        let keep_path = RefPath::assert_from(b"/base/keep_rollup_events");

        // Flag set at its historical absolute path: clear_events keeps the
        // events and consumes the flag.
        rk.host_mut().store_write_all(&keep_path, &[]).unwrap();
        super::clear_events(rk.base_mut()).unwrap();
        assert!(rk.host_mut().store_read_all(&keep_path).is_err());

        // Flag absent: clear_events takes the index-clearing branch and
        // succeeds (no events to clear on a fresh base).
        super::clear_events(rk.base_mut()).unwrap();
    }

    // Storage and kernel version now go through the `/base` keyspace on both
    // sides. This round-trip proves keyspace writer and reader agree and that
    // each value still lands at its historical absolute path.
    #[test]
    fn base_keyspace_version_writers_resolve_to_absolute_paths() {
        let mut rk = RuntimeKeyspaces::default();

        // On a fresh base, versioning is not yet initialised.
        assert!(!rk.base().contains(&super::STORAGE_VERSION_KEY));

        super::store_storage_version(rk.base_mut(), super::STORAGE_VERSION).unwrap();
        assert_eq!(
            super::read_storage_version(rk.base()).unwrap(),
            super::STORAGE_VERSION
        );
        // The keyspace writer must land at the historical absolute path.
        assert_eq!(
            rk.host_mut().store_read_all(&STORAGE_VERSION_PATH).unwrap(),
            u64::from(super::STORAGE_VERSION).to_le_bytes()
        );
        assert!(rk.base().contains(&super::STORAGE_VERSION_KEY));

        super::store_kernel_version(rk.base_mut(), "kernel-test").unwrap();
        assert_eq!(
            super::read_kernel_version(rk.base()).unwrap(),
            "kernel-test"
        );
        assert_eq!(
            rk.host_mut()
                .store_read_all(&RefPath::assert_from(b"/base/kernel_version"))
                .unwrap(),
            b"kernel-test"
        );
    }

    // The simulation-output writers go through the `/base` keyspace. Each
    // writer must store its bytes with the exact same encoding as before, so
    // the EVM-node-side decoders that read these values across the kernel↔node
    // ABI are unaffected.
    #[test]
    fn base_keyspace_simulation_writers_roundtrip_through_base() {
        use crate::simulation::SimulationResult;
        use tezos_ethereum::rlp_helpers::VersionedEncoding;

        let mut rk = RuntimeKeyspaces::default();

        // The simulation result is RLP-encoded with a leading version byte
        // (`VersionedEncoding`). The keyspace writer must store exactly those
        // bytes under `SIMULATION_RESULT_KEY`.
        let result: SimulationResult<u64, String> = SimulationResult::Ok(42);
        let expected = result.to_bytes();
        super::store_simulation_result(rk.base_mut(), result).unwrap();
        assert_eq!(
            rk.base().get(&super::SIMULATION_RESULT_KEY).unwrap(),
            expected
        );

        // The HTTP traces are stored as an RLP list. An empty capture is the
        // common case (no cross-runtime HTTP call); it must resolve to the
        // empty-list encoding under `SIMULATION_HTTP_TRACES_KEY`.
        super::store_simulation_http_traces(rk.base_mut(), &[]).unwrap();
        assert_eq!(
            rk.base().get(&super::SIMULATION_HTTP_TRACES_KEY).unwrap(),
            rlp::RlpStream::new_list(0).out().to_vec()
        );
    }

    // `init_storage_versioning` is the single place that reconciles the
    // storage version into the `/base` keyspace: it bootstraps a fresh store
    // to the current version, leaves an existing `/base` value untouched, and
    // promotes a legacy /evm/ value verbatim (so the migration framework still
    // resumes from it) while clearing the legacy path.
    #[test]
    fn init_storage_versioning_reconciles_version_into_base() {
        // Fresh storage bootstraps to the current version.
        {
            let mut rk = RuntimeKeyspaces::default();
            crate::init_storage_versioning(&mut rk).unwrap();
            assert_eq!(
                super::read_storage_version(rk.base()).unwrap(),
                super::STORAGE_VERSION
            );
        }

        // A version already under `/base` is left untouched.
        {
            let mut rk = RuntimeKeyspaces::default();
            rk.base_mut()
                .set(&super::STORAGE_VERSION_KEY, 46u64.to_le_bytes())
                .unwrap();
            crate::init_storage_versioning(&mut rk).unwrap();
            assert_eq!(
                rk.base().get(&super::STORAGE_VERSION_KEY).unwrap(),
                46u64.to_le_bytes()
            );
        }

        // A version living only at the legacy /evm/ path is promoted verbatim
        // into `/base` (not bumped to the current version) and the legacy path
        // is cleared.
        {
            let mut rk = RuntimeKeyspaces::default();
            rk.host_mut()
                .store_write_all(
                    &super::LEGACY_STORAGE_VERSION_PATH,
                    &46u64.to_le_bytes(),
                )
                .unwrap();
            crate::init_storage_versioning(&mut rk).unwrap();
            assert_eq!(
                rk.base().get(&super::STORAGE_VERSION_KEY).unwrap(),
                46u64.to_le_bytes()
            );
            assert_eq!(
                rk.host().store_read_all(&STORAGE_VERSION_PATH).unwrap(),
                46u64.to_le_bytes()
            );
            assert!(rk
                .host()
                .store_read_all(&super::LEGACY_STORAGE_VERSION_PATH)
                .is_err());
        }
    }

    #[test]
    fn update_burned_fees() {
        // Arrange
        use primitive_types::U256;

        let mut rk = RuntimeKeyspaces::default();

        let fst: U256 = 17.into();
        let snd: U256 = 19.into();

        // Act
        let result_fst = super::update_burned_fees(rk.evm_world_state_mut(), fst);
        let result_snd = super::update_burned_fees(rk.evm_world_state_mut(), snd);

        // Assert
        assert!(result_fst.is_ok());
        assert!(result_snd.is_ok());

        let burned = super::read_burned_fees(rk.evm_world_state());
        assert_eq!(fst + snd, burned);

        // The keyspace writer lands at the historical absolute path.
        let mut expected = [0u8; 32];
        (fst + snd).to_little_endian(&mut expected);
        assert_eq!(
            rk.host_mut()
                .store_read_all(&RefPath::assert_from(b"/evm/world_state/fees/burned"))
                .unwrap(),
            expected
        );
    }

    #[test]
    fn http_trace_flag_default_off() {
        let rk = RuntimeKeyspaces::default();
        assert!(!super::is_http_trace_enabled(rk.base()));
    }

    #[test]
    fn http_trace_flag_on_once_written() {
        let mut rk = RuntimeKeyspaces::default();
        rk.base_mut()
            .set(&super::HTTP_TRACE_ENABLED_KEY, [1u8])
            .unwrap();
        assert!(super::is_http_trace_enabled(rk.base()));
    }

    /// The durable path the node reads the HTTP traces of `tx_hash` from.
    fn http_traces_path(tx_hash: &[u8; 32]) -> tezos_smart_rollup_host::path::OwnedPath {
        format!("/base/__http_trace/traces/{}", hex::encode(tx_hash))
            .try_into()
            .unwrap()
    }

    #[test]
    fn maybe_store_http_traces_is_noop_when_disabled() {
        let mut rk = RuntimeKeyspaces::default();
        let tx_hash = [7u8; 32];
        let journal = TezosXJournal::new(
            CracId::new(0, 0),
            TezosXHashes::zero(),
            tezos_ethereum::block::BlockConstants::dummy(),
        );
        super::maybe_store_http_traces_for_tx(rk.base_mut(), false, &tx_hash, &journal);
        let path = http_traces_path(&tx_hash);
        assert!(matches!(rk.host().store_has(&path), Ok(None)));
    }

    #[test]
    fn maybe_store_http_traces_is_noop_when_journal_empty() {
        // When the flag is on but the journal captured no HTTP exchange,
        // we write nothing — a missing key is equivalent to the empty list
        // on the reader side, and skipping avoids writing one RLP-encoded
        // empty list per non-CRAC transaction on every replayed block.
        let mut rk = RuntimeKeyspaces::default();
        let tx_hash = [42u8; 32];
        let journal = TezosXJournal::new(
            CracId::new(0, 0),
            TezosXHashes::zero(),
            tezos_ethereum::block::BlockConstants::dummy(),
        );
        super::maybe_store_http_traces_for_tx(rk.base_mut(), true, &tx_hash, &journal);
        let path = http_traces_path(&tx_hash);
        assert!(matches!(rk.host().store_has(&path), Ok(None)));
    }

    #[test]
    fn maybe_store_http_traces_persists_rlp_when_journal_has_trace() {
        // Happy path: enabled, journal captured one HTTP exchange.
        // [maybe_store_http_traces_for_tx] writes an RLP-encoded
        // one-element list at the durable path the EVM node decodes through
        // [Simulation.decode_http_traces].
        let mut rk = RuntimeKeyspaces::default();

        let mut journal = TezosXJournal::new(
            CracId::new(0, 0),
            TezosXHashes::zero(),
            tezos_ethereum::block::BlockConstants::dummy(),
        );
        journal.set_http_trace_enabled(true);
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
        journal.record_response(&response);
        assert_eq!(journal.http_traces().len(), 1);

        let tx_hash = [0xABu8; 32];
        super::maybe_store_http_traces_for_tx(rk.base_mut(), true, &tx_hash, &journal);

        let path = http_traces_path(&tx_hash);
        let bytes = rk.host().store_read_all(&path).unwrap();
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
        let mut rk = RuntimeKeyspaces::default();

        let mut journal = TezosXJournal::new(
            CracId::new(0, 0),
            TezosXHashes::zero(),
            tezos_ethereum::block::BlockConstants::dummy(),
        );
        journal.set_http_trace_enabled(true);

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
        journal.record_response(&resp1);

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
        journal.record_response(&resp2);

        assert_eq!(journal.http_traces().len(), 2);

        let tx_hash = [0xCDu8; 32];
        super::maybe_store_http_traces_for_tx(rk.base_mut(), true, &tx_hash, &journal);

        let path = http_traces_path(&tx_hash);
        let bytes = rk.host().store_read_all(&path).unwrap();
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

    // The block in progress goes through the `/evm/world_state` keyspace;
    // this proves the key resolves to the historical absolute path, where a
    // run interrupted by a reboot always left it.
    #[test]
    fn block_in_progress_resolves_to_the_historical_path() {
        use crate::block_in_progress::BlockInProgress;
        use primitive_types::U256;
        use rlp::Encodable;

        const PATH: RefPath =
            RefPath::assert_from(b"/evm/world_state/blocks/in_progress");

        let mut rk = RuntimeKeyspaces::default();
        assert_eq!(
            super::read_block_in_progress(rk.evm_world_state())
                .unwrap()
                .map(|bip| bip.number),
            None
        );

        let bip = BlockInProgress::new(U256::from(3), Default::default(), U256::zero());
        super::store_block_in_progress(rk.evm_world_state_mut(), &bip).unwrap();
        assert_eq!(rk.host().store_read_all(&PATH).unwrap(), bip.rlp_bytes());
        assert_eq!(
            super::read_block_in_progress(rk.evm_world_state())
                .unwrap()
                .map(|bip| bip.number),
            Some(U256::from(3))
        );

        super::delete_block_in_progress(rk.evm_world_state_mut());
        assert!(rk.host().store_has(&PATH).unwrap().is_none());
    }

    // A chunked transaction goes through the `/base` keyspace; this proves
    // its keys resolve to the durable paths the inbox always used.
    #[test]
    fn chunked_transaction_resolves_to_the_historical_paths() {
        use tezos_evm_runtime::runtime_keyspaces::MockRuntimeKeyspaces;

        let mut rk = RuntimeKeyspaces::default();
        let tx_hash = [0x11u8; 32];
        let chunk_hashes = vec![[1u8; 32], [2u8; 32]];
        super::create_chunked_transaction(
            rk.base_mut(),
            &tx_hash,
            2,
            chunk_hashes.clone(),
        )
        .unwrap();
        let root = format!("/base/chunked_transactions/{}", hex::encode(tx_hash));
        let read = |rk: &MockRuntimeKeyspaces, suffix: &str| {
            rk.host()
                .store_read_all(&RefPath::assert_from(
                    format!("{root}{suffix}").as_bytes(),
                ))
                .unwrap()
        };
        assert_eq!(read(&rk, "/num_chunks"), 2u16.to_le_bytes());
        let announced: Vec<Vec<u8>> = rlp::Rlp::new(&read(&rk, "/chunk_hashes"))
            .as_list()
            .unwrap();
        assert_eq!(announced, chunk_hashes);

        let reassembled = super::store_transaction_chunk(
            rk.base_mut(),
            &tx_hash,
            2,
            0,
            b"first".to_vec(),
        )
        .unwrap();
        assert_eq!(reassembled, None);
        assert_eq!(read(&rk, "/0"), b"first");
        let reassembled = super::store_transaction_chunk(
            rk.base_mut(),
            &tx_hash,
            2,
            1,
            b"second".to_vec(),
        )
        .unwrap();
        assert_eq!(reassembled, Some(b"firstsecond".to_vec()));
        // The reassembled transaction leaves nothing behind.
        assert!(rk
            .host()
            .store_has(&RefPath::assert_from(
                format!("{root}/num_chunks").as_bytes()
            ))
            .unwrap()
            .is_none());
    }
}
