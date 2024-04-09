// SPDX-FileCopyrightText: 2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

use futures::{SinkExt, StreamExt};
use rustls_pki_types::ServerName;
use std::time::Duration;
use tokio::{net::TcpStream, sync::mpsc};
use tokio_rustls::TlsConnector;
use tokio_util::{
    bytes::Bytes,
    codec::{Framed, LengthDelimitedCodec},
};
use tracing::{info, warn};

use crate::{config::SenderConfig, P2P_SUBJECT_NAME};

use super::error::P2PError;

#[derive(Debug)]
pub struct P2PSender {
    pub(crate) config: SenderConfig,
    pub(crate) send_queue: mpsc::Receiver<(u8, Vec<u8>)>,
}

impl P2PSender {
    async fn run_inner(&mut self) -> Result<(), P2PError> {
        let mtls_connector = TlsConnector::from(self.config.client_cfg.clone());
        let network_name = ServerName::try_from(P2P_SUBJECT_NAME).unwrap();

        let tcp_stream = TcpStream::connect(self.config.peer.address).await?;
        let mtls_stream = mtls_connector.connect(network_name, tcp_stream).await?;

        let (mut tx_frames, mut rx_replies) =
            Framed::new(mtls_stream, LengthDelimitedCodec::new()).split();
        info!(
            "Outgoing connection established with {:?}",
            self.config.peer
        );

        loop {
            // Check if there are any new messages to send or if we get an ACK for messages we already sent.
            tokio::select! {
                request = self.send_queue.recv() => {
                    match request {
                        Some((topic, mut message)) => {
                            message.insert(0, topic);
                            if let Err(err) = tx_frames.send(Bytes::from(message)).await {
                                return Err(P2PError::PeerSend(self.config.peer.address, err));
                            }
                        },
                        None => {
                            info!("Send queue is dropped, terminating");
                            return Ok(())
                        },
                    }
                },
                reply = rx_replies.next() => {
                    match reply {
                        Some(Ok(_)) => {
                            // TODO: measure RTT
                        },
                        Some(Err(err)) => {
                            return Err(P2PError::PeerRxReply(self.config.peer.address, err));
                        }
                        None => {
                            // Channel dropped
                            return Ok(())
                        }
                    }
                },
            }
        }
    }

    #[tracing::instrument]
    pub async fn run(&mut self) {
        loop {
            match self.run_inner().await {
                Err(err) => {
                    warn!(
                        "P2P sender for {:?} failed with {} (reconnecting after {} ms)",
                        self.config.peer, err, self.config.reconnect_delay_ms
                    );
                    tokio::time::sleep(Duration::from_millis(self.config.reconnect_delay_ms)).await;
                }
                Ok(()) => {
                    info!(
                        "P2P sender for {:?} terminated (channel closed)",
                        self.config.peer
                    );
                    return;
                }
            }
        }
    }
}
