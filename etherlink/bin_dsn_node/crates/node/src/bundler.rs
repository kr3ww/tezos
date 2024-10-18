use std::{net::SocketAddr, sync::Arc};

use dsn_bundler::{client::BundlerClient, rpc::BundlerRpc};
use ethers::{signers::LocalWallet, types::H160};
use futures::future::try_join_all;
use hex::FromHex;
use tokio::sync::mpsc;
use tracing::info;
use url::Url;

use crate::shutdown::Shutdown;

/// Command line arguments for the `bin_dsn_node` when running in bundler mode.`
#[derive(Clone, Debug, clap::Args)]
pub struct Args {
    /// RPC server exposed at this address
    #[arg(short, long, default_value_t = ([127,0,0,1], 3000).into())]
    rpc_address: SocketAddr,
    /// Upstream EVM node url
    #[arg(short, long)]
    sequencer_url: Url,
    #[arg(short, long)]
    ethereum_address: String,
    #[arg(short, long)]
    ethereum_private_key: String,
    /// Master public key for threshold encryption
    #[arg(short, long, value_parser, value_delimiter = ',')]
    master_public_key: Vec<u8>,
    #[arg(short, long)]
    enable_batch_mode: bool,
}

fn hex_to_bytes(hex_str: &str) -> Result<Vec<u8>, hex::FromHexError> {
    // Remove the "0x" prefix if it exists
    let stripped = hex_str.trim_start_matches("0x");

    // Convert the hex string to bytes
    Vec::from_hex(stripped)
}

pub async fn run(
    Args {
        rpc_address,
        sequencer_url,
        ethereum_address,
        ethereum_private_key,
        master_public_key,
        enable_batch_mode,
    }: Args,
) {
    info!("Starting DSN node in Bundler mode");

    let shutdown = Shutdown::default();

    let mpk = blstrs::G1Affine::from_compressed(&master_public_key.try_into().unwrap()).unwrap(); // TODO better error handling

    info!(
        "Using {} as master public key for threshold encryption",
        mpk
    );

    // Create a wallet from the private key
    let wallet: LocalWallet = ethereum_private_key.parse::<LocalWallet>().unwrap(); // TODO proper error handling

    let ethereum_address = H160(
        hex_to_bytes(&ethereum_address)
            .unwrap()
            .as_slice()
            .try_into()
            .unwrap(),
    );

    info!("Using {:?} as Ethereum account", ethereum_address);

    let (pending_tx, pending_rx) = mpsc::unbounded_channel();
    let client = Arc::new(BundlerClient::new(
        sequencer_url,
        ethereum_address,
        &mpk,
        wallet,
        pending_tx,
        enable_batch_mode,
    ));
    let bundler_client_clone_1 = Arc::clone(&client);
    let bundler_client_clone_2 = Arc::clone(&client);
    let mut rpc = BundlerRpc::new(rpc_address, shutdown.subscribe(), bundler_client_clone_1);

    bundler_client_clone_2.start_bundler_service(pending_rx);

    let rpc_handle = tokio::spawn(async move { rpc.run().await });
    let shutdown_handle = tokio::spawn(async move { shutdown.run().await });

    try_join_all([rpc_handle, shutdown_handle]).await.unwrap();
}
