// SPDX-FileCopyrightText: 2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MITxw

use std::collections::BTreeMap;

use dsn_core::types::{DelayedTransactionHash, Preblock, Proposal};
use dsn_types::{
    attested_blueprint::AttestedBlueprint,
    signature::{public_key_to_h160, Signature},
};
use ethers::types::H160;
use sha3::{Digest, Keccak256};
use tezos_ethereum::{rlp_helpers::FromRlpBytes, tx_common::EthereumTransactionCommon};
use threshold_encryption::{
    decryption_share::DSH, encrypted_payload::EncryptedPayload, key_shares::PublicKeyShare,
};
use tokio::sync::{broadcast, mpsc};
use tracing::{debug, error, info, warn};

use crate::{
    config::SequencerConfig, error::SequencerError, sequencer_blueprint::SequencerBlueprint,
};

pub async fn verify_attested_blueprint(
    attested_blueprint: AttestedBlueprint,
    proposal: Proposal,
    keyholder_keyshare_map: BTreeMap<H160, PublicKeyShare>,
) -> Vec<DSH> {
    // If one of the decryption shares are invalid, the whole attested_blueprint would be considered invalid
    // returns vec![] if attested_blueprint is invalid
    if attested_blueprint.decryption_key_shares.len() != proposal.transactions.len() {
        return vec![];
    }
    let mut signed_content = vec![];
    signed_content.extend_from_slice(&attested_blueprint.blueprint_index.to_le_bytes());
    // TODO compute tx_ordering
    let decryption_shares_bytes: Vec<u8> = attested_blueprint
        .decryption_key_shares
        .clone()
        .into_iter()
        .map(|share| rlp::encode(&share))
        .flat_map(|b| b.as_ref().to_vec())
        .collect();
    signed_content.extend_from_slice(decryption_shares_bytes.as_slice());
    let digest: [u8; 32] = Keccak256::digest(signed_content).into();
    let public_key_result = attested_blueprint.signature.recover_pubkey(&digest);
    if let Ok(public_key) = public_key_result {
        if let Some(public_keyshare) = keyholder_keyshare_map.get(&public_key_to_h160(&public_key))
        {
            let mut dsh_list: Vec<DSH> = vec![];
            for i in 0..attested_blueprint.decryption_key_shares.len() {
                let decryption_share = &attested_blueprint.decryption_key_shares[i];
                if let Ok(transaction) =
                    EthereumTransactionCommon::try_from(proposal.transactions[i].0.as_slice())
                {
                    if let Ok(encrypted_payload) =
                        EncryptedPayload::from_rlp_bytes(&transaction.data[32..])
                    {
                        if let Ok(ciphertext) = encrypted_payload.ciphertext.verify_decode() {
                            if let Ok(dsh) =
                                decryption_share.verify_decode(&ciphertext, public_keyshare)
                            {
                                dsh_list.push(dsh);
                            } else {
                                return vec![];
                            }
                        } else {
                            return vec![];
                        }
                    } else {
                        return vec![];
                    }
                } else {
                    return vec![];
                }
            }
            dsh_list
        } else {
            vec![]
        }
    } else {
        vec![]
    }
}

pub struct SequencerRunner {
    rx_proposal: mpsc::Receiver<Proposal>,
    tx_blueprints: broadcast::Sender<Preblock>,
    rx_shutdown: broadcast::Receiver<()>,
    config: SequencerConfig,
}

impl SequencerRunner {
    pub fn new(
        rx_proposal: mpsc::Receiver<Proposal>,
        tx_blueprints: broadcast::Sender<Preblock>,
        rx_shutdown: broadcast::Receiver<()>,
        config: SequencerConfig,
    ) -> Self {
        Self {
            rx_proposal,
            tx_blueprints,
            rx_shutdown,
            config,
        }
    }

    async fn run_inner(&mut self) -> Result<(), SequencerError> {
        info!("Starting threshold encryption protocol");
        loop {
            tokio::select! {
                Some(proposal) = self.rx_proposal.recv() => {
                    debug!("Received proposal {proposal:?}");

                    //TODO: Persist preblock once processed. Needed in the case of disconnections and catchup from EVM node is needed.

                    // TODO: implement processing of proposal

                    // let sequencer_blueprint = SequencerBlueprint {
                    //     signatures: vec![Signature([1; 65])],
                    //     bundle_content_bytes: vec![vec![1, 2, 3], vec![4, 5, 6], vec![7, 8, 9]],
                    //     delayed_transaction_hashes: vec![DelayedTransactionHash([1; 32])],
                    // };

                    if let Err(_) = self.tx_blueprints.send(Preblock(proposal)) {
                        warn!("Cannot broadcast blueprint: is the sequencer shutting down?")
                    };
                    tokio::time::sleep(self.config.min_block_time).await;
                },
                _ = self.rx_shutdown.recv() => {
                    return Ok(())
                }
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
