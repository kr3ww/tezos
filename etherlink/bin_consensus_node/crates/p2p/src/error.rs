// SPDX-FileCopyrightText: 2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

use std::net::SocketAddr;

use dsn_core::router::RouterError;
use tokio::sync::{broadcast, mpsc};
use x509_parser::error::X509Error;

use crate::PeerId;

#[derive(Debug, thiserror::Error)]
pub enum P2PError {
    #[error(transparent)]
    StdIo(#[from] std::io::Error),

    #[error(transparent)]
    AddrParse(#[from] std::net::AddrParseError),

    #[error("Failed to forward message to a sender: {0}")]
    ForwardToSender(#[from] mpsc::error::SendError<Vec<u8>>),

    #[error("Failed to send broadcast message: {0}")]
    BroadcastFromReceiver(#[from] broadcast::error::SendError<(PeerId, Vec<u8>)>),

    #[error("Rustls error: {0}")]
    Rustls(#[from] rustls::Error),

    #[error("Rcgen error: {0}")]
    Rcgen(#[from] rcgen::RcgenError),

    #[error("PKCS8 error: {0}")]
    Pkcs8(#[from] pkcs8::Error),

    #[error("PKCS8 SPKI error: {0}")]
    Pkcs8Spki(#[from] pkcs8::spki::Error),

    #[error("Failed to join tasks: {0}")]
    TokioJoin(#[from] tokio::task::JoinError),

    #[error("X509 certificate parse error: {0}")]
    X509Parser(#[from] x509_parser::nom::Err<X509Error>),

    #[error("Failed to decode from hex: {0}")]
    HexDecode(#[from] hex::FromHexError),

    #[error("Router error: {0}")]
    Router(#[from] RouterError),

    #[error("Failed to recv message from peer {0}: {1}")]
    PeerRecv(SocketAddr, #[source] std::io::Error),

    #[error("Failed to send reply to peer {0}: {1}")]
    PeerTxReply(SocketAddr, #[source] std::io::Error),

    #[error("Failed to send message to peer {0}: {1}")]
    PeerSend(SocketAddr, #[source] std::io::Error),

    #[error("Failed to recv reply from peer {0}: {1}")]
    PeerRxReply(SocketAddr, #[source] std::io::Error),

    #[error("Client TLS certificate cannot be extracted")]
    ClientCertificateUnavailable,

    #[error("Failed to parse private key: invalid size")]
    InvalidCertKeySize,
}

#[derive(thiserror::Error, Debug)]
#[error(transparent)]
pub struct AsStdError(#[from] anyhow::Error);
