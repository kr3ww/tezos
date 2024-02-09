// SPDX-FileCopyrightText: 2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

use serde::{Deserialize, Serialize};

use crate::types::Block;

#[derive(Debug, Clone, Serialize, Deserialize)]
pub enum Message {
    Batch(Batch),
    Proposal(Proposal),
    SyncRequest(SyncRequest),
    SyncResponse(SyncResponse),
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct Batch {
    pub payload: Vec<Vec<u8>>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct Proposal {
    pub block: Block,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct SyncRequest {
    pub start_height: u64,
    pub limit: u32,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct SyncResponse {
    pub blocks: Vec<Block>,
}
