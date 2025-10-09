use crate::octez::{Inbox, OctezClient};
use anyhow::Result;
use futures::channel::mpsc::UnboundedSender;
use futures_util::StreamExt;

pub async fn sync_inbox(octez_client: OctezClient, tx: UnboundedSender<Inbox>) -> Result<()> {
    let mut monitor_block_stream = octez_client.monitor_blocks().await?;
    while let Some(block_meta) = monitor_block_stream.next().await {
        match block_meta {
            Err(err) => println!("Failed to fetch block level: {err}"),
            Ok(block_meta) => {
                println!("{block_meta:?}");
                match octez_client.fetch_inbox(block_meta.level).await {
                    Err(err) => println!("Failed to fetch block : {err}"),
                    Ok(inbox) => {
                        // println!("Sending inbox {inbox:?}");
                        if let Err(e) = tx.unbounded_send(inbox) {
                            println!("Failed to send inbox: {e:?}");
                        }
                    }
                };
            }
        }
    }
    println!("Stream unexpectedly ended");
    Ok(())
}
