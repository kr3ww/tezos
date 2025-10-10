use clap::Parser;
use rust_rollup_node::commitment::CommiterManager;
use rust_rollup_node::manager::Commit;
use rust_rollup_node::manager::Manager;
use rust_rollup_node::octez::Inbox;
use rust_rollup_node::octez::OctezClient;
use rust_rollup_node::origination;
use rust_rollup_node::run::sync_inbox;
use std::path::Path;

use tezos_crypto_rs::PublicKeyWithHash;
use tezos_crypto_rs::hash::{SeedEd25519, SmartRollupHash};

#[derive(Debug, Clone, Parser)]
pub struct Cli {
    /// Log to a JSON file
    #[arg(long, short = 'a')]
    pub rollup_address: String,

    #[arg(
        long,
        short = 'o',
        default_value = "edsk39qAm1fiMjgmPkw1EgQYkMzkJezLNewd7PLNHTkr6w9XA2zdfo"
    )]
    pub operator_sk: String,

    #[arg(long, short = 'r', default_value = "http://127.0.0.1:18731")]
    pub rpc_node_url: String,

    #[arg(long, short = 'e', default_value = "http://127.0.0.1:8932")]
    pub rollup_node_url: String,

    #[arg(long, short = 'f', default_value = "./kernel.log")]
    pub kernel_debug_log_file: Box<Path>,
}

#[tokio::main]
async fn main() -> anyhow::Result<()> {
    let cli = Cli::parse();

    let rollup_address = SmartRollupHash::from_base58_check(&cli.rollup_address)?;

    println!("[INFO]: running rollup node for {rollup_address}");

    let (operator_pk, operator_sk) = SeedEd25519::from_base58_check(&cli.operator_sk)?.keypair()?;

    let operator_address = operator_pk.pk_hash();

    println!("[INFO]: operating for staker {operator_address}");

    println!("[INFO]: octez-node RPC Node URL: {}", cli.rpc_node_url);

    let client = OctezClient::new(&cli.rpc_node_url, &cli.rollup_node_url)?;

    // retrieve origination message/level
    let rollup_metadata = origination::retrieve(&rollup_address, &client).await?;

    let commitment_period_in_blocks = client.fetch_commitment_period().await?;

    let (commit_tx, commit_rx) = futures::channel::mpsc::unbounded::<Commit>();

    // Initialize the commitment publisher
    let commitment_manager = client
        .get_tz1_manager_counter(&operator_pk.pk_hash())
        .await?;
    let mut commitment_publisher = CommiterManager::new(
        rollup_address.clone(),
        operator_sk,
        operator_pk,
        commitment_manager,
    )?;

    let commiter_client = client.clone();
    let commit_sync = tokio::task::spawn_blocking(move || {
        commitment_publisher.sync_commiter(commit_rx, commiter_client);
    });

    let mut manager = Manager::new(
        &rollup_metadata.msg,
        &cli.kernel_debug_log_file,
        rollup_metadata.level,
        rollup_address.clone(),
        commitment_period_in_blocks,
        commit_tx,
    )?;

    // FIXME: spawn the monitor -> manager channel
    let (inbox_tx, inbox_rx) = futures::channel::mpsc::unbounded::<Inbox>();

    let manager_sync = tokio::task::spawn_blocking(move || manager.sync_manager(inbox_rx));
    // FIXME: spawn the manager -> committer channel

    // Since im unaware of how tokio works here is a demo of how to use the l1 commitment publisher
    /*  // Initialize the commitment publisher
       let manager = client.get_tz1_manager_counter(&operator_pk.pk_hash()).await?;
       let mut commitment_publisher = CommiterManager::new(rollup_address, operator_sk, operator_pk, manager)?;

       // Exemple of publishing a commitment to L1
       let branch = client.get_recent_head_blockhash().await?;
       let commitment = commitment_publisher.commit(1 : inbox_level, 1 : number_of_ticks , rollup_state can be easily added you just have to edit the method)?;
       let transaction_bytes = commitment_publisher.generate_commitment_transaction(commitment, branch)?;
       let _l1_op_hash = client.inject_operation(&transaction_bytes).await?;
    */
    tokio::select! {

       result = sync_inbox(client.clone(), inbox_tx, rollup_metadata.level) => {
           if let Err(e) = result {
               println!("Sync inbox failed: {e:?}");
           }
       },
       _ = manager_sync => {

       },
       _ = commit_sync => {

    },

       // FIXME: spawn RISC-V commitment manager
    };

    Ok(())
}
