// SPDX-FileCopyrightText: 2024 ParallelChain Lab
// SPDX-FileCopyrightText: 2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

//! Network client abstraction.

pub mod ephemeral;

use async_trait::async_trait;

#[derive(Debug, thiserror::Error)]
pub enum NetworkError {
    /// Implement `From<YourErrorType>` for `NetworkError` for convenience.
    #[error("Internal network error: {0}")]
    Internal(#[source] Box<dyn std::error::Error + Send + Sync + 'static>),

    #[error("Shutdown in progress")]
    ShutdownInProgress,
}

#[async_trait]
pub trait NetworkClient: std::fmt::Debug + Send + Sync + Clone + 'static {
    type PeerId;

    /// Send a message to all peers.
    async fn broadcast(&mut self, message: Vec<u8>) -> Result<(), NetworkError>;

    /// Send a message to the specified peer.
    async fn send(&mut self, peer: &Self::PeerId, message: Vec<u8>) -> Result<(), NetworkError>;

    /// Receive a message from any peer.
    async fn recv(&mut self) -> Result<(Self::PeerId, Vec<u8>), NetworkError>;
}
