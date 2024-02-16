// SPDX-FileCopyrightText: 2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

//! Protocol specific errors.

use dsn_core::{api::ApiError, network::NetworkError, storage::StorageError, types::Transaction};
use tokio::sync::{broadcast, mpsc};

use crate::messages::{SmrMessage, SyncResponse};

#[derive(Debug, thiserror::Error)]
pub enum ProtocolError {
    #[error("Failed to forward transaction: {0}")]
    TransactionSend(#[from] mpsc::error::SendError<Transaction>),

    #[error("Failed to forward SMR message: {0}")]
    SmrMessageSend(#[from] mpsc::error::SendError<SmrMessage>),

    #[error("Failed to forward sync response: {0}")]
    SyncResponseSend(#[from] mpsc::error::SendError<SyncResponse>),

    #[error("Storage backend error: {0}")]
    StorageBackend(#[from] StorageError),

    #[error("Network client error: {0}")]
    NetworkClient(#[from] NetworkError),

    #[error("BCS encoding error: {0}")]
    BcsEncoding(#[from] bcs::Error),

    #[error("Failed to join task: {0}")]
    JoinTask(#[from] tokio::task::JoinError),

    #[error("Latest pre-block header not found")]
    MissingPreBlockHead,

    #[error("Pre-block #{0} not found")]
    PreBlockNotFound(u64),

    #[error("BCS encoding error: {0}")]
    BroadcastTryRecv(#[from] broadcast::error::TryRecvError),
}

impl From<ProtocolError> for ApiError {
    fn from(value: ProtocolError) -> Self {
        match value {
            ProtocolError::PreBlockNotFound(_) => Self::ItemNotFound,
            err => Self::Internal(Box::new(err)),
        }
    }
}
