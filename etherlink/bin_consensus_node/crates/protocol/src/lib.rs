// SPDX-FileCopyrightText: 2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

//! DSN protocol.
//!
//! Currently implements a single node "echo" consensus that aggregates
//! incoming transactions into pre-blocks on regular time intervals.

mod client;
mod config;
mod error;
mod messages;
mod network;
mod proposer;
mod runner;
mod state;
mod types;

use config::ProtocolConfig;
use dsn_core::{
    config::ConfigProvider,
    network::NetworkClient,
    storage::StorageBackend,
    types::{PreBlock, Transaction},
};
use network::ProtocolNetwork;
use state::ProtocolState;
use tokio::sync::{broadcast, mpsc};

pub const PROTO_CONFIG_SECTION: &'static str = "proto";

/// Protocol runner is a singleton for spawning main protocol thread.
#[derive(Debug)]
pub struct ProtocolRunner<S: StorageBackend, N: NetworkClient> {
    /// Protocol state.
    state: ProtocolState<S>,
    /// Network client.
    network: ProtocolNetwork<N>,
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

/// Protocol factory.
///
/// Creates new protocol runner and client.
pub fn protocol<S: StorageBackend, N: NetworkClient, CP: ConfigProvider>(
    storage: S,
    net_client: N,
    cfg_provider: CP,
    rx_shutdown: broadcast::Receiver<()>,
) -> (ProtocolRunner<S, N>, ProtocolClient<S>) {
    let config: ProtocolConfig = cfg_provider.get_config(PROTO_CONFIG_SECTION).unwrap();
    let (tx_mempool, rx_mempool) = mpsc::channel(config.mempool_channel_capacity);
    let (tx_pre_blocks, rx_pre_blocks) = broadcast::channel(config.pre_blocks_bus_capacity);

    let state = ProtocolState::new(storage);
    let network = ProtocolNetwork::new(net_client);

    let runner = ProtocolRunner::new(
        state.clone(),
        network,
        tx_pre_blocks,
        rx_mempool,
        rx_shutdown,
        config,
    );

    let client = ProtocolClient::new(state, rx_pre_blocks, tx_mempool);

    (runner, client)
}
