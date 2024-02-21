// SPDX-FileCopyrightText: 2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

//! DSN protocol runner.
//!
//! Responsible for:
//!   - Spawning and maintaining the state machine replication thread
//!   - Routing messages to and from SMR
//!   - Running a mempool protocol (handling incoming & broadcasting own txs)
//!   - Responding to synchronization requests

use dsn_core::network::{NetworkClient, Topic};
use dsn_core::storage::StorageBackend;
use dsn_core::types::Transaction;
use tokio::sync::{broadcast, mpsc};
use tracing::{error, info};

use crate::error::ProtocolError;
use crate::messages::{SmrMessage, SyncRequest, SyncResponse, TxnBatch};
use crate::state::ProtocolState;
use crate::{smr::StateMachineReplication, ProtocolConfig, ProtocolRunner};

impl<S: StorageBackend, N: NetworkClient> ProtocolRunner<S, N> {
    pub fn new(
        state: ProtocolState<S>,
        network: N,
        rx_mempool: mpsc::Receiver<Transaction>,
        rx_shutdown: broadcast::Receiver<()>,
        config: ProtocolConfig,
    ) -> Self {
        Self {
            state,
            network,
            rx_mempool,
            rx_shutdown,
            config,
        }
    }

    async fn run_inner(&mut self) -> Result<(), ProtocolError> {
        info!("Starting protocol runner");

        let (tx_transactions, rx_transactions) =
            mpsc::channel(self.config.mempool_channel_capacity);

        let mut smr = StateMachineReplication {
            state: self.state.clone(),
            network: self
                .network
                .clone()
                .subscribe(SmrMessage::topic(), self.config.topic_queue_capacity)?
                .subscribe(SyncResponse::topic(), self.config.topic_queue_capacity)?,
            rx_shutdown: self.rx_shutdown.resubscribe(),
            rx_transactions,
        };
        let smr_thread = tokio::task::spawn_blocking(move || smr.run());

        let mut txn_batches = self
            .network
            .clone()
            .subscribe(TxnBatch::topic(), self.config.topic_queue_capacity)?;
        let mut sync_requests = self
            .network
            .clone()
            .subscribe(SyncRequest::topic(), self.config.topic_queue_capacity)?;

        loop {
            tokio::select! {
                Some(txn) = self.rx_mempool.recv() => {
                    tx_transactions.send(txn.clone()).await?;
                    self.network.broadcast(&TxnBatch {
                        transactions: vec![txn]
                    })?;
                },
                Ok((_, txn_batch)) = txn_batches.recv::<TxnBatch>() => {
                    for txn in txn_batch.transactions {
                        tx_transactions.send(txn).await?;
                    }
                },
                Ok((peer, sync_req)) = sync_requests.recv::<SyncRequest>() => {
                    // TODO: consider running a separate sync server thread
                    // TODO: avoid deserialization/serialization rt
                    if let Ok(pre_blocks) = self.state.get_pre_blocks(sync_req.from_id, self.config.max_sync_response_size) {
                        self.network.send(&peer, &SyncResponse { pre_blocks })?;
                    }
                },
                _ = self.rx_shutdown.recv() => break
            }
        }

        smr_thread.await?
    }

    pub async fn run(&mut self) -> Result<(), ()> {
        match self.run_inner().await {
            Err(err) => {
                error!("Protocol runner failed with {}", err);
                Err(())
            }
            Ok(()) => {
                info!("Protocol runner terminated");
                Ok(())
            }
        }
    }
}
