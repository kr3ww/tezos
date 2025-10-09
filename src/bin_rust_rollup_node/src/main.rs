use std::path::Path;

use clap::Parser;

#[derive(Debug, Clone, Parser)]
pub struct Cli {
    /// Log to a JSON file
    #[arg(long, short = 'a')]
    pub rollup_address: String,

    #[arg(long, short = 'o')]
    pub operator_sk: String,

    #[arg(long, short = 'r', default_value = "http://127.0.0.1:18731")]
    pub rpc_node_url: String,

    #[arg(long, short = 'f', default_value = "./kernel.log")]
    pub kernel_debug_log_file: Box<Path>
}


use rust_rollup_node::run::run;
use tezos_crypto_rs::hash::SeedEd25519;
use tezos_crypto_rs::hash::SmartRollupHash;
use tezos_crypto_rs::PublicKeyWithHash;

#[tokio::main]
async fn main() {
    let cli = Cli::parse();

    let rollup_address = SmartRollupHash::from_base58_check(&cli.rollup_address)
        .expect("expected valid `rollup_address`");

    println!("[INFO]: running rollup node for {rollup_address}");

    let (operator_pk, operator_sk) = SeedEd25519::from_base58_check(&cli.operator_sk)
        .expect("expected valid tz1 seed for `operator_sk`")
        .keypair()
        .expect("failed to derive keypair from seed");

    let operator_address = operator_pk.pk_hash();

    println!("[INFO]: operating for staker {operator_address}");

    println!("[INFO]: octez-node RPC Node URL: {}", cli.rpc_node_url);

    // FIXME: spawn global reqwest client

    // FIXME: retrieve origination message/level

    // FIXME: spawn the monitor -> manager channel
    // FIXME: spawn the manager -> committer channel
    
    tokio::select! {
        result = run(&cli.rpc_node_url) => {
            if let Err(e) = result {
                println!("Run failed: {e:?}");
            }
        }
        // FIXME: spawn RISC-V PVM manager
        // FIXME: spawn RISC-V commitment manager
     };
}
