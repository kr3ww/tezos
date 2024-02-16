// SPDX-FileCopyrightText: 2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

use std::net::SocketAddr;

use dsn_core::router::Router;
use futures::{SinkExt, StreamExt};
use tokio::net::TcpStream;
use tokio_rustls::TlsAcceptor;
use tokio_util::{
    bytes::Bytes,
    codec::{Framed, LengthDelimitedCodec},
};
use tracing::{error, info};

use crate::{config::ReceiverConfig, PeerId};

use super::error::P2PError;

#[derive(Debug)]
pub struct P2PReceiver {
    pub(crate) peer_addr: SocketAddr,
    pub(crate) config: ReceiverConfig,
    pub(crate) tcp_stream: Option<TcpStream>,
    pub(crate) recv_router: Router<u8, (PeerId, Vec<u8>)>,
}

impl P2PReceiver {
    async fn run_inner(&mut self) -> Result<(), P2PError> {
        let mtls_acceptor = TlsAcceptor::from(self.config.server_cfg.clone());
        let tcp_stream = std::mem::take(&mut self.tcp_stream).unwrap();

        let mut mtls_stream = mtls_acceptor.accept(tcp_stream).await?;

        let (_, server_conn) = mtls_stream.get_mut();
        let peer_certificates = server_conn
            .peer_certificates()
            .ok_or(P2PError::ClientCertificateUnavailable)?;
        let peer_id: PeerId = peer_certificates.first().unwrap().try_into()?;

        let (mut tx_replies, mut rx_frames) =
            Framed::new(mtls_stream, LengthDelimitedCodec::new()).split();

        while let Some(frame) = rx_frames.next().await {
            let mut message = frame
                .map_err(|err| P2PError::PeerRecv(self.peer_addr, err))?
                .freeze()
                .to_vec();

            if message.len() > 0 {
                let topic = message.remove(0);

                match self.recv_router.unicast(&topic, (peer_id, message)) {
                    Ok(()) => tx_replies
                        .send(Bytes::from_static(&[]))
                        .await
                        .map_err(|err| P2PError::PeerTxReply(self.peer_addr, err))?,
                    Err(err) => {
                        error!("Failed to deliver the message: {}", err);
                    }
                }
            }
        }
        Ok(())
    }

    #[tracing::instrument]
    pub async fn run(&mut self) -> Result<(), ()> {
        match self.run_inner().await {
            Err(err) => {
                error!("P2P receiver for {} failed with {}", self.peer_addr, err);
                Err(())
            }
            Ok(()) => {
                info!(
                    "P2P receiver for {} terminated (channel closed)",
                    self.peer_addr,
                );
                Ok(())
            }
        }
    }
}
