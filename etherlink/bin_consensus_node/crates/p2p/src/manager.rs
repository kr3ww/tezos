// SPDX-FileCopyrightText: 2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

use std::collections::HashMap;
use std::net::SocketAddr;

use futures::future::try_join_all;
use tokio::net::{TcpListener, TcpStream};
use tokio::{
    sync::{broadcast, mpsc},
    task::JoinHandle,
};
use tracing::{error, info, warn};

use crate::config::{ReceiverConfig, SenderConfig};
use crate::{
    config::P2PConfig, error::P2PError, receiver::P2PReceiver, sender::P2PSender, P2PManager,
    PeerId,
};

impl P2PManager {
    pub fn new(
        config: P2PConfig,
        tx_recv_bus: broadcast::Sender<(PeerId, Vec<u8>)>,
        rx_send_queue: mpsc::Receiver<(Option<PeerId>, Vec<u8>)>,
        rx_shutdown: broadcast::Receiver<()>,
    ) -> Self {
        Self {
            config,
            tx_recv_bus,
            rx_send_queue,
            rx_shutdown,
            tx_send_router: HashMap::new(),
        }
    }

    fn spawn_sender(&mut self, config: SenderConfig) -> JoinHandle<()> {
        let (tx_send_queue, rx_send_queue) = mpsc::channel(self.config.send_bus_capacity);
        self.tx_send_router
            .insert(config.peer.id.clone(), tx_send_queue);
        let mut sender = P2PSender {
            config,
            rx_send_queue,
        };
        tokio::spawn(async move { sender.run().await })
    }

    fn spawn_receiver(
        &mut self,
        config: ReceiverConfig,
        request: std::io::Result<(TcpStream, SocketAddr)>,
    ) -> Result<(), P2PError> {
        let (tcp_stream, peer_addr) = request?;
        let mut receiver = P2PReceiver {
            tcp_stream: Some(tcp_stream),
            peer_addr,
            config,
            tx_recv_bus: self.tx_recv_bus.clone(),
        };
        tokio::spawn(async move { receiver.run().await });
        Ok(())
    }

    async fn forward_send_request(
        &mut self,
        peer_id: Option<PeerId>,
        message: Vec<u8>,
    ) -> Result<(), P2PError> {
        if let Some(peer_id) = peer_id {
            if let Some(tx_send) = self.tx_send_router.get(&peer_id) {
                tx_send.send(message).await?;
            } else {
                warn!("Trying to send message to an unknown peer: {:?}", peer_id);
            }
        } else {
            for (_, tx_send) in self.tx_send_router.iter() {
                tx_send.send(message.clone()).await?;
            }
        }
        Ok(())
    }

    async fn run_inner(&mut self) -> Result<(), P2PError> {
        info!("Starting network listener on {}", self.config.bind_address);

        let (recv_cfg, send_cfg_list) = self.config.configure_connections()?;

        let outbound_connections: Vec<JoinHandle<()>> = send_cfg_list
            .into_iter()
            .map(|config| self.spawn_sender(config))
            .collect();

        let listener = TcpListener::bind(&self.config.bind_address).await?;
        let mut shutdown_in_progress = false;

        loop {
            tokio::select! {
                conn_req = listener.accept() => {
                    if shutdown_in_progress {
                        warn!("Not accepting new connections: shutdown in progress");
                    } else {
                        self.spawn_receiver(recv_cfg.clone(), conn_req)?;
                    }
                },
                send_req = self.rx_send_queue.recv() => {
                    if let Some((peer_id, message)) = send_req {
                        self.forward_send_request(peer_id, message).await?;
                    } else {
                        break;
                    }
                },
                _ = self.rx_shutdown.recv() => {
                    shutdown_in_progress = true;
                }
            }
        }

        // Drop all channels and wait until queues are drained on the senders side.
        self.tx_send_router.clear();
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
