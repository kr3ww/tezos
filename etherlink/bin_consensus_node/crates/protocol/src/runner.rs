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

use dsn_core::network::NetworkClient;
use dsn_core::storage::StorageBackend;
use dsn_core::types::Transaction;
use tokio::sync::{broadcast, mpsc};
use tracing::{error, info};

use crate::error::ProtocolError;
use crate::messages::{Message, TxnBatch};
use crate::state::ProtocolState;
use crate::{smr::smr, ProtocolConfig, ProtocolRunner};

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

        let (mut smr_proto, mut smr_shell) =
            smr(self.state.clone(), self.rx_shutdown.resubscribe());
        tokio::task::spawn_blocking(move || smr_proto.run());

        let mut shutdown_in_progress = false;

        loop {
            tokio::select! {
                Some(txn) = self.rx_mempool.recv() => {
                    if !shutdown_in_progress {
                        smr_shell.tx_txn_queue.send(txn.clone()).await?;
                    }
                    self.network.broadcast(&Message::Mempool(TxnBatch {
                        transactions: vec![txn]
                    })).await?;
                },
                Ok((peer, msg)) = self.network.recv::<Message>() => if !shutdown_in_progress {
                    match msg {
                        Message::Mempool(txn_batch) => {
                            for txn in txn_batch.transactions {
                                smr_shell.tx_txn_queue.send(txn).await?;
                            }
                        },
                        Message::Replication(smr_in) => {
                            smr_shell.tx_smr_in.send(smr_in).await?;
                        },
                        Message::SyncRequest(sync_req_in) => {

                        },
                        Message::SyncResponse(sync_res_in) => {
                            smr_shell.tx_sync_res.send(sync_res_in).await?;
                        }
                    }
                },
                Some(sync_req_out) = smr_shell.rx_sync_req.recv() => if !shutdown_in_progress {

                },
                smr_out_msg = smr_shell.rx_smr_out.recv() => {
                    if let Some(smr_out) = smr_out_msg {
                        self.network.broadcast(&Message::Replication(smr_out)).await?;
                    } else {
                        // Channel is empty and closed
                        return Ok(())
                    }
                },
                _ = self.rx_shutdown.recv() => {
                    shutdown_in_progress = true;
                },
            }
        }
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
