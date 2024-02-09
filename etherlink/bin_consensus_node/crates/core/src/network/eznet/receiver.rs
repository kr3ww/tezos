// SPDX-FileCopyrightText: 2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

use futures::{
    stream::{SplitSink, SplitStream},
    SinkExt, StreamExt,
};
use std::net::SocketAddr;
use tokio::{net::TcpStream, sync::broadcast};
use tokio_util::{
    bytes::Bytes,
    codec::{Framed, LengthDelimitedCodec},
};
use tracing::{error, info};

use super::error::EznetError;

#[derive(Debug)]
pub struct EznetReceiver {
    peer_addr: SocketAddr,
    rx_frames: SplitStream<Framed<TcpStream, LengthDelimitedCodec>>,
    tx_replies: SplitSink<Framed<TcpStream, LengthDelimitedCodec>, Bytes>,
    tx_recv_bus: broadcast::Sender<(SocketAddr, Vec<u8>)>,
}

impl EznetReceiver {
    pub fn new(
        peer_addr: SocketAddr,
        socket: TcpStream,
        tx_recv_bus: broadcast::Sender<(SocketAddr, Vec<u8>)>,
    ) -> Self {
        let (tx_replies, rx_frames) = Framed::new(socket, LengthDelimitedCodec::new()).split();
        Self {
            peer_addr,
            rx_frames,
            tx_replies,
            tx_recv_bus,
        }
    }

    async fn run_inner(&mut self) -> Result<(), EznetError> {
        while let Some(frame) = self.rx_frames.next().await {
            let message = frame
                .map_err(|err| EznetError::PeerRecv(self.peer_addr, err))?
                .freeze()
                .to_vec();
            self.tx_recv_bus.send((self.peer_addr, message))?;
            self.tx_replies
                .send(Bytes::from_static(&[]))
                .await
                .map_err(|err| EznetError::PeerTxReply(self.peer_addr, err))?;
        }
        Ok(())
    }

    #[tracing::instrument]
    pub async fn run(&mut self) -> Result<(), ()> {
        match self.run_inner().await {
            Err(err) => {
                error!("Eznet receiver for {} failed with {}", self.peer_addr, err);
                Err(())
            }
            Ok(()) => {
                info!(
                    "Eznet receiver for {} terminated (channel closed)",
                    self.peer_addr
                );
                Ok(())
            }
        }
    }
}
