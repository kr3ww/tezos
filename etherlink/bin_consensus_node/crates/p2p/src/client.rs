// SPDX-FileCopyrightText: 2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

use std::collections::HashMap;

use async_trait::async_trait;

use dsn_core::{
    network::{NetworkClient, NetworkError},
    router::Router,
};
use tokio::sync::mpsc::error::TryRecvError;

use crate::{P2PClient, PeerId};

impl P2PClient {
    pub fn new(
        send_router: Router<PeerId, (u8, Vec<u8>)>,
        recv_router: Router<u8, (PeerId, Vec<u8>)>,
    ) -> Self {
        Self {
            send_router,
            recv_router,
            recv_queues: HashMap::new(),
        }
    }
}

impl Clone for P2PClient {
    fn clone(&self) -> Self {
        Self {
            send_router: self.send_router.clone(),
            recv_router: self.recv_router.clone(),
            recv_queues: HashMap::new(),
        }
    }
}

#[async_trait]
impl NetworkClient for P2PClient {
    type PeerId = PeerId;

    fn subscribe(self, topic: u8, queue_size: usize) -> Result<Self, NetworkError> {
        let mut client = self;
        let rx = client
            .recv_router
            .add_handler(topic, queue_size)
            .map_err(|e| NetworkError::Internal(Box::new(e)))?;
        client.recv_queues.insert(topic, rx);
        Ok(client)
    }

    fn broadcast_bytes(&mut self, topic: u8, message: Vec<u8>) -> Result<usize, NetworkError> {
        self.send_router
            .broadcast((topic, message))
            .map_err(|err| NetworkError::Internal(Box::new(err)))
    }

    fn send_bytes(
        &mut self,
        topic: u8,
        peer: &Self::PeerId,
        message: Vec<u8>,
    ) -> Result<(), NetworkError> {
        self.send_router
            .unicast(peer, (topic, message))
            .map_err(|err| NetworkError::Internal(Box::new(err)))
    }

    async fn recv_bytes(&mut self, topic: u8) -> Result<(Self::PeerId, Vec<u8>), NetworkError> {
        self.recv_queues
            .get_mut(&topic)
            .ok_or_else(|| NetworkError::NotSubscribed(topic.to_string()))?
            .recv()
            .await
            .ok_or(NetworkError::ShutdownInProgress)
    }

    fn try_recv_bytes(&mut self, topic: u8) -> Result<(Self::PeerId, Vec<u8>), NetworkError> {
        self.recv_queues
            .get_mut(&topic)
            .ok_or_else(|| NetworkError::NotSubscribed(topic.to_string()))?
            .try_recv()
            .map_err(|err| match err {
                TryRecvError::Disconnected => NetworkError::ShutdownInProgress,
                TryRecvError::Empty => NetworkError::NoData,
            })
    }
}
