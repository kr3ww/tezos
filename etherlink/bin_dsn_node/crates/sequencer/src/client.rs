// SPDX-FileCopyrightText: 2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

use dsn_core::types::{Preblock, Proposal};
use tokio::sync::{broadcast, mpsc};

use crate::{error::SequencerError, sequencer_blueprint::SequencerBlueprint};

#[derive(Debug)]
pub struct SequencerClient {
    tx_proposals: mpsc::Sender<Proposal>,
    rx_blueprints: broadcast::Receiver<Preblock>,
}

impl SequencerClient {
    pub fn new(
        tx_proposals: mpsc::Sender<Proposal>,
        rx_blueprints: broadcast::Receiver<Preblock>,
    ) -> Self {
        Self {
            tx_proposals,
            rx_blueprints,
        }
    }

    pub async fn submit_proposal(&self, proposal: Proposal) -> Result<(), SequencerError> {
        self.tx_proposals
            .send(proposal.clone())
            .await
            .map_err(Into::into)
    }

    pub async fn blueprint_streams(&self) -> broadcast::Receiver<Preblock> {
        self.rx_blueprints.resubscribe()
    }
}

impl Clone for SequencerClient {
    fn clone(&self) -> Self {
        Self {
            tx_proposals: self.tx_proposals.clone(),
            rx_blueprints: self.rx_blueprints.resubscribe(),
        }
    }
}
