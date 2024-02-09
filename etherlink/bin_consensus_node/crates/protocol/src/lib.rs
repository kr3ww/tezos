// SPDX-FileCopyrightText: 2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

//! DSN protocol.
//!
//! Currently implements a single node "echo" consensus that aggregates
//! incoming transactions into pre-blocks on regular time intervals.

pub mod client;
pub mod error;
pub mod runner;
mod state;

use dsn_core::{
    config::ConfigProvider,
    storage::StorageBackend,
    types::{PreBlock, Transaction},
};
use serde::{Deserialize, Serialize};
use state::ProtocolState;
use tokio::sync::{broadcast, mpsc};

pub const PROTO_CONFIG_SECTION: &'static str = "proto";
pub const DEFAULT_COMMIT_DELAY_MS: u64 = 500;
pub const DEFAULT_MAX_PRE_BLOCK_TXS_COUNT: usize = 200;
pub const DEFAULT_MAX_PRE_BLOCK_TXS_SIZE: usize = 86400;
pub const DEFAULT_PRE_BLOCKS_BUS_CAPACITY: usize = 1024;
pub const DEFAULT_MEMPOOL_CHANNEL_CAPACITY: usize = 1024;

/// Protocol runner is a singleton for spawning main protocol thread.
#[derive(Debug)]
pub struct ProtocolRunner<S: StorageBackend> {
    /// Protocol state.
    state: ProtocolState<S>,
    /// A broadcast channel for sending new pre-blocks to the clients.
    tx_pre_blocks: broadcast::Sender<PreBlock>,
    /// A mpsc channel for receiving new transactions from clients.
    rx_mempool: mpsc::Receiver<Transaction>,
    /// Shutdown receiver.
    rx_shutdown: broadcast::Receiver<()>,
    /// Protocol configuration.
    config: ProtocolConfig,
}

/// Local protocol client.
///
/// Can be cloned and shared across threads.
/// Communicates with the protocol runner via channels.
#[derive(Debug)]
pub struct ProtocolClient<S: StorageBackend> {
    /// Although technically local client has write access to the state,
    /// it should not mutate it unless there is a solid reason.
    /// Client must certainly not expose public APIs that mutate the state.
    state: ProtocolState<S>,
    /// A broadcast channel for subscribing to latest pre-blocks.
    rx_pre_blocks: broadcast::Receiver<PreBlock>,
    /// A mpsc channel for forwarding transactions to the runner.
    tx_mempool: mpsc::Sender<Transaction>,
}

/// Protocol configuration.
#[derive(Debug, Serialize, Deserialize)]
pub struct ProtocolConfig {
    /// Time between pre-blocks
    pub commit_delay_ms: u64,
    /// Max number of transaction per single pre-block.
    /// New transactions will be delayed if this limit is reached.
    pub max_pre_block_txs_count: usize,
    /// Max total size of transactions per single pre-block.
    /// New transactions will be delayed if this limit is reached.
    pub max_pre_block_txs_size: usize,
    /// Maximum queue size for a pre-blocks broadcast channel subscriber.
    pub pre_blocks_bus_capacity: usize,
    /// Maximum queue size for the mempool mpsc channel.
    pub mempool_channel_capacity: usize,
}

impl Default for ProtocolConfig {
    fn default() -> Self {
        Self {
            commit_delay_ms: DEFAULT_COMMIT_DELAY_MS,
            max_pre_block_txs_count: DEFAULT_MAX_PRE_BLOCK_TXS_COUNT,
            max_pre_block_txs_size: DEFAULT_MAX_PRE_BLOCK_TXS_SIZE,
            pre_blocks_bus_capacity: DEFAULT_PRE_BLOCKS_BUS_CAPACITY,
            mempool_channel_capacity: DEFAULT_MEMPOOL_CHANNEL_CAPACITY,
        }
    }
}

/// Protocol factory.
///
/// Creates new protocol runner and client.
pub fn protocol<S: StorageBackend, CP: ConfigProvider>(
    storage: S,
    cfg_provider: CP,
    rx_shutdown: broadcast::Receiver<()>,
) -> (ProtocolRunner<S>, ProtocolClient<S>) {
    let config: ProtocolConfig = cfg_provider.get_config(PROTO_CONFIG_SECTION).unwrap();
    let (tx_mempool, rx_mempool) = mpsc::channel(config.mempool_channel_capacity);
    let (tx_pre_blocks, rx_pre_blocks) = broadcast::channel(config.pre_blocks_bus_capacity);

    let state = ProtocolState::new(storage);

    let runner = ProtocolRunner::new(
        state.clone(),
        tx_pre_blocks,
        rx_mempool,
        rx_shutdown,
        config,
    );

    let client = ProtocolClient::new(state, rx_pre_blocks, tx_mempool);

    (runner, client)
}
