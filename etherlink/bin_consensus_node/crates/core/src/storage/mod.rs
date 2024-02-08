// SPDX-FileCopyrightText: 2024 ParallelChain Lab
// SPDX-FileCopyrightText: 2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: Apache 2.0
// SPDX-License-Identifier: MIT

//! Storage backend abstraction.
//! Inspired by https://github.com/parallelchain-io/hotstuff_rs
//!
//! Provides an eventually consistent thread safe hash map interface.
//! Multiple non-blocking readers and an exclusive writer are allowed.
//!
//! This is a convenient intermediate abstraction between typed app-specific stores
//! and raw storage backends (good fit for rocksdb, mdbx, lmdb).
//!
//! The key is that it doesn't try to be generic but optimizes for a scenario
//! when you have very few (single per scope) writers and multiple concurrent readers.
//!
//! This interface also restricts the way you can access the storage. You can either:
//!     1. Perform point-in-time reads (aka snapshot, aka read-only transaction)
//!     2. Do batch writes (multiple inserts and deletes)
//!
//! It is also assumed that the underlying backend supports logical sharding allowing
//! to perform scoped writes and reads (aka column families, aka tables, aka databases).
//!
//! Although this is blocking IO it should not be a problem for embedded storage backends.
//! Readers are non-blocking and writers acquire lock only for a short time span required
//! to store batched changes.

#[cfg(feature = "storage")]
pub mod ephemeral;

/// An abstraction over the particular storage backend error type.
/// Can be extended to address special cases that require typed error
/// propagation and handling downstream.
#[derive(Debug, thiserror::Error)]
pub enum StorageError {
    /// Implement `From<YourErrorType>` for `StorageError` for convenience.
    #[error("Internal storage error: {0}")]
    Internal(#[source] Box<dyn std::error::Error + Send + Sync + 'static>),
}

/// Snapshot is a point-in-time view on the state, i.e. you can do
/// multiple consistent reads while the snapshot is in the scope.
///
/// An open snapshot does not block other readers or writers in
/// other threads. Still you have to drop the snapshot in order to
/// be able to write to the storage (return borrowed storage).
///
/// Although it's OK to yield while there's an open snapshot, it's
/// generally no recommended, as it might increase memory consumption.
pub trait Snapshot {
    fn get(&self, scope: &'static str, key: &[u8]) -> Result<Option<Vec<u8>>, StorageError>;
}

/// Write batch is basically a convenient helper for aggregating
/// multiple changes (inserts or removals). Non-blocking.
pub trait WriteBatch: Default {
    fn insert(
        &mut self,
        scope: &'static str,
        key: &[u8],
        value: Vec<u8>,
    ) -> Result<(), StorageError>;
    fn remove(&mut self, scope: &'static str, key: &[u8]) -> Result<(), StorageError>;
}

/// A particular storage backend implementing this trait.
/// must allow cloning to be usable across multiple threads.
pub trait StorageBackend: std::fmt::Debug + Send + Sync + Clone + 'static {
    type Snapshot<'a>: Snapshot + 'a;
    type WriteBatch: WriteBatch;

    /// Create a new snapshot
    fn snapshot(&self) -> Result<Self::Snapshot<'_>, StorageError>;

    /// Write batch atomically
    fn write(&mut self, batch: Self::WriteBatch) -> Result<(), StorageError>;

    /// Create a new batch
    fn batch() -> Self::WriteBatch {
        Self::WriteBatch::default()
    }
}
