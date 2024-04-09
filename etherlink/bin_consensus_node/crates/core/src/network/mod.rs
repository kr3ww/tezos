// SPDX-FileCopyrightText: 2024 ParallelChain Lab
// SPDX-FileCopyrightText: 2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

//! Network client abstractions.

pub mod ephemeral;

use async_trait::async_trait;
use serde::{de::DeserializeOwned, Serialize};

#[derive(Debug, thiserror::Error)]
pub enum NetworkError {
    /// Implement `From<YourErrorType>` for `NetworkError` for convenience.
    #[error("Internal network error: {0}")]
    Internal(#[source] Box<dyn std::error::Error + Send + Sync + 'static>),

    #[error("Failed to encode message: {0}")]
    BinEncode(#[source] Box<bcs::Error>),

    #[error("Failed to decode message: {0}")]
    BinDecode(#[source] Box<bcs::Error>),

    #[error("Shutdown in progress")]
    ShutdownInProgress,

    #[error("Not subscribed to this particular topic: {0}")]
    NotSubscribed(String),

    #[error("No data available")]
    NoData,
}

pub trait Topic {
    fn topic() -> u8;
}

#[async_trait]
pub trait NetworkClient: Clone + std::fmt::Debug + Send + Sync + Sized + 'static {
    type PeerId: Send + Sync;

    /// Subscribe to a particular recv topic.
    fn subscribe(self, topic: u8, queue_size: usize) -> Result<Self, NetworkError>;

    /// Send a raw message to the specified peer.
    fn send_bytes(
        &mut self,
        topic: u8,
        peer: &Self::PeerId,
        message: Vec<u8>,
    ) -> Result<(), NetworkError>;

    /// Send a raw message to all peers.
    fn broadcast_bytes(&mut self, topic: u8, message: Vec<u8>) -> Result<usize, NetworkError>;

    /// Receive a raw message from any peer.
    async fn recv_bytes(&mut self, topic: u8) -> Result<(Self::PeerId, Vec<u8>), NetworkError>;

    /// Receive a raw message from any peer.
    fn try_recv_bytes(&mut self, topic: u8) -> Result<(Self::PeerId, Vec<u8>), NetworkError>;

    /// Send a typed message to all peers.
    fn broadcast<T: Topic + Serialize + Send + Sync>(
        &mut self,
        message: &T,
    ) -> Result<usize, NetworkError> {
        let bytes = bcs::to_bytes(message).map_err(|e| NetworkError::BinEncode(Box::new(e)))?;
        self.broadcast_bytes(T::topic(), bytes)
    }

    /// Send a typed message to the specified peer.
    fn send<T: Topic + Serialize + Send + Sync>(
        &mut self,
        peer: &Self::PeerId,
        message: &T,
    ) -> Result<(), NetworkError> {
        let bytes = bcs::to_bytes(message).map_err(|e| NetworkError::BinEncode(Box::new(e)))?;
        self.send_bytes(T::topic(), peer, bytes)
    }

    /// Receive a typed message from any peer.
    async fn recv<T: Topic + DeserializeOwned>(
        &mut self,
    ) -> Result<(Self::PeerId, T), NetworkError> {
        let (peer, bytes) = self.recv_bytes(T::topic()).await?;
        let message =
            bcs::from_reader(bytes.as_slice()).map_err(|e| NetworkError::BinDecode(Box::new(e)))?;
        Ok((peer, message))
    }

    /// Receive a typed message from any peer.
    fn try_recv<T: Topic + DeserializeOwned>(&mut self) -> Result<(Self::PeerId, T), NetworkError> {
        let (peer, bytes) = self.try_recv_bytes(T::topic())?;
        let message =
            bcs::from_reader(bytes.as_slice()).map_err(|e| NetworkError::BinDecode(Box::new(e)))?;
        Ok((peer, message))
    }
}
