// SPDX-FileCopyrightText: 2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

//! Decentralised Sequencer Network (DSN) node
//! The DSN node is a binary written in rust that implements the components needed
//! to run a decentralised sequencer network with threshold encryption support.
//! The node provides three modes of operation:
//! * Bundler: a sidecar for the EVM observer node, responsible for encrypting
//! incoming transactions and forwarding them to the EVM sequencer node
//! * Sequencer sidecar: a sidecar for the EVM sequencer node, responsible for
//! aggregating transactions into proposals, collect attestations and decryption
//! shares for encrypted transactions from keyholders, and constructing blueprint
//! that will be applied by the EVM sequencer node
//! * Keyholder: a standalone node responsible for monitoring proposals from the
//! sequencer sidecar, attesting the order of transactions in the proposal and
//! providing decryption shares for encrypted transactions.
mod blueprint_types;
mod bundler;
mod errors;
mod json_http_rpc;
mod server;
mod shutdown;

use anyhow::Result;
use clap::{command, Parser, Subcommand};
use futures::future::try_join_all;
use std::net::SocketAddr;
use tracing::info;
use url::Url;

#[derive(Parser)]
#[command(author, version, about, long_about = None)]
#[command(propagate_version = true)]
struct Cli {
    #[command(subcommand)]
    command: Commands,
}

#[derive(Subcommand, Clone, Debug)]
enum Commands {
    /// Run the dsn node in bundler mode
    Bundler {
        listening_addr: SocketAddr,
        sequencer_endpoint: Url,
    },
    /// Run the dsn node in sequencer sidecar mode
    Sequencer,
    /// Run the dsn node in keyholder mode
    Keyholder,
}

#[tokio::main]
async fn main() -> Result<()> {
    // construct a subscriber that prints formatted traces to stdout
    let subscriber = tracing_subscriber::FmtSubscriber::new();
    // use that subscriber to process traces emitted after this point
    tracing::subscriber::set_global_default(subscriber)?;

    let mut shutdown = shutdown::Shutdown::default();

    let cli = Cli::parse();
    let node_handle = tokio::spawn(async move {
        match cli.command {
            Commands::Bundler {
                listening_addr,
                sequencer_endpoint,
            } => {
                info!("Starting DSN node in Bundler mode");
                bundler::main(
                    listening_addr,
                    sequencer_endpoint,
                    shutdown.subscribe(),
                    shutdown.subscribe_to_shutdown(),
                )
                .await
            }
            Commands::Sequencer => {
                info!("Starting DSN node in Sequencer sidecar mode");
                return Ok(());
            }
            Commands::Keyholder => {
                info!("Starting DSN node in Keyholder mode");
                return Ok(());
            }
        }
    });

    let shutdown_handle = tokio::spawn(async move { shutdown.run().await });

    try_join_all([node_handle, shutdown_handle]).await
}
