// SPDX-FileCopyrightText: 2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

use dsn_core::config::ConfigProvider;
use dsn_core::router::Router;
use futures::future::try_join_all;
use tokio::net::TcpListener;
use tokio::{sync::broadcast, task::JoinHandle};
use tracing::{error, info};

use crate::{
    config::P2PConfig, error::P2PError, receiver::P2PReceiver, sender::P2PSender, P2PManager,
};
use crate::{P2PClient, P2P_CONFIG_SECTION};

impl P2PManager {
    pub fn new(config: P2PConfig, rx_shutdown: broadcast::Receiver<()>) -> Self {
        Self {
            config,
            rx_shutdown,
            send_router: Router::new(),
            recv_router: Router::new(),
        }
    }

    pub fn from_config<CP: ConfigProvider>(
        cfg_provider: CP,
        rx_shutdown: broadcast::Receiver<()>,
    ) -> Self {
        let config: P2PConfig = cfg_provider.get_config(P2P_CONFIG_SECTION).unwrap();
        Self::new(config, rx_shutdown)
    }

    pub fn client(&self) -> P2PClient {
        P2PClient::new(self.send_router.clone(), self.recv_router.clone())
    }

    async fn run_inner(&mut self) -> Result<(), P2PError> {
        info!("Starting network listener on {}", self.config.bind_address);

        let (recv_cfg, send_cfg_list) = self.config.init_mtls()?;

        let mut outbound_connections: Vec<JoinHandle<()>> = Vec::with_capacity(send_cfg_list.len());
        for config in send_cfg_list {
            let send_queue = self
                .send_router
                .add_handler(config.peer.id, self.config.send_bus_capacity)?;

            let mut sender = P2PSender { config, send_queue };
            let connection = tokio::spawn(async move { sender.run().await });
            outbound_connections.push(connection);
        }

        let listener = TcpListener::bind(&self.config.bind_address).await?;

        loop {
            tokio::select! {
                Ok((tcp_stream, peer_addr)) = listener.accept() => {
                    let mut receiver = P2PReceiver {
                        tcp_stream: Some(tcp_stream),
                        peer_addr,
                        config: recv_cfg.clone(),
                        recv_router: self.recv_router.clone(),
                    };
                    tokio::spawn(async move { receiver.run().await });
                },
                _ = self.rx_shutdown.recv() => break,
            }
        }

        // Drop all channels and wait until outbound sender queues are drained.
        self.send_router.clear()?;
        self.recv_router.clear()?;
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
