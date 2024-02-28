// SPDX-FileCopyrightText: 2024 Trilitech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

//! Setup & maintenance of the firehose configuration.
//!
//! The following is maintained in the firehose config:
//! - etherlink RPC URL
//! - L2 _controller_ account that kicks off a run
//! - L2 _helper_ accounts that will be making transfers during a run
//!
//! The config lives at `$XDG_CONFIG_DIR/etherlink/firehose.json` by default.

use anyhow::{Context, Result};
use serde::{Deserialize, Serialize};
use tokio::fs::{read, write};
use tokio::task::spawn_blocking;
use wagyu_ethereum::private_key::EthereumPrivateKey;

use std::path::{Path, PathBuf};
use std::str::FromStr;

#[derive(Debug, Deserialize, Serialize)]
pub struct Config {
    endpoint: String,
    coordinator: Account,
}

impl Config {
    pub async fn configure(
        path: &(impl AsRef<Path> + std::fmt::Debug),
        endpoint: String,
        coordinator: Option<String>,
    ) -> Result<()> {
        let config = Self::load(path).await;

        let config = match (config, coordinator) {
            (e @ Err(_), None) => e.with_context(|| {
                format!(
                    "
\tCOORDINATOR_SK must be set, no previous value in config file {path:?}

\tTo generate a secret key, use 'wagyu ethereum hd'"
                )
            })?,
            (Ok(mut config), None) => {
                config.endpoint = endpoint;
                config
            }
            (Ok(mut config), Some(sk)) => {
                let sk = eth_sk_from_str(sk)?;
                if sk != config.coordinator.sk {
                    config.coordinator.sk = sk;
                    config.coordinator.nonce = 0;
                };
                config.endpoint = endpoint;
                config
            }
            (_, Some(sk)) => {
                let sk = eth_sk_from_str(sk)?;
                Config {
                    endpoint,
                    coordinator: Account { sk, nonce: 0 },
                }
            }
        };

        config.save(path).await?;
        Ok(())
    }
    pub async fn load(path: &impl AsRef<Path>) -> Result<Self> {
        let config = read(path).await?;
        let config = serde_json::from_slice(config.as_ref())?;
        Ok(config)
    }

    pub async fn save(&self, path: &impl AsRef<Path>) -> Result<()> {
        let config = serde_json::to_vec_pretty(self)?;
        write(path, config).await?;
        Ok(())
    }

    /// `$XDG_CONFIG_DIR/etherlink/firehose.json`
    pub async fn config_path() -> Result<PathBuf> {
        let path = spawn_blocking(move || {
            xdg::BaseDirectories::with_prefix("etherlink")
                .map(|s| s.place_config_file("firehose.json"))
        })
        .await???;

        Ok(path)
    }

    pub const fn endpoint(&self) -> &str {
        &self.endpoint
    }
}

/// An account, formed of a secret key and nonce
#[derive(Debug, Clone, Deserialize, Serialize)]
#[serde(into = "AccountRepr", try_from = "AccountRepr")]
pub struct Account {
    sk: EthereumPrivateKey,
    nonce: u64,
}

// Account representation used when serializing/deserializing
#[derive(Debug, Clone, Deserialize, Serialize)]
struct AccountRepr {
    sk: String,
    nonce: u64,
}

impl From<Account> for AccountRepr {
    fn from(a: Account) -> Self {
        Self {
            sk: a.sk.to_string(),
            nonce: a.nonce,
        }
    }
}

impl TryFrom<AccountRepr> for Account {
    type Error = anyhow::Error;

    fn try_from(a: AccountRepr) -> Result<Self> {
        let sk = eth_sk_from_str(a.sk)?;
        Ok(Self { sk, nonce: a.nonce })
    }
}

fn eth_sk_from_str(sk: impl AsRef<str>) -> Result<EthereumPrivateKey> {
    let sk = match EthereumPrivateKey::from_str(sk.as_ref()) {
        Ok(sk) => sk,
        Err(err) => anyhow::bail!(
            "Failed to deserialise {} as private key: {err}",
            sk.as_ref()
        ),
    };

    Ok(sk)
}
