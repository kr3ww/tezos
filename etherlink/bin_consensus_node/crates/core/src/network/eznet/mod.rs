// SPDX-FileCopyrightText: 2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

pub mod client;
pub mod manager;
mod receiver;
mod sender;

use std::net::SocketAddr;

use serde::{Deserialize, Serialize};
use tokio::sync::broadcast;

use client::EznetClient;
use manager::EznetManager;

use crate::config::ConfigProvider;

const EZNET_CONFIG_SECTION: &'static str = "eznet";
const DEFAULT_BIND_ADDRESS: &'static str = "127.0.0.1:8999";
const DEFAULT_RECV_BUS_CAPACITY: usize = 1024;
const DEFAULT_SEND_BUS_CAPACITY: usize = 1024;
const DEFAULT_RECONNECT_DELAY_MS: u64 = 1000;

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct EznetConfig {
    bind_address: SocketAddr,
    peer_addresses: Vec<SocketAddr>,
    recv_bus_capacity: usize,
    send_bus_capacity: usize,
    reconnect_delay_ms: u64,
}

impl Default for EznetConfig {
    fn default() -> Self {
        Self {
            bind_address: DEFAULT_BIND_ADDRESS.parse().unwrap(),
            peer_addresses: vec![],
            recv_bus_capacity: DEFAULT_RECV_BUS_CAPACITY,
            send_bus_capacity: DEFAULT_SEND_BUS_CAPACITY,
            reconnect_delay_ms: DEFAULT_RECONNECT_DELAY_MS,
        }
    }
}

#[derive(Debug, thiserror::Error)]
pub enum EznetError {
    #[error(transparent)]
    StdIo(#[from] std::io::Error),

    #[error(transparent)]
    AddrParse(#[from] std::net::AddrParseError),

    #[error("Failed to send broadcast message: {0}")]
    BroadcastSend(#[from] broadcast::error::SendError<(SocketAddr, Vec<u8>)>),

    #[error("Failed to recv broadcast message: {0}")]
    BroadcastRecv(#[from] broadcast::error::RecvError),

    #[error("Failed to recv message from peer {0}: {1}")]
    PeerRecv(SocketAddr, #[source] std::io::Error),

    #[error("Failed to send reply to peer {0}: {1}")]
    PeerTxReply(SocketAddr, #[source] std::io::Error),

    #[error("Failed to send message to peer {0}: {1}")]
    PeerSend(SocketAddr, #[source] std::io::Error),

    #[error("Failed to recv reply from peer {0}: {1}")]
    PeerRxReply(SocketAddr, #[source] std::io::Error),
}

pub fn eznet<CP: ConfigProvider>(
    cfg_provider: CP,
    rx_shutdown: broadcast::Receiver<()>,
) -> (EznetManager, EznetClient) {
    let config: EznetConfig = cfg_provider.get_config(EZNET_CONFIG_SECTION).unwrap();
    let (tx_recv_bus, rx_recv_bus) = broadcast::channel(config.recv_bus_capacity);
    let (tx_send_bus, rx_send_bus) = broadcast::channel(config.send_bus_capacity);

    let manager = EznetManager {
        config,
        rx_send_bus,
        tx_recv_bus,
        rx_shutdown,
    };

    let client = EznetClient {
        rx_recv_bus,
        tx_send_bus,
    };

    (manager, client)
}
