// SPDX-FileCopyrightText: 2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

use chrono::Utc;
use serde::{
    de::{self, Visitor},
    Deserialize, Deserializer, Serialize, Serializer,
};

use core::fmt;
use std::fmt::Debug;

use crate::hex_string::HexString;
use dsn_types::topic::{HasTopic, Topic};

// TODO: Handle serialization and deserialization of hex datatype
// properly

/// Transaction type: a list of bytes serialized in hex format.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct Transaction(#[serde(with = "hex")] pub Vec<u8>);

/// Delayed transaction hash: A list of bytes serialized in hex format.
#[derive(Debug, Clone, Serialize, PartialEq, Deserialize, Eq)]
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

    #[serde(
        serialize_with = "serialize_hex_to_u64",
        deserialize_with = "deserialize_hex_to_u64"
    )]
    pub current_blueprint_number: u64,

    pub previous_block_hash: BlockHash,
}

// Serializer for u64 to hex string with '0x' prefix.
fn serialize_hex_to_u64<S>(value: &u64, serializer: S) -> Result<S::Ok, S::Error>
where
    S: Serializer,
{
    // Convert the u64 to a hex string and prefix it with '0x'.
    let hex_string = format!("0x{:x}", value);
    serializer.serialize_str(&hex_string)
}

// Custom deserializer for strings (hex "0x1234" or base-10) to u64.
fn deserialize_hex_to_u64<'de, D>(deserializer: D) -> Result<u64, D::Error>
where
    D: Deserializer<'de>,
{
    struct HexStringVisitor;

    impl<'de> Visitor<'de> for HexStringVisitor {
        type Value = u64;

        fn expecting(&self, formatter: &mut fmt::Formatter) -> fmt::Result {
            formatter.write_str("a hex string starting with '0x'")
        }

        fn visit_str<E>(self, value: &str) -> Result<u64, E>
        where
            E: de::Error,
        {
            if let Some(hex_str) = value.strip_prefix("0x") {
                u64::from_str_radix(hex_str, 16).map_err(E::custom)
            } else {
                value.parse::<u64>().map_err(E::custom)
            }
        }
    }

    deserializer.deserialize_str(HexStringVisitor)
}

impl HasTopic for Proposal {
    fn topic() -> Topic {
        Topic(1u8)
    }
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
            .field("previous_block_hash", &self.previous_block_hash)
            .field("timestamp", &self.timestamp)
            .field("current_blueprint_number", &self.current_blueprint_number)
            .finish()
    }
}

/// [Preblock]s are produced by the sequencer as the result of
/// validating and acknowledging a proposal.
#[derive(Debug, Clone, Serialize, PartialEq, Deserialize)]
pub struct Preblock(pub Proposal);
