// SPDX-FileCopyrightText: 2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

//! DSN API trait.
//!
//! This is the public interface that has to be implemented
//! by the local protocol clients.
//!
//! It allows to decouple remote clients (e.g. RPC users) from
//! the particular protocol, storage, network backends.

use crate::types::{PreBlock, PreBlockHeader, Transaction};
use async_trait::async_trait;

/// An abstraction over the particular protocol error type.
/// Can be extended to address special cases that require typed error
/// propagation and handling downstream.
#[derive(Debug, thiserror::Error)]
pub enum ApiError {
    /// Implement `From<YourErrorType>` for `ApiError` for convenience.
    #[error("Internal API error: {0}")]
    Internal(#[source] Box<dyn std::error::Error + Send + Sync + 'static>),

    /// Special error type indicating that the node is about to stop.
    #[error("Shutdown in progress")]
    ShutdownInProgress,

    /// Use this error variant if you want the RPC to return 404.
    #[error("Item not found")]
    ItemNotFound,

    /// Use this error to indicate that the client is not synced.
    #[error("Out of sync")]
    OutOfSync,
}

/// A particular protocol client implementing DSN API
/// must allow cloning to be usable across multiple threads.
#[async_trait]
pub trait DsnApi: std::fmt::Debug + Clone + Sync + Send + 'static {
    /// Send transaction to the DSN.
    ///
    /// Best effort broadcast is used, successful return does not guarantee inclusion.
    async fn submit_transaction(&self, transaction: Transaction) -> Result<(), ApiError>;

    /// Get the latest known pre-block header.
    async fn get_pre_blocks_head(&self) -> Result<PreBlockHeader, ApiError>;

    /// Get a range of pre-blocks starting from `from_id` (including that one)
    /// and return no more than `max_cont` items.
    ///
    /// Returns `ApiError::ItemNotFound` error if pre-block with ID `from_id`
    /// does not exist (yet).
    async fn get_pre_blocks(
        &self,
        from_id: u64,
        max_count: usize,
    ) -> Result<Vec<PreBlock>, ApiError>;

    /// Get next pre-block from the internal queue maintained by the client.
    /// If the queue is empty will wait (indefinitely) till a new pre-block is available.
    ///
    /// Returns `ApiError::OutOfSync` error client does not have the very
    /// recent pre-block(s).
    async fn next_pre_block(&mut self) -> Result<PreBlock, ApiError>;

    /// Clear the internal queue (might be useful when syncing from scratch).
    async fn clear_queue(&mut self) -> Result<(), ApiError>;
}
