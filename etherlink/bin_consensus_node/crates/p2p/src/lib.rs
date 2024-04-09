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

use dsn_core::router::Router;
pub use peer_id::PeerId;
use tokio::sync::{broadcast, mpsc};

use crate::config::P2PConfig;

const P2P_SUBJECT_NAME: &'static str = "dsn";
const P2P_CONFIG_SECTION: &'static str = "p2p";

#[derive(Debug)]
pub struct P2PManager {
    config: P2PConfig,
    rx_shutdown: broadcast::Receiver<()>,
    send_router: Router<PeerId, (u8, Vec<u8>)>,
    recv_router: Router<u8, (PeerId, Vec<u8>)>,
}

#[derive(Debug)]
pub struct P2PClient {
    send_router: Router<PeerId, (u8, Vec<u8>)>,
    recv_router: Router<u8, (PeerId, Vec<u8>)>,
    recv_queues: HashMap<u8, mpsc::Receiver<(PeerId, Vec<u8>)>>,
}
