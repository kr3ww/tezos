// SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>
// SPDX-FileCopyrightText: 2026 Functori <contact@functori.com>
//
// SPDX-License-Identifier: MIT

use alloy_primitives::{Address, U256};
use tezos_crypto_rs::{hash::ContractKt1Hash, public_key::PublicKey};
use tezos_evm_logging::Level;

use crate::{FaDepositWithProxy, InternalError, PrecompileStateChanges};

pub trait DatabasePrecompileStateChanges {
    fn log_node_message(&mut self, level: Level, message: &str);
    fn global_counter(&self) -> Result<U256, InternalError>;
    fn ticket_balance(
        &self,
        ticket_hash: &U256,
        owner: &Address,
    ) -> Result<U256, InternalError>;
    fn sequencer(&self) -> Result<PublicKey, InternalError>;
    fn governance_sequencer_upgrade_exists(&self) -> Result<bool, InternalError>;
    fn deposit_in_queue(
        &self,
        deposit_id: &U256,
    ) -> Result<FaDepositWithProxy, InternalError>;
    fn ticketer(&self) -> Result<ContractKt1Hash, InternalError>;
}

pub trait DatabaseCommitPrecompileStateChanges {
    fn commit(&mut self, etherlink_data: PrecompileStateChanges);
}
