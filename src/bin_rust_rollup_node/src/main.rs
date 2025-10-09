use clap::Parser;

#[derive(Debug, Clone, Parser)]
pub struct Cli {
    /// Log to a JSON file
    #[arg(long, short = 'a')]
    pub rollup_address: String,

    #[arg(long, short = 'c')]
    pub commiter: String,

    #[arg(long, short = 'r')]
    pub rpc_node_url: String,
}

#[tokio::main]
async fn main() {
    let cli = Cli::parse();

    println!("Rollup address: {}", cli.rollup_address);
    println!("Commiter: {}", cli.commiter);
    println!("RPC Node URL: {}", cli.rpc_node_url);
}
