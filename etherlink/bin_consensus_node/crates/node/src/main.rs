// SPDX-FileCopyrightText: 2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

//! DSN node entrypoint

pub mod shutdown;

use std::path::PathBuf;

use clap::Parser;
use dsn_core::{
    config::compose::YamlComposeProvider, network::eznet::eznet,
    storage::ephemeral::EphemeralStorage,
};
use dsn_protocol::protocol;
use dsn_rpc::rpc;
use futures::future::try_join_all;
use tracing::{info, subscriber::set_global_default};
use tracing_subscriber::filter::EnvFilter;

/// DSN node
#[derive(Parser, Debug)]
#[command(version, about, long_about = None)]
struct Args {
    /// Path to the config file(s)
    #[arg(short, long)]
    file: Vec<PathBuf>,

    /// Logging level (off, error, warn, info, debug, trace)
    #[arg(short, long, default_value = "debug")]
    log_level: String,
}

fn tracing_init(level: &str) {
    let env_filter = EnvFilter::try_from_default_env().unwrap_or_else(|_| EnvFilter::new(level));

    let subscriber_builder =
        tracing_subscriber::fmt::Subscriber::builder().with_env_filter(env_filter);

    let subscriber = subscriber_builder.with_writer(std::io::stderr).finish();
    set_global_default(subscriber).expect("Failed to set subscriber");
}

#[tokio::main]
async fn main() {
    let args = Args::parse();
    tracing_init(&args.log_level);

    info!("DSN node is launching...");

    let cfg_provider = YamlComposeProvider::load(args.file).unwrap();
    let storage = EphemeralStorage::default();
    let shutdown = shutdown::Shutdown::default();

    let (mut eznet_manager, eznet_client) = eznet(cfg_provider.clone(), shutdown.subscribe());

    let (mut proto_runner, proto_client) = protocol(
        storage,
        eznet_client,
        cfg_provider.clone(),
        shutdown.subscribe(),
    );

    let mut rpc_server = rpc(proto_client, cfg_provider, shutdown.subscribe());

    let handles = [
        tokio::spawn(async move { eznet_manager.run().await }),
        tokio::spawn(async move { proto_runner.run().await }),
        tokio::spawn(async move { rpc_server.run().await }),
        tokio::spawn(async move { shutdown.run().await }),
    ];
    try_join_all(handles).await.unwrap();
}
