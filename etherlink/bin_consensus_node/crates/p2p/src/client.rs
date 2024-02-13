// SPDX-FileCopyrightText: 2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

use async_trait::async_trait;
use tokio::sync::broadcast;

use dsn_core::network::{NetworkClient, NetworkError};

use crate::{P2PClient, PeerId};

impl P2PClient {
    pub fn new(
        rx_recv_bus: broadcast::Receiver<(PeerId, Vec<u8>)>,
        tx_send_bus: broadcast::Sender<(Option<PeerId>, Vec<u8>)>,
    ) -> Self {
        Self {
            rx_recv_bus,
            tx_send_bus,
        }
    }
}

impl Clone for P2PClient {
    fn clone(&self) -> Self {
        Self {
            rx_recv_bus: self.rx_recv_bus.resubscribe(),
            tx_send_bus: self.tx_send_bus.clone(),
        }
    }
}

#[async_trait]
impl NetworkClient for P2PClient {
    type PeerId = PeerId;

    async fn broadcast(&mut self, message: Vec<u8>) -> Result<(), NetworkError> {
        self.tx_send_bus
            .send((None, message))
            .map_err(|err| NetworkError::Internal(Box::new(err)))
            .map(|_| ())
    }

    async fn send(&mut self, peer: &Self::PeerId, message: Vec<u8>) -> Result<(), NetworkError> {
        self.tx_send_bus
            .send((Some(peer.clone()), message))
            .map_err(|err| NetworkError::Internal(Box::new(err)))
            .map(|_| ())
    }

    async fn recv(&mut self) -> Result<(Self::PeerId, Vec<u8>), NetworkError> {
        self.rx_recv_bus
            .recv()
            .await
            .map_err(|err| NetworkError::Internal(Box::new(err)))
    }
}
