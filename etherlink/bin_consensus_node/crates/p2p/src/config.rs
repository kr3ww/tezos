// SPDX-FileCopyrightText: 2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

use serde::{Deserialize, Serialize};
use std::{net::SocketAddr, path::PathBuf, sync::Arc};

use crate::{cert_key::CertKey, cert_verifier::CertVerifier, error::P2PError, PeerId};

const DEFAULT_BIND_ADDRESS: &'static str = "127.0.0.1:8999";
const DEFAULT_RECV_BUS_CAPACITY: usize = 1024;
const DEFAULT_SEND_BUS_CAPACITY: usize = 1024;
const DEFAULT_RECONNECT_DELAY_MS: u64 = 1000;

#[derive(Debug, Clone, Serialize, Deserialize)]
pub enum CertKeyConfig {
    PemFile(PathBuf),
    HexString(String),
    Random,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct PeerConfig {
    pub id: PeerId,
    pub address: SocketAddr,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct P2PConfig {
    pub cert_key_cfg: CertKeyConfig,
    pub bind_address: SocketAddr,
    pub network_peers: Vec<PeerConfig>,
    pub recv_bus_capacity: usize,
    pub send_bus_capacity: usize,
    pub reconnect_delay_ms: u64,
}

#[derive(Debug, Clone)]
pub struct ReceiverConfig {
    pub(crate) server_cfg: Arc<rustls::ServerConfig>,
}

#[derive(Debug, Clone)]
pub struct SenderConfig {
    pub(crate) peer: PeerConfig,
    pub(crate) client_cfg: Arc<rustls::ClientConfig>,
    pub(crate) reconnect_delay_ms: u64,
}

impl Default for P2PConfig {
    fn default() -> Self {
        Self {
            cert_key_cfg: CertKeyConfig::Random,
            bind_address: DEFAULT_BIND_ADDRESS.parse().unwrap(),
            network_peers: Vec::new(),
            recv_bus_capacity: DEFAULT_RECV_BUS_CAPACITY,
            send_bus_capacity: DEFAULT_SEND_BUS_CAPACITY,
            reconnect_delay_ms: DEFAULT_RECONNECT_DELAY_MS,
        }
    }
}

impl P2PConfig {
    pub fn configure_connections(&self) -> Result<(ReceiverConfig, Vec<SenderConfig>), P2PError> {
        let cert_key = CertKey::try_from(&self.cert_key_cfg)?;
        let cert = cert_key.generate_cert()?;

        let self_id: PeerId = (&cert).try_into()?;
        let other_peers: Vec<PeerConfig> = self
            .network_peers
            .iter()
            .filter(|peer| peer.id != self_id)
            .cloned()
            .collect();

        let server_cert_verifier = CertVerifier {
            allowed_peers: other_peers.iter().map(|peer| peer.id).collect(),
        };
        let cert_resolver = cert_key.create_cert_resolver(cert.clone())?;
        let server_cfg = rustls::ServerConfig::builder()
            .with_client_cert_verifier(Arc::new(server_cert_verifier))
            .with_cert_resolver(Arc::new(cert_resolver));

        let mut sender_cfg_list = Vec::with_capacity(other_peers.len());
        for peer in other_peers {
            let cert_verifier = CertVerifier {
                allowed_peers: [peer.id].into(),
            };
            let client_cfg = rustls::ClientConfig::builder()
                .dangerous()
                .with_custom_certificate_verifier(Arc::new(cert_verifier))
                .with_client_auth_cert(vec![cert.clone()], cert_key.clone().into())?;

            sender_cfg_list.push(SenderConfig {
                client_cfg: Arc::new(client_cfg),
                peer,
                reconnect_delay_ms: self.reconnect_delay_ms,
            });
        }

        Ok((
            ReceiverConfig {
                server_cfg: Arc::new(server_cfg),
            },
            sender_cfg_list,
        ))
    }
}
