// SPDX-FileCopyrightText: 2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

use serde::{Deserialize, Serialize};

pub const DEFAULT_COMMIT_DELAY_MS: u64 = 500;
pub const DEFAULT_MAX_PRE_BLOCK_TXS_COUNT: usize = 200;
pub const DEFAULT_MAX_PRE_BLOCK_TXS_SIZE: usize = 86400;
pub const DEFAULT_PRE_BLOCKS_BUS_CAPACITY: usize = 1024;
pub const DEFAULT_MEMPOOL_CHANNEL_CAPACITY: usize = 1024;
pub const DEFAULT_TOPIC_QUEUE_CAPACITY: usize = 1024;
pub const DEFAULT_MAX_SYNC_RESPONSE_SIZE: usize = 100;

/// Protocol configuration.
#[derive(Debug, Serialize, Deserialize)]
pub struct ProtocolConfig {
    /// Time between pre-blocks
    pub commit_delay_ms: u64,
    /// Max number of transaction per single pre-block.
    /// New transactions will be delayed if this limit is reached.
    pub max_pre_block_txs_count: usize,
    /// Max total size of transactions per single pre-block.
    /// New transactions will be delayed if this limit is reached.
    pub max_pre_block_txs_size: usize,
    /// Maximum queue size for a pre-blocks broadcast channel subscriber.
    pub pre_blocks_bus_capacity: usize,
    /// Maximum queue size for the mempool mpsc channel.
    pub mempool_channel_capacity: usize,
    /// Maximum queue size for a single message topic.
    pub topic_queue_capacity: usize,
    /// Max number of pre-blocks returned per sync request.
    pub max_sync_response_size: usize,
}

impl Default for ProtocolConfig {
    fn default() -> Self {
        Self {
            commit_delay_ms: DEFAULT_COMMIT_DELAY_MS,
            max_pre_block_txs_count: DEFAULT_MAX_PRE_BLOCK_TXS_COUNT,
            max_pre_block_txs_size: DEFAULT_MAX_PRE_BLOCK_TXS_SIZE,
            pre_blocks_bus_capacity: DEFAULT_PRE_BLOCKS_BUS_CAPACITY,
            mempool_channel_capacity: DEFAULT_MEMPOOL_CHANNEL_CAPACITY,
            topic_queue_capacity: DEFAULT_TOPIC_QUEUE_CAPACITY,
            max_sync_response_size: DEFAULT_MAX_SYNC_RESPONSE_SIZE,
        }
    }
}
