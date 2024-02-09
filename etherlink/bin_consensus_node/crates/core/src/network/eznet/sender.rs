// SPDX-FileCopyrightText: 2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

use futures::{SinkExt, StreamExt};
use std::{net::SocketAddr, time::Duration};
use tokio::{net::TcpStream, sync::broadcast};
use tokio_util::{
    bytes::Bytes,
    codec::{Framed, LengthDelimitedCodec},
};
use tracing::{info, warn};

use super::{error::EznetError, EznetConfig};

#[derive(Debug)]
pub struct EznetSender {
    pub(super) config: EznetConfig,
    pub(super) peer_addr: SocketAddr,
    pub(super) rx_send_bus: broadcast::Receiver<(Option<SocketAddr>, Vec<u8>)>,
    pub(super) rx_shutdown: broadcast::Receiver<()>,
}

impl EznetSender {
    fn is_applicable(&self, peer_addr: Option<SocketAddr>) -> bool {
        match peer_addr {
            Some(value) => value == self.peer_addr,
            None => true, // broadcast
        }
    }

    async fn run_inner(&mut self) -> Result<(), EznetError> {
        let stream = TcpStream::connect(self.peer_addr).await?;
        let (mut tx_frames, mut rx_replies) =
            Framed::new(stream, LengthDelimitedCodec::new()).split();
        info!("Outgoing connection established with {}", self.peer_addr);

        loop {
            // Check if there are any new messages to send or if we get an ACK for messages we already sent.
            tokio::select! {
                request = self.rx_send_bus.recv() => {
                    match request {
                        Ok((peer_addr, message)) if self.is_applicable(peer_addr) => {
                            if let Err(err) = tx_frames.send(Bytes::from(message)).await {
                                return Err(EznetError::PeerSend(self.peer_addr, err));
                            }
                        },
                        Err(broadcast::error::RecvError::Lagged(_)) => {
                            warn!("Broadcast recv channel lagged (resubscribing)");
                            self.rx_send_bus = self.rx_send_bus.resubscribe();
                        },
                        Err(broadcast::error::RecvError::Closed) => {
                            return Ok(())
                        },
                        _ => {},
                    }
                },
                reply = rx_replies.next() => {
                    match reply {
                        Some(Ok(_)) => {
                            // TODO: measure RTT
                        },
                        Some(Err(err)) => {
                            return Err(EznetError::PeerRxReply(self.peer_addr, err));
                        }
                        None => {
                            // Channel dropped
                            return Ok(())
                        }
                    }
                },
                _ = self.rx_shutdown.recv() => {
                    return Ok(())
                }
            }
        }
    }

    #[tracing::instrument]
    pub async fn run(&mut self) {
        loop {
            match self.run_inner().await {
                Err(err) => {
                    warn!(
                        "Eznet sender for {} failed with {} (reconnecting after {} ms)",
                        self.config.reconnect_delay_ms, self.peer_addr, err
                    );
                    tokio::time::sleep(Duration::from_millis(self.config.reconnect_delay_ms)).await;
                }
                Ok(()) => {
                    info!(
                        "Eznet sender for {} terminated (channel closed)",
                        self.peer_addr
                    );
                    return;
                }
            }
        }
    }
}
