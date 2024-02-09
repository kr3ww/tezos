// SPDX-FileCopyrightText: 2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

//! DSN RPC server and client.
//!
//! Intended for local use by sequencer nodes,
//! i.e. both sequencer and consensus nodes are operated by a single entity.
//!
//! Assumes mutual trust:
//!     - Consensus node trusts sequencer node to submit pre-validated
//!       transactions and to protect from spam;
//!     - Sequencer node trusts consensus node to provide pre-blocks
//!       that have been attested by the quorum.

/// Auto-generated Tonic bindings for the DSN protobuf spec.
pub mod proto {
    tonic::include_proto!("dsn");
}

pub mod error;
pub mod rpc_server;

mod dsn_service;
mod live_query;
mod primitives_cast;

use std::net::SocketAddr;

use dsn_core::{api::DsnApi, config::ConfigProvider};
pub use error::RpcError;
use serde::{Deserialize, Serialize};
use tokio::sync::broadcast;

pub const RPC_CONFIG_SECTION: &'static str = "rpc";
pub const DEFAULT_RPC_SERVER_ADDRESS: &str = "127.0.0.1:8998";

/// A singleton for spawning main RPC server thread.
#[derive(Debug)]
pub struct RpcServer<Client: DsnApi> {
    /// RPC server configuration.
    config: RpcConfig,
    /// Local protocol client.
    client: Client,
    /// Shutdown receiver.
    rx_shutdown: broadcast::Receiver<()>,
}

/// RPC server configuration.
#[derive(Debug, Serialize, Deserialize)]
pub struct RpcConfig {
    bind_address: SocketAddr,
}

impl Default for RpcConfig {
    fn default() -> Self {
        Self {
            bind_address: DEFAULT_RPC_SERVER_ADDRESS.parse().unwrap(),
        }
    }
}

pub fn rpc<Client: DsnApi, CP: ConfigProvider>(
    client: Client,
    cfg_provider: CP,
    rx_shutdown: broadcast::Receiver<()>,
) -> RpcServer<Client> {
    let config: RpcConfig = cfg_provider.get_config(RPC_CONFIG_SECTION).unwrap();
    RpcServer::new(client, config, rx_shutdown)
}
