// SPDX-FileCopyrightText: 2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

mod client;
mod config;
mod error;
mod manager;
mod receiver;
mod sender;

use std::net::SocketAddr;
use tokio::sync::broadcast;

use crate::config::ConfigProvider;

use self::config::EznetConfig;

const EZNET_CONFIG_SECTION: &'static str = "eznet";

#[derive(Debug)]
pub struct EznetManager {
    pub(super) config: EznetConfig,
    pub(super) tx_recv_bus: broadcast::Sender<(SocketAddr, Vec<u8>)>,
    pub(super) rx_send_bus: broadcast::Receiver<(Option<SocketAddr>, Vec<u8>)>,
    pub(super) rx_shutdown: broadcast::Receiver<()>,
}

#[derive(Debug)]
pub struct EznetClient {
    pub(super) rx_recv_bus: broadcast::Receiver<(SocketAddr, Vec<u8>)>,
    pub(super) tx_send_bus: broadcast::Sender<(Option<SocketAddr>, Vec<u8>)>,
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
