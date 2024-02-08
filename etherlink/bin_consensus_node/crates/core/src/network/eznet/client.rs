// SPDX-FileCopyrightText: 2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

use async_trait::async_trait;
use std::net::SocketAddr;
use tokio::sync::broadcast;

use crate::network::{NetworkClient, NetworkError};

#[derive(Debug)]
pub struct EznetClient {
    pub(super) rx_recv_bus: broadcast::Receiver<(SocketAddr, Vec<u8>)>,
    pub(super) tx_send_bus: broadcast::Sender<(Option<SocketAddr>, Vec<u8>)>,
}

impl Clone for EznetClient {
    fn clone(&self) -> Self {
        Self {
            rx_recv_bus: self.rx_recv_bus.resubscribe(),
            tx_send_bus: self.tx_send_bus.clone(),
        }
    }
}

#[async_trait]
impl NetworkClient for EznetClient {
    type PeerId = SocketAddr;

    async fn broadcast(&mut self, message: Vec<u8>) -> Result<(), NetworkError> {
        self.tx_send_bus
            .send((None, message))
            .map_err(|err| NetworkError::Internal(Box::new(err)))
            .map(|_| ())
    }

    async fn send(&mut self, peer: &SocketAddr, message: Vec<u8>) -> Result<(), NetworkError> {
        self.tx_send_bus
            .send((Some(peer.clone()), message))
            .map_err(|err| NetworkError::Internal(Box::new(err)))
            .map(|_| ())
    }

    async fn recv(&mut self) -> Result<(SocketAddr, Vec<u8>), NetworkError> {
        self.rx_recv_bus
            .recv()
            .await
            .map_err(|err| NetworkError::Internal(Box::new(err)))
    }
}
