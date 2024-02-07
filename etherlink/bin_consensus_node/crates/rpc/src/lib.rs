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

use dsn_core::api::DsnApi;
pub use error::RpcError;
use serde::{Deserialize, Serialize};
use tokio::sync::broadcast;

pub const DEFAULT_RPC_SERVER_HOST: &str = "127.0.0.1";
pub const DEFAULT_RPC_SERVER_PORT: u16 = 8998;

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
    host: String,
    port: u16,
}

impl Default for RpcConfig {
    fn default() -> Self {
        Self {
            host: DEFAULT_RPC_SERVER_HOST.into(),
            port: DEFAULT_RPC_SERVER_PORT,
        }
    }
}
