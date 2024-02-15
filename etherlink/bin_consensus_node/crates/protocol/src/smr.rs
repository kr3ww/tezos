use dsn_core::{storage::StorageBackend, types::Transaction};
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
pub struct SmrProtocol<S: StorageBackend> {
    pub(crate) state: ProtocolState<S>,
    pub(crate) rx_shutdown: broadcast::Receiver<()>,
    pub(crate) rx_txn_queue: mpsc::Receiver<Transaction>,
    pub(crate) tx_smr_out: mpsc::Sender<SmrMessage>,
    pub(crate) rx_smr_in: mpsc::Receiver<SmrMessage>,
    pub(crate) tx_sync_req: mpsc::Sender<SyncRequest>,
    pub(crate) rx_sync_res: mpsc::Receiver<SyncResponse>,
}

#[derive(Debug)]
pub struct SmrShell {
    pub(crate) tx_txn_queue: mpsc::Sender<Transaction>,
    pub(crate) rx_smr_out: mpsc::Receiver<SmrMessage>,
    pub(crate) tx_smr_in: mpsc::Sender<SmrMessage>,
    pub(crate) rx_sync_req: mpsc::Receiver<SyncRequest>,
    pub(crate) tx_sync_res: mpsc::Sender<SyncResponse>,
}

pub fn smr<S: StorageBackend>(
    state: ProtocolState<S>,
    rx_shutdown: broadcast::Receiver<()>,
) -> (SmrProtocol<S>, SmrShell) {
    let (tx_txn_queue, rx_txn_queue) = mpsc::channel(1024);
    let (tx_smr_out, rx_smr_out) = mpsc::channel(1024);
    let (tx_smr_in, rx_smr_in) = mpsc::channel(1024);
    let (tx_sync_req, rx_sync_req) = mpsc::channel(1024);
    let (tx_sync_res, rx_sync_res) = mpsc::channel(1024);

    let protocol = SmrProtocol {
        state,
        rx_shutdown,
        rx_txn_queue,
        tx_smr_out,
        rx_smr_in,
        tx_sync_req,
        rx_sync_res,
    };
    let shell = SmrShell {
        tx_txn_queue,
        rx_smr_out,
        tx_smr_in,
        rx_sync_req,
        tx_sync_res,
    };
    (protocol, shell)
}

impl<S: StorageBackend> SmrProtocol<S> {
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
