// SPDX-FileCopyrightText: 2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

mod cert_key;
mod cert_verifier;
mod client;
mod config;
mod error;
mod manager;
mod peer_id;
mod receiver;
mod sender;

use std::collections::HashMap;

use dsn_core::config::ConfigProvider;
pub use peer_id::PeerId;
use tokio::sync::{broadcast, mpsc};

use crate::config::P2PConfig;

const P2P_SUBJECT_NAME: &'static str = "dsn";
const P2P_CONFIG_SECTION: &'static str = "p2p";

#[derive(Debug)]
pub struct P2PManager {
    config: P2PConfig,
    tx_recv_bus: broadcast::Sender<(PeerId, Vec<u8>)>,
    rx_send_queue: mpsc::Receiver<(Option<PeerId>, Vec<u8>)>,
    tx_send_router: HashMap<PeerId, mpsc::Sender<Vec<u8>>>,
    rx_shutdown: broadcast::Receiver<()>,
}

#[derive(Debug)]
pub struct P2PClient {
    rx_recv_bus: broadcast::Receiver<(PeerId, Vec<u8>)>,
    tx_send_queue: mpsc::Sender<(Option<PeerId>, Vec<u8>)>,
}

pub fn p2p_network<CP: ConfigProvider>(
    cfg_provider: CP,
    rx_shutdown: broadcast::Receiver<()>,
) -> (P2PManager, P2PClient) {
    let config: P2PConfig = cfg_provider.get_config(P2P_CONFIG_SECTION).unwrap();
    let (tx_recv_bus, rx_recv_bus) = broadcast::channel(config.recv_bus_capacity);
    let (tx_send_queue, rx_send_queue) = mpsc::channel(config.send_bus_capacity);

    let manager = P2PManager::new(config, tx_recv_bus, rx_send_queue, rx_shutdown);
    let client = P2PClient::new(rx_recv_bus, tx_send_queue);

    (manager, client)
}
