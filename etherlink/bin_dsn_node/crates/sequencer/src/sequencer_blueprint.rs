use std::vec;

use chrono::Utc;

use dsn_core::types::{BlockHash, Timestamp};
use dsn_core::types::{DelayedTransactionHash, Proposal, Transaction};

use dsn_types::{
    attested_blueprint::AttestedBlueprint, threshold_encryption_payload::BundleContent,
};
use rlp::Encodable;
use rlp::RlpStream;
use serde::{Deserialize, Serialize};
use tezos_ethereum::{rlp_helpers::FromRlpBytes, tx_common::EthereumTransactionCommon};
use threshold_encryption::{
    decryption_share::{DecryptionShare, DSH},
    encrypted_payload::EncryptedPayload,
};

use dsn_core::types::{deserialize_hex_to_u64, serialize_hex_to_u64};

#[derive(Clone, Debug, Serialize, Deserialize, PartialEq, Eq)]
pub struct Preblock {
    pub transactions: Vec<Transaction>,

    pub delayed_transaction_hashes: Vec<DelayedTransactionHash>, // TODO do we want to support encrypted transactions in delayed txs?

    // pub previous_block_hash: BlockHash,
    pub timestamp: Timestamp,

    #[serde(
        serialize_with = "serialize_hex_to_u64",
        deserialize_with = "deserialize_hex_to_u64"
    )]
    pub current_blueprint_number: u64,

    pub previous_block_hash: BlockHash,

    pub decrypted_transactions: Vec<Transaction>,
    pub attestations: Vec<Transaction>, // TODO bytes as hex

    #[serde(with = "hex")]
    pub signature: Vec<u8>,
}

impl Preblock {
    pub fn new(
        proposal: &Proposal,
        attested_blueprints: Vec<AttestedBlueprint>,
        dsh_list: Vec<Vec<DSH>>,
    ) -> Option<Self> {
        // println!("hello from SequencerBlueprint::new");
        let mut bundles: Vec<Vec<u8>> = vec![];
        // println!("got DSHs {:?}", dsh_list);
        if dsh_list.len() >= 5 {
            let mut decrypted_transactions: Vec<Transaction> = vec![];
            for i in 0..proposal.transactions.len() {
                let tx = &proposal.transactions[i];

                if let Ok(transaction) = EthereumTransactionCommon::try_from(tx.0.as_slice()) {
                    if let Ok(encrypted_payload) =
                        EncryptedPayload::from_rlp_bytes(&transaction.data)
                    {
                        // TODO be defensive there will be an out-of-bound access if not enough decryption key shares provided
                        let decryption_shares: Vec<DecryptionShare> = attested_blueprints
                            .clone()
                            .into_iter()
                            .map(|bp| bp.decryption_key_shares[i].clone())
                            .collect();

                        let tx_dsh: Vec<DSH> = dsh_list.iter().map(|d| d[i]).take(4).collect();

                        // Should not fail with enough key shares
                        let combined_shares = DecryptionShare::combine(&tx_dsh).unwrap();

                        if let Ok(symmetric_key) = encrypted_payload
                            .ciphertext
                            .decrypt_checked(&combined_shares)
                        {
                            let transactions = encrypted_payload
                                .payload
                                .into_iter()
                                .map(|enc_tx| {
                                    enc_tx.decrypt_checked(&symmetric_key).map_or(
                                        Err(rlp::DecoderError::Custom(
                                            "Decoding transction failed",
                                        )),
                                        |v| EthereumTransactionCommon::try_from(v.as_slice()),
                                    )
                                })
                                .collect::<Result<Vec<_>, _>>()
                                .ok();
                            // println!("decrypted txs! {:?}", transactions);

                            if let Some(txs) = transactions.clone() {
                                let mut transaction_bytes: Vec<Transaction> =
                                    txs.iter().map(|tx| Transaction(tx.to_bytes())).collect();
                                decrypted_transactions.append(&mut transaction_bytes);
                                println!("Number of txs in blueprint: {:?}", txs.len());
                            }

                            let mut stream = RlpStream::new();
                            stream.append(&BundleContent {
                                decryption_shares,
                                decrypted_transations: transactions.unwrap_or(vec![]),
                            });
                            bundles.push(stream.out().to_vec());
                        } else {
                            let mut stream = RlpStream::new();
                            stream.append(&BundleContent {
                                decryption_shares,
                                decrypted_transations: vec![],
                            });
                            bundles.push(stream.out().to_vec());
                        }
                    }
                }
            }
            Some(Preblock {
                transactions: proposal.transactions.clone(),
                timestamp: proposal.timestamp.clone(),
                current_blueprint_number: proposal.current_blueprint_number,
                previous_block_hash: proposal.previous_block_hash.clone(),
                delayed_transaction_hashes: proposal.delayed_transaction_hashes.clone(),
                decrypted_transactions,
                attestations: attested_blueprints
                    .into_iter()
                    .map(|e| {
                        let mut stream = RlpStream::new();
                        e.rlp_append(&mut stream);
                        Transaction(stream.out().into())
                    })
                    .collect(),
                signature: proposal.signature.clone(),
            })
        } else {
            None
        }
    }

    pub fn get_output_proposal(&self, proposal: &Proposal) -> Proposal {
        Proposal {
            transactions: self
                .decrypted_transactions
                .iter()
                .map(|tx| Transaction(tx.0.to_vec()))
                .collect(),
            delayed_transaction_hashes: proposal.delayed_transaction_hashes.clone(),
            timestamp: proposal.timestamp.clone(),
            current_blueprint_number: proposal.current_blueprint_number,
            previous_block_hash: proposal.previous_block_hash.clone(),
            signature: proposal.signature.clone(),
        }
    }
}
