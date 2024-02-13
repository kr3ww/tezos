use async_trait::async_trait;
use tokio::sync::broadcast;

use super::{NetworkClient, NetworkError};

const EPHEMERAL_NETWORK_BUS_CAPACITY: usize = 1024;

#[derive(Debug)]
pub struct EphemeralPeer {
    peer_id: u8,
    tx_bus: broadcast::Sender<Message>,
    rx_bus: broadcast::Receiver<Message>,
    rx_shutdown: broadcast::Receiver<()>,
}

#[derive(Debug, Clone)]
struct Message {
    pub sender: u8,
    pub receiver: Option<u8>,
    pub payload: Vec<u8>,
}

impl Clone for EphemeralPeer {
    fn clone(&self) -> Self {
        Self {
            peer_id: self.peer_id,
            tx_bus: self.tx_bus.clone(),
            rx_bus: self.rx_bus.resubscribe(),
            rx_shutdown: self.rx_shutdown.resubscribe(),
        }
    }
}

impl EphemeralPeer {
    pub fn new(rx_shutdown: broadcast::Receiver<()>) -> Self {
        let (tx_bus, rx_bus) = broadcast::channel(EPHEMERAL_NETWORK_BUS_CAPACITY);
        Self {
            peer_id: 0u8,
            tx_bus,
            rx_bus,
            rx_shutdown,
        }
    }

    pub fn connect(&self, peer_id: u8) -> Self {
        Self {
            peer_id,
            tx_bus: self.tx_bus.clone(),
            rx_bus: self.rx_bus.resubscribe(),
            rx_shutdown: self.rx_shutdown.resubscribe(),
        }
    }
}

#[async_trait]
impl NetworkClient for EphemeralPeer {
    type PeerId = u8;

    async fn broadcast(&mut self, message: Vec<u8>) -> Result<(), NetworkError> {
        self.tx_bus
            .send(Message {
                sender: self.peer_id,
                receiver: None,
                payload: message,
            })
            .map_err(|err| NetworkError::Internal(Box::new(err)))
            .map(|_| ())
    }

    async fn send(&mut self, peer: &Self::PeerId, message: Vec<u8>) -> Result<(), NetworkError> {
        self.tx_bus
            .send(Message {
                sender: self.peer_id,
                receiver: Some(peer.clone()),
                payload: message,
            })
            .map_err(|err| NetworkError::Internal(Box::new(err)))
            .map(|_| ())
    }

    async fn recv(&mut self) -> Result<(Self::PeerId, Vec<u8>), NetworkError> {
        tokio::select! {
            res = async {
                loop {
                    let msg = self.rx_bus
                        .recv()
                        .await
                        .map_err(|err| NetworkError::Internal(Box::new(err)))?;

                    match msg.receiver {
                        Some(receiver) if receiver == self.peer_id => {},
                        None => {},
                        _ => continue,
                    }

                    break Ok((msg.sender, msg.payload));
                }
            } => {
                res
            }
            _ = self.rx_shutdown.recv() => {
                Err(NetworkError::ShutdownInProgress)
            }
        }
    }
}
