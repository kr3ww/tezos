// SPDX-FileCopyrightText: 2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

use std::net::SocketAddr;
use tokio::{net::TcpListener, sync::broadcast};
use tracing::{error, info};

use crate::network::eznet::{receiver::EznetReceiver, sender::EznetSender};

use super::{EznetConfig, EznetError};

pub struct EznetManager {
    pub(super) config: EznetConfig,
    pub(super) tx_recv_bus: broadcast::Sender<(SocketAddr, Vec<u8>)>,
    pub(super) rx_send_bus: broadcast::Receiver<(Option<SocketAddr>, Vec<u8>)>,
    pub(super) rx_shutdown: broadcast::Receiver<()>,
}

impl EznetManager {
    async fn run_inner(&mut self) -> Result<(), EznetError> {
        let addr: SocketAddr = self.config.bind_address.parse()?;
        info!("Starting network listener on {}", addr);

        let listener = TcpListener::bind(&addr).await?;

        for address in self.config.peer_addresses.iter() {
            if address == &self.config.bind_address {
                continue;
            }

            let peer_addr: SocketAddr = address.parse()?;
            let mut sender = EznetSender {
                config: self.config.clone(),
                peer_addr,
                rx_send_bus: self.rx_send_bus.resubscribe(),
                rx_shutdown: self.rx_shutdown.resubscribe(),
            };
            tokio::spawn(async move { sender.run().await });
        }

        tokio::select! {
            res = async {
                loop {
                    let (socket, peer_addr) = listener.accept().await?;
                    let mut receiver = EznetReceiver::new(peer_addr, socket, self.tx_recv_bus.clone());
                    tokio::spawn(async move { receiver.run().await });
                }

                #[allow(unreachable_code)]
                Ok::<_, EznetError>(())
            } => {
                res?;
            }
            _ = self.rx_shutdown.recv() => {}
        }
        Ok(())
    }

    pub async fn run(&mut self) -> Result<(), ()> {
        match self.run_inner().await {
            Err(err) => {
                error!("Eznet network manager failed with {}", err);
                Err(())
            }
            Ok(()) => {
                info!("Eznet network manager terminated");
                Ok(())
            }
        }
    }
}
