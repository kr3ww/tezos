// SPDX-FileCopyrightText: 2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

use serde::{Deserialize, Serialize};
use std::net::SocketAddr;

const DEFAULT_BIND_ADDRESS: &'static str = "127.0.0.1:8999";
const DEFAULT_RECV_BUS_CAPACITY: usize = 1024;
const DEFAULT_SEND_BUS_CAPACITY: usize = 1024;
const DEFAULT_RECONNECT_DELAY_MS: u64 = 1000;

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct EznetConfig {
    pub bind_address: SocketAddr,
    pub peer_addresses: Vec<SocketAddr>,
    pub recv_bus_capacity: usize,
    pub send_bus_capacity: usize,
    pub reconnect_delay_ms: u64,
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
