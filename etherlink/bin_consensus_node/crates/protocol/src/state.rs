// SPDX-FileCopyrightText: 2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

//! Typed protocol state.

use dsn_core::storage::{Snapshot, StorageBackend, WriteBatch};
use dsn_core::types::{PreBlock, PreBlockHeader};
use tokio::sync::broadcast;
use tracing::warn;

use crate::error::ProtocolError;

/// Pre-blocks are stored under `pre_blocks/<id>`
const PRE_BLOCKS_SCOPE: &str = "pre_blocks";
/// Head scope contains latest protocol state
const HEAD_SCOPE: &str = "head";
/// Latest pre-block header is stored under `head/0x00`
const LATEST_PRE_BLOCK_HEADER_KEY: &[u8] = &[0u8];

#[derive(Debug)]
pub struct ProtocolState<S: StorageBackend> {
    storage: S,
    /// A broadcast channel for sending new pre-blocks to subscribers.
    tx_pre_blocks: broadcast::Sender<PreBlock>,
}

impl<S: StorageBackend> Clone for ProtocolState<S> {
    fn clone(&self) -> Self {
        Self {
            storage: self.storage.clone(),
            tx_pre_blocks: self.tx_pre_blocks.clone(),
        }
    }
}

impl<S: StorageBackend> ProtocolState<S> {
    pub fn new(storage: S, tx_pre_blocks: broadcast::Sender<PreBlock>) -> Self {
        Self {
            storage,
            tx_pre_blocks,
        }
    }

    pub fn get_head(&self) -> Result<PreBlockHeader, ProtocolError> {
        let head = self.storage.snapshot()?;

        let bytes = head
            .get(HEAD_SCOPE, LATEST_PRE_BLOCK_HEADER_KEY)?
            .ok_or_else(|| ProtocolError::MissingPreBlockHead)?;

        Ok(bcs::from_bytes(&bytes)?)
    }

    pub fn get_pre_blocks(
        &self,
        from_id: u64,
        max_count: usize,
    ) -> Result<Vec<PreBlock>, ProtocolError> {
        let pre_blocks = self.storage.snapshot()?;

        let mut id = from_id;
        let mut res = Vec::with_capacity(max_count);

        loop {
            if let Some(bytes) = pre_blocks.get(PRE_BLOCKS_SCOPE, &id.to_be_bytes())? {
                let pre_block = bcs::from_bytes(&bytes)?;
                res.push(pre_block);
                id += 1;
            } else {
                if id == from_id {
                    return Err(ProtocolError::PreBlockNotFound(id));
                }
                break;
            }

            if res.len() == max_count {
                break;
            }
        }

        Ok(res)
    }

    pub fn update_head(&mut self, pre_block: PreBlock) -> Result<(), ProtocolError> {
        let mut batch = S::batch();

        let pre_block_bytes = bcs::to_bytes(&pre_block)?;
        batch.insert(
            PRE_BLOCKS_SCOPE,
            &pre_block.header.id.to_be_bytes(),
            pre_block_bytes,
        )?;

        let header_bytes = bcs::to_bytes(&pre_block.header)?;
        batch.insert(HEAD_SCOPE, LATEST_PRE_BLOCK_HEADER_KEY, header_bytes)?;

        self.storage.write(batch)?;

        if self.tx_pre_blocks.send(pre_block.clone()).is_err() {
            warn!("All pre-block subscribers are dropped (shutdown in progress?)");
        }

        Ok(())
    }
}
