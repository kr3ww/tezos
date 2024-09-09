use std::net::SocketAddr;

use dsn_bundler::{client::BundlerClient, rpc::BundlerRpc};
use ethers::{signers::LocalWallet, types::H160, utils::keccak256};
use futures::future::try_join_all;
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
    ethereum_public_key: String,
    #[arg(short, long)]
    ethereum_private_key: String,
    /// Master public key for threshold encryption
    #[arg(short, long, value_parser, value_delimiter = ',')]
    master_public_key: Vec<u8>,
}

pub async fn run(
    Args {
        rpc_address,
        sequencer_url,
        ethereum_public_key,
        ethereum_private_key,
        master_public_key,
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

    let ethereum_public_key =
        if ethereum_public_key.starts_with("0x") || ethereum_public_key.starts_with("0X") {
            &ethereum_public_key[2..] // Skip the "0x" prefix
        } else {
            &ethereum_public_key
        };

    let ethereum_public_key = hex::decode(ethereum_public_key).expect("Invalid hex string");

    let last_20_bytes: [u8; 20] = keccak256(ethereum_public_key)[32 - 20..]
        .try_into()
        .unwrap();
    let ethereum_address = H160(last_20_bytes);

    info!("Using {:?} as Ethereum account", ethereum_address);

    let client = BundlerClient::new(sequencer_url, ethereum_address, &mpk, wallet);
    let mut rpc = BundlerRpc::new(rpc_address, shutdown.subscribe(), client);

    let rpc_handle = tokio::spawn(async move { rpc.run().await });
    let shutdown_handle = tokio::spawn(async move { shutdown.run().await });

    try_join_all([rpc_handle, shutdown_handle]).await.unwrap();
}
