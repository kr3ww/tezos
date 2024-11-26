use dsn_key_holder::client::{generate_grpc_peer, start_grpc_peer_event_loop};
use tracing::{error, info};

#[derive(Clone, Debug, clap::Args)]
pub struct Args {
    #[arg(short, long)]
    pub index: usize,
}

pub async fn run(args: Args) {
    info!("Starting DSN node in Keyholder mode");

    let grpc_peer = generate_grpc_peer(args.index).await;

    info!("generate_grpc_peer");
    let handle =
        tokio::spawn(async move { start_grpc_peer_event_loop(grpc_peer, args.index).await });

    match handle.await {
        Ok(_) => info!("Task completed successfully"),
        Err(e) => error!("Failed to await task: {}", e),
    }
}
