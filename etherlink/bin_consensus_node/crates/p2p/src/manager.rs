// SPDX-FileCopyrightText: 2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

use futures::future::try_join_all;
use tokio::net::TcpListener;
use tokio::{sync::broadcast, task::JoinHandle};
use tracing::{error, info};

use crate::{
    config::P2PConfig, error::P2PError, receiver::P2PReceiver, sender::P2PSender, P2PManager,
    PeerId,
};

impl P2PManager {
    pub fn new(
        config: P2PConfig,
        tx_recv_bus: broadcast::Sender<(PeerId, Vec<u8>)>,
        rx_send_bus: broadcast::Receiver<(Option<PeerId>, Vec<u8>)>,
        rx_shutdown: broadcast::Receiver<()>,
    ) -> Self {
        Self {
            config,
            tx_recv_bus,
            rx_send_bus,
            rx_shutdown,
        }
    }

    async fn run_inner(&mut self) -> Result<(), P2PError> {
        info!("Starting network listener on {}", self.config.bind_address);

        let (recv_cfg, send_cfg_list) = self.config.configure_connections()?;

        let outbound_connections: Vec<JoinHandle<()>> = send_cfg_list
            .into_iter()
            .map(|config| {
                let mut sender = P2PSender {
                    config,
                    rx_send_bus: self.rx_send_bus.resubscribe(),
                };
                tokio::spawn(async move { sender.run().await })
            })
            .collect();

        let listener = TcpListener::bind(&self.config.bind_address).await?;

        loop {
            tokio::select! {
                res = listener.accept() => {
                    let (tcp_stream, peer_addr) = res?;
                    let mut receiver = P2PReceiver {
                        tcp_stream: Some(tcp_stream),
                        peer_addr,
                        config: recv_cfg.clone(),
                        tx_recv_bus: self.tx_recv_bus.clone()
                    };
                    tokio::spawn(async move { receiver.run().await });
                }
                _ = self.rx_shutdown.recv() => break
            }
        }

        let _ = try_join_all(outbound_connections).await?;

        Ok(())
    }

    pub async fn run(&mut self) -> Result<(), ()> {
        match self.run_inner().await {
            Err(err) => {
                error!("P2P network manager failed with {}", err);
                Err(())
            }
            Ok(()) => {
                info!("P2P network manager terminated");
                Ok(())
            }
        }
    }
}
