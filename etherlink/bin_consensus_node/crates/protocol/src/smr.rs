use dsn_core::{network::NetworkClient, storage::StorageBackend, types::Transaction};
use tokio::sync::{
    broadcast::{self, error::TryRecvError},
    mpsc,
};
use tracing::info;

use crate::{
    error::ProtocolError,
    messages::{SmrMessage, SyncRequest, SyncResponse},
    state::ProtocolState,
};

#[derive(Debug)]
pub struct StateMachineReplication<S: StorageBackend, N: NetworkClient> {
    pub(crate) state: ProtocolState<S>,
    pub(crate) network: N,
    pub(crate) rx_shutdown: broadcast::Receiver<()>,
    pub(crate) rx_transactions: mpsc::Receiver<Transaction>,
}

impl<S: StorageBackend, N: NetworkClient> StateMachineReplication<S, N> {
    pub fn run(&mut self) -> Result<(), ProtocolError> {
        let mut cur_view = 0;

        loop {
            match self.rx_shutdown.try_recv() {
                Ok(()) => {
                    info!("SMR thread is terminating");
                    return Ok(());
                }
                Err(TryRecvError::Empty) => {}
                Err(e) => return Err(e.into()),
            }

            // Update current view number
            // Try execute view
            // Sync if outdated
        }
    }
}
