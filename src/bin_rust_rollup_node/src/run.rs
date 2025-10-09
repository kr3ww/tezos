use crate::listener::OctezClient;
use anyhow::Result;
use futures_util::StreamExt;

pub async fn run(endpoint: &str) -> Result<()> {
    let octez_client = OctezClient::new(endpoint)?;
    let mut monitor_block_stream = octez_client.monitor_blocks().await?;
    while let Some(block_meta) = monitor_block_stream.next().await {
        match block_meta {
            Ok(block_meta) => println!("{block_meta:?}"),
            Err(err) => println!("Failed to fetch block level: {err}"),
        }
    }

    println!("Stream unexpectedly ended");
    Ok(())
}
