// SPDX-FileCopyrightText: 2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

//! DSN node entrypoint

pub mod shutdown;

use dsn_core::{
    network::eznet::{eznet, EznetConfig},
    storage::ephemeral::EphemeralStorage,
};
use dsn_protocol::{protocol, ProtocolConfig};
use dsn_rpc::{RpcConfig, RpcServer};
use futures::future::try_join_all;
use tracing::{info, subscriber::set_global_default};
use tracing_subscriber::filter::EnvFilter;

const DEFAULT_LOG_LEVEL: &'static str = "debug";

#[tokio::main]
async fn main() {
    let env_filter =
        EnvFilter::try_from_default_env().unwrap_or_else(|_| EnvFilter::new(DEFAULT_LOG_LEVEL));
    let subscriber_builder =
        tracing_subscriber::fmt::Subscriber::builder().with_env_filter(env_filter);

    let subscriber = subscriber_builder.with_writer(std::io::stderr).finish();
    set_global_default(subscriber).expect("Failed to set subscriber");

    info!("DSN node is launching...");

    let shutdown = shutdown::Shutdown::default();
    let storage = EphemeralStorage::default();

    let eznet_cfg = EznetConfig::default();
    let (mut eznet_manager, _) = eznet(eznet_cfg, shutdown.subscribe());

    let proto_cfg = ProtocolConfig::default();
    let (mut proto_runner, proto_client) = protocol(storage, proto_cfg, shutdown.subscribe());

    let rpc_cfg = RpcConfig::default();
    let mut rpc_server = RpcServer::new(proto_client, rpc_cfg, shutdown.subscribe());

    let eznet_handle = tokio::spawn(async move { eznet_manager.run().await });
    let proto_handle = tokio::spawn(async move { proto_runner.run().await });
    let rpc_handle = tokio::spawn(async move { rpc_server.run().await });
    let shutdown_handle = tokio::spawn(async move { shutdown.run().await });

    try_join_all([eznet_handle, proto_handle, rpc_handle, shutdown_handle])
        .await
        .unwrap();
}
