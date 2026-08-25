// SPDX-FileCopyrightText: 2025 Functori <contact@functori.com>
// SPDX-FileCopyrightText: 2025 Nomadic Labs <contact@nomadic-labs.com>
//
// SPDX-License-Identifier: MIT

use revm::primitives::U256;
use rlp::Encodable;
use tezos_ethereum::keyspace::KeySpaceExtU256;
use tezos_evm_logging::{log, Level::Info};
use tezos_smart_rollup_keyspace::KeySpace;

use crate::error::EvmDbError;
use crate::storage::world_state_handler::{
    SEQUENCER_KEY_CHANGE_COUNTER_KEY, SEQUENCER_KEY_CHANGE_KEY,
};
pub use evm_types::SequencerKeyChange;

pub fn store_sequencer_key_change(
    evm_world_state: &mut impl KeySpace,
    sequencer_key_change: SequencerKeyChange,
) -> Result<(), EvmDbError> {
    log!(
        Info,
        "An L2 based sequencer key change is planned: {}",
        sequencer_key_change
    );
    evm_world_state.set(&SEQUENCER_KEY_CHANGE_KEY, sequencer_key_change.rlp_bytes())?;
    Ok(())
}

/// Reads the sequencer key change counter, defaulting to zero when no
/// change has happened yet. This is the counter value the *next* change
/// must be signed against.
pub fn read_sequencer_change_counter(evm_world_state: &impl KeySpace) -> U256 {
    evm_world_state.get_evm_u256_le_or(&SEQUENCER_KEY_CHANGE_COUNTER_KEY, U256::ZERO)
}

/// Writes the sequencer key change counter to durable storage.
pub fn write_sequencer_change_counter(
    evm_world_state: &mut impl KeySpace,
    value: U256,
) -> Result<(), EvmDbError> {
    evm_world_state.store_evm_u256_le(&SEQUENCER_KEY_CHANGE_COUNTER_KEY, value)?;
    Ok(())
}

/// Increments the sequencer key change counter, so that the calldata of past
/// changes cannot be replayed. Signed (precompile) changes bump at store-time
/// — as soon as the change is stored, invalidating the captured signature —
/// through the layered state (see `LayeredState::store_sequencer_key_change`).
/// This helper is used by unsigned governance changes, which carry no
/// replayable signature and bump at apply-time. Either way a single change
/// advances the counter by exactly one.
pub fn increment_sequencer_change_counter(
    evm_world_state: &mut impl KeySpace,
) -> Result<(), EvmDbError> {
    let next = read_sequencer_change_counter(evm_world_state).saturating_add(U256::ONE);
    write_sequencer_change_counter(evm_world_state, next)
}
