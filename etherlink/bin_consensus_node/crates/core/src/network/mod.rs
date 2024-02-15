// SPDX-FileCopyrightText: 2024 ParallelChain Lab
// SPDX-FileCopyrightText: 2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

//! Network client abstraction.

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
}

#[async_trait]
pub trait NetworkClient: std::fmt::Debug + Send + Sync + Clone + 'static {
    type PeerId: Send + Sync;

    /// Send a raw message to the specified peer.
    async fn send_bytes(
        &mut self,
        peer: Option<&Self::PeerId>,
        message: Vec<u8>,
    ) -> Result<(), NetworkError>;

    /// Receive a raw message from any peer.
    async fn recv_bytes(&mut self) -> Result<(Self::PeerId, Vec<u8>), NetworkError>;

    /// Send a typed message to all peers.
    async fn broadcast<T: Serialize + Send + Sync>(
        &mut self,
        message: &T,
    ) -> Result<(), NetworkError> {
        let bytes = bcs::to_bytes(message).map_err(|e| NetworkError::BinEncode(Box::new(e)))?;
        self.send_bytes(None, bytes).await
    }

    /// Send a typed message to the specified peer.
    async fn send<T: Serialize + Send + Sync>(
        &mut self,
        peer: &Self::PeerId,
        message: &T,
    ) -> Result<(), NetworkError> {
        let bytes = bcs::to_bytes(message).map_err(|e| NetworkError::BinEncode(Box::new(e)))?;
        self.send_bytes(Some(peer), bytes).await
    }

    /// Receive a typed message from any peer.
    async fn recv<T: DeserializeOwned>(&mut self) -> Result<(Self::PeerId, T), NetworkError> {
        let (peer, bytes) = self.recv_bytes().await?;
        let message =
            bcs::from_reader(bytes.as_slice()).map_err(|e| NetworkError::BinDecode(Box::new(e)))?;
        Ok((peer, message))
    }
}
