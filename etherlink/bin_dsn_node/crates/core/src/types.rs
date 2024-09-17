// SPDX-FileCopyrightText: 2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

use chrono::Utc;
use serde::{Deserialize, Serialize};
use sha3::{Digest, Keccak256};
use tezos_ethereum::tx_common::EthereumTransactionCommon;

use std::fmt::Debug;

use crate::hex_string::HexString;

// TODO: Handle serialization and deserialization of hex datatype
// properly

/// Transaction type: a list of bytes serialized in hex format.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct Transaction(#[serde(with = "hex")] pub Vec<u8>);

/// Delayed transaction hash: A list of bytes serialized in hex format.
#[derive(Debug, Clone, Serialize, PartialEq, Deserialize)]
pub struct DelayedTransactionHash(pub [u8; 32]);

/// Etherlink block hash: A list of bytes serialized in hex format with '0x' prefix.
#[derive(Debug, Clone, Serialize, PartialEq, Deserialize)]
pub struct BlockHash(pub HexString);

/// Proposals received by the sequencer. It contains the
/// transactions and delayed transaction hashes to be included in the
/// next [Preblock], together with other metadata such as the
/// blueprint number, the timestamp, and the [BlockHash] of the latest
/// Etherlink block.
#[derive(Clone, Serialize, PartialEq, Deserialize)]
pub struct Proposal {
    pub transactions: Vec<Transaction>,

    pub delayed_transaction_hashes: Vec<DelayedTransactionHash>,

    // pub previous_block_hash: BlockHash,
    pub timestamp: chrono::DateTime<Utc>,

    // TODO: https://gitlab.com/tezos/tezos/-/issues/7201
    // Deserialize String starting with '0x' prefix as u64.
    pub current_blueprint_number: usize,

    pub blueprint_hash: [u8; 32],
}

/// Custom [Debug] implementation for [Proposal].
/// It differs from the implementation that would be provided by
/// the `[derive(Debug)]` macro, in that transactions and delayed
/// transaction hashes vectores are replaced with the corresponding length.
impl Debug for Proposal {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("Proposal")
            .field("transactions", &self.transactions.len())
            .field(
                "delayed_transaction_hashes",
                &self.delayed_transaction_hashes.len(),
            )
            // .field("previous_block_hash", &self.previous_block_hash)
            .field("timestamp", &self.timestamp)
            .field("current_blueprint_number", &self.current_blueprint_number)
            .field("blueprint_hash", &self.blueprint_hash)
            .finish()
    }
}

impl Proposal {
    pub fn verify_blueprint_hash(&self) -> bool {
        let mut concat_hash: Vec<u8> = vec![];
        for tx in &self.transactions {
            if let Ok(transaction) = EthereumTransactionCommon::try_from(tx.0.as_slice()) {
                if transaction.data.len() < 32 {
                    return false;
                } else {
                    concat_hash.extend_from_slice(&transaction.data[..32]);
                }
            } else {
                return false;
            }
        }

        for delayed_tx in &self.delayed_transaction_hashes {
            concat_hash.extend_from_slice(&delayed_tx.0)
        }
        let hash: [u8; 32] = Keccak256::digest(concat_hash).into();
        self.blueprint_hash == hash
    }
}

/// [Preblock]s are produced by the sequencer as the result of
/// validating and acknowledging a proposal.
#[derive(Debug, Clone, Serialize, PartialEq, Deserialize)]
pub struct Preblock(pub Proposal);
