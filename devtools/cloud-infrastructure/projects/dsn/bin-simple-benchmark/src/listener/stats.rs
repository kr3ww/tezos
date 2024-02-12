use std::{
    fs::File,
    time::{SystemTime, UNIX_EPOCH},
};

use log::warn;

use super::PreBlock;

#[derive(Debug)]
pub struct Stats {
    pub preblock_time: u128,
    pub num_txs: usize,
    pub payload_size: usize,
    pub avg_latency: u128,
}

pub fn stats(preblock: &PreBlock) -> Stats {
    let preblock_time = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap()
        .as_millis();
    let num_txs = preblock.transactions.len();
    let mut payload_size = 0;
    let mut sum_latency = 0;

    for tx in preblock.transactions.iter() {
        payload_size += tx.transaction.len();
        let hex_tx = hex::encode(&tx.transaction);

        let tx_time_bytes: [u8; 16] = match tx.transaction.get(0..16) {
            Some(value) => value.try_into().unwrap(),
            None => {
                warn!("Foreign transaction {}", hex_tx);
                continue;
            }
        };
        let tx_time = u128::from_be_bytes(tx_time_bytes);
        sum_latency += preblock_time - tx_time;
    }

    Stats {
        preblock_time,
        num_txs,
        payload_size,
        avg_latency: if num_txs > 0 {
            sum_latency / (num_txs as u128)
        } else {
            0
        },
    }
}

pub fn write_tx_stats(preblock: &PreBlock, writer: &mut csv::Writer<File>) {
    let received_at = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap()
        .as_millis();

    for tx in preblock.transactions.iter() {
        let hex_tx = hex::encode(&tx.transaction);
        let tx_time_bytes: [u8; 16] = match tx.transaction.get(0..16) {
            Some(value) => value.try_into().unwrap(),
            None => {
                warn!("Foreign transaction {}", hex_tx);
                continue;
            }
        };
        let tx_time = u128::from_be_bytes(tx_time_bytes);

        writer.write_field(tx_time.to_string()).unwrap();
        writer.write_field(received_at.to_string()).unwrap();
        writer
            .write_field(tx.transaction.len().to_string())
            .unwrap();

        writer.write_record(None::<&[u8]>).unwrap();
    }
}
