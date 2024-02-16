// SPDX-FileCopyrightText: 2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

use dsn_core::network::Topic;
use dsn_core::types::{PreBlock, Transaction};
use serde::{Deserialize, Serialize};
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct TxnBatch {
    pub transactions: Vec<Transaction>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub enum SmrMessage {}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct SyncRequest {
    pub from_id: u64,
    pub max_count: u32,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct SyncResponse {
    pub pre_blocks: Vec<PreBlock>,
}

impl Topic for TxnBatch {
    fn topic() -> u8 {
        0u8
    }
}

impl Topic for SmrMessage {
    fn topic() -> u8 {
        1u8
    }
}

impl Topic for SyncRequest {
    fn topic() -> u8 {
        2u8
    }
}

impl Topic for SyncResponse {
    fn topic() -> u8 {
        3u8
    }
}
