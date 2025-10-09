use crate::octez::OctezClient;
use anyhow::Result;
use futures_util::StreamExt;

pub async fn run(octez_client: OctezClient) -> Result<()> {
    let mut monitor_block_stream = octez_client.monitor_blocks().await?;
    while let Some(block_meta) = monitor_block_stream.next().await {
        match block_meta {
            Ok(block_meta) => {
                println!("{block_meta:?}");
                match octez_client.fetch_inbox(block_meta.level).await {
                    Ok(inbox) => println!("{inbox:?}"),
                    Err(err) => println!("Failed to fetch block : {err}")
                };
            }
            Err(err) => println!("Failed to fetch block level: {err}"),
        }
    }

    println!("Stream unexpectedly ended");
    Ok(())
}
