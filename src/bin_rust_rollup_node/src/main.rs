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

    // FIXME: add kernel debug log file
}


use rust_rollup_node::run::run;

#[tokio::main]
async fn main() {
    let cli = Cli::parse();

    println!("Rollup address: {}", cli.rollup_address);

    // FIXME: parse into secret key
    // print address :)
    println!("Operator secret key: {}", cli.operator_sk);
    println!("RPC Node URL: {}", cli.rpc_node_url);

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
