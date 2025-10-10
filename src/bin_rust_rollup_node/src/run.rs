use std::
    pin::Pin
;

use crate::octez::{Inbox, OctezClient};
use anyhow::Result;
use futures::{
    Stream, channel::mpsc::UnboundedSender,
};
use futures_util::StreamExt;
use tokio::task::JoinSet;

// start from origination level
pub async fn sync_inbox(
    octez_client: OctezClient,
    tx: UnboundedSender<Inbox>,
    origination_level: u32,
) -> Result<()> {
    let mut monitor_block_stream = octez_client.monitor_blocks().await?.peekable();
    if let Some(block_meta) = monitor_block_stream.next().await {
        let block_meta = block_meta?;
        let mut inbox_stream = stream_inbox_from_origination(
            origination_level,
            block_meta.level,
            octez_client.clone(),
        )
        .await?;

        while let Some(inbox) = inbox_stream.next().await {
            send_inbox(inbox, &tx)
        }
    }
    while let Some(block_meta) = monitor_block_stream.next().await {
        match block_meta {
            Err(err) => println!("Failed to fetch block level: {err}"),
            Ok(block_meta) => {
                println!("{block_meta:?}");
                match octez_client.fetch_inbox(block_meta.level).await {
                    Err(err) => println!("Failed to fetch block : {err}"),
                    Ok(inbox) => send_inbox(inbox, &tx),
                };
            }
        }
    }
    println!("Stream unexpectedly ended");
    Ok(())
}

type InboxStream = Pin<Box<dyn Stream<Item = Inbox>>>;

async fn stream_inbox_from_origination(
    origination_level: u32,
    head_level: u32,
    octez_client: OctezClient,
) -> Result<InboxStream> {
    let mut inboxes = JoinSet::new();
    for level in origination_level..head_level {
        let client = octez_client.clone();
        inboxes.spawn(async move { client.fetch_inbox(level).await });
    }

    let inboxes: Result<Vec<Inbox>> = inboxes.join_all().await.into_iter().collect();
    let mut inboxes = inboxes?;
    inboxes.sort_by_key(|inbox| inbox.level);
    Ok(tokio_stream::iter(inboxes).boxed())
}

fn send_inbox(inbox: Inbox, tx: &UnboundedSender<Inbox>) -> () {
    if let Err(e) = tx.unbounded_send(inbox) {
        println!("Failed to send inbox: {e:?}");
    }
}
