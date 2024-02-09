// SPDX-FileCopyrightText: 2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

use std::net::SocketAddr;
use tokio::sync::broadcast;

#[derive(Debug, thiserror::Error)]
pub enum EznetError {
    #[error(transparent)]
    StdIo(#[from] std::io::Error),

    #[error(transparent)]
    AddrParse(#[from] std::net::AddrParseError),

    #[error("Failed to send broadcast message: {0}")]
    BroadcastSend(#[from] broadcast::error::SendError<(SocketAddr, Vec<u8>)>),

    #[error("Failed to recv broadcast message: {0}")]
    BroadcastRecv(#[from] broadcast::error::RecvError),

    #[error("Failed to recv message from peer {0}: {1}")]
    PeerRecv(SocketAddr, #[source] std::io::Error),

    #[error("Failed to send reply to peer {0}: {1}")]
    PeerTxReply(SocketAddr, #[source] std::io::Error),

    #[error("Failed to send message to peer {0}: {1}")]
    PeerSend(SocketAddr, #[source] std::io::Error),

    #[error("Failed to recv reply from peer {0}: {1}")]
    PeerRxReply(SocketAddr, #[source] std::io::Error),
}
