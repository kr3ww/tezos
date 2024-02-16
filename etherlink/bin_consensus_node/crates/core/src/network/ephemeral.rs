use std::collections::HashMap;

use async_trait::async_trait;
use tokio::sync::mpsc::{self, error::TryRecvError};

use crate::router::Router;

use super::{NetworkClient, NetworkError};

#[derive(Debug)]
pub struct EphemeralPeer {
    peer_id: u8,
    send_router: Router<u16, (u8, Vec<u8>)>,
    recv_queues: HashMap<u8, mpsc::Receiver<(u8, Vec<u8>)>>,
}

impl Clone for EphemeralPeer {
    fn clone(&self) -> Self {
        Self {
            peer_id: self.peer_id,
            send_router: self.send_router.clone(),
            recv_queues: HashMap::new(),
        }
    }
}

impl EphemeralPeer {
    pub fn new() -> Self {
        Self {
            peer_id: 0u8,
            send_router: Router::new(),
            recv_queues: HashMap::new(),
        }
    }

    pub fn spawn(&self, peer_id: u8) -> Self {
        Self {
            peer_id,
            send_router: self.send_router.clone(),
            recv_queues: HashMap::new(),
        }
    }
}

#[async_trait]
impl NetworkClient for EphemeralPeer {
    type PeerId = u8;

    fn subscribe(self, topic: u8, queue_size: usize) -> Result<Self, NetworkError> {
        let mut client = self;
        let route = u16::from_be_bytes([client.peer_id, topic]);
        let rx = client
            .send_router
            .add_handler(route, queue_size)
            .map_err(|e| NetworkError::Internal(Box::new(e)))?;
        client.recv_queues.insert(topic, rx);
        Ok(client)
    }

    fn broadcast_bytes(&mut self, topic: u8, message: Vec<u8>) -> Result<usize, NetworkError> {
        self.send_router
            .multicast(
                |route| route.to_be_bytes()[1] == topic,
                (self.peer_id, message),
            )
            .map_err(|err| NetworkError::Internal(Box::new(err)))
    }

    fn send_bytes(
        &mut self,
        topic: u8,
        peer: &Self::PeerId,
        message: Vec<u8>,
    ) -> Result<(), NetworkError> {
        let route = u16::from_be_bytes([peer.clone(), topic]);
        self.send_router
            .unicast(&route, (self.peer_id, message))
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
