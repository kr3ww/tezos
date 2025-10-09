use std::path::Path;

use clap::Parser;

#[derive(Debug, Clone, Parser)]
pub struct Cli {
    /// Log to a JSON file
    #[arg(long, short = 'a')]
    pub rollup_address: String,

    #[arg(long, short = 'o', default_value = "edsk39qAm1fiMjgmPkw1EgQYkMzkJezLNewd7PLNHTkr6w9XA2zdfo")]
    pub operator_sk: String,

    #[arg(long, short = 'r', default_value = "http://127.0.0.1:18731")]
    pub rpc_node_url: String,

    #[arg(long, short = 'e', default_value = "http://127.0.0.1:8932")]
    pub rollup_node_url: String,

    #[arg(long, short = 'f', default_value = "./kernel.log")]
    pub kernel_debug_log_file: Box<Path>
}

use rust_rollup_node::octez::OctezClient;
use rust_rollup_node::run::run;
use tezos_crypto_rs::hash::SeedEd25519;
use tezos_crypto_rs::hash::SmartRollupHash;
use tezos_crypto_rs::PublicKeyWithHash;

#[tokio::main]
async fn main() -> anyhow::Result<()> {
    let cli = Cli::parse();

    let rollup_address = SmartRollupHash::from_base58_check(&cli.rollup_address)?;

    println!("[INFO]: running rollup node for {rollup_address}");

    let (operator_pk, operator_sk) = SeedEd25519::from_base58_check(&cli.operator_sk)?
        .keypair()?;

    let operator_address = operator_pk.pk_hash();

    println!("[INFO]: operating for staker {operator_address}");

    println!("[INFO]: octez-node RPC Node URL: {}", cli.rpc_node_url);

    let client = OctezClient::new(&cli.rpc_node_url, &cli.rollup_node_url)?;

    // FIXME: retrieve origination message/level

    // FIXME: spawn the monitor -> manager channel
    // FIXME: spawn the manager -> committer channel
    
    tokio::select! {
        result = run(client.clone()) => {
            if let Err(e) = result {
                println!("Run failed: {e:?}");
            }
        }
        // FIXME: spawn RISC-V PVM manager
        // FIXME: spawn RISC-V commitment manager
     };

    Ok(())
}
