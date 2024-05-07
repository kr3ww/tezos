// SPDX-FileCopyrightText: 2023 Nomadic Labs <contact@nomadic-labs.com>
//
// SPDX-License-Identifier: MIT

use crate::{
    rlp_helpers::*,
    tx_signature::{rlp_append_opt, rlp_decode_opt, TxSignature},
};
use ethbloom::{Bloom, Input};
use ethereum::Log;
use primitive_types::{H160, U256};
use rlp::{Decodable, DecoderError, Encodable, Rlp, RlpStream};

pub const TRANSACTION_HASH_SIZE: usize = 32;
pub type TransactionHash = [u8; TRANSACTION_HASH_SIZE];

#[derive(Debug, PartialEq, Clone, Copy, Eq)]
pub enum TransactionType {
    Legacy,
    Eip2930,
    Eip1559,
}

#[derive(PartialEq, Debug, Clone, Copy)]
pub enum TransactionStatus {
    Success,
    Failure,
}

pub enum TransactionDecodingError {
    InvalidEncoding,
    InvalidVectorLength,
}

impl TryFrom<&u8> for TransactionStatus {
    type Error = TransactionDecodingError;

    fn try_from(v: &u8) -> Result<Self, Self::Error> {
        if *v == 0 {
            Ok(Self::Failure)
        } else if *v == 1 {
            Ok(Self::Success)
        } else {
            Err(TransactionDecodingError::InvalidEncoding)
        }
    }
}

impl From<TransactionStatus> for u8 {
    fn from(v: TransactionStatus) -> Self {
        match v {
            TransactionStatus::Failure => 0u8,
            TransactionStatus::Success => 1u8,
        }
    }
}

impl TryFrom<&u8> for TransactionType {
    type Error = TransactionDecodingError;

    fn try_from(v: &u8) -> Result<Self, Self::Error> {
        if *v == 0 {
            Ok(Self::Legacy)
        } else if *v == 1 {
            Ok(Self::Eip2930)
        } else if *v == 2 {
            Ok(Self::Eip1559)
        } else {
            Err(TransactionDecodingError::InvalidEncoding)
        }
    }
}

impl From<TransactionType> for u8 {
    fn from(v: TransactionType) -> Self {
        match v {
            TransactionType::Legacy => 0u8,
            TransactionType::Eip2930 => 1u8,
            TransactionType::Eip1559 => 2u8,
        }
    }
}

#[derive(Debug, PartialEq, Clone)]
pub struct IndexedLog {
    pub log: Log,
    /// Position of the log within a block.
    pub index: u64,
}

impl Encodable for IndexedLog {
    fn rlp_append(&self, stream: &mut RlpStream) {
        stream.begin_list(2);
        stream.append(&self.log);
        append_u64_le(stream, &self.index);
    }
}

impl Decodable for IndexedLog {
    fn decode(decoder: &Rlp<'_>) -> Result<Self, DecoderError> {
        if !decoder.is_list() {
            return Err(DecoderError::RlpExpectedToBeList);
        }
        if Ok(2) != decoder.item_count() {
            return Err(DecoderError::RlpIncorrectListLen);
        }
        let mut it = decoder.iter();
        let log: Log = decode_field(&next(&mut it)?, "log")?;
        let index: u64 = decode_field_u64_le(&next(&mut it)?, "index")?;
        Ok(Self { log, index })
    }
}

/// Information related to transactions used to reconstruct transaction
/// objects and receipts in the EVM node.
#[derive(Debug, PartialEq, Clone)]
pub struct TransactionInfo {
    /// Hash of the transaction.
    pub hash: TransactionHash,
    /// Integer of the transactions index position in the block.
    pub index: u32,
    /// Block number where this transaction was in.
    pub block_number: U256,
    /// Address of the sender.
    pub from: H160,
    /// Address of the receiver. null when its a contract creation transaction.
    pub to: Option<H160>,
    /// The total amount of gas used when this transaction was executed in the block
    pub cumulative_gas_used: U256,
    /// The sum of the base fee and tip paid per unit of gas.
    pub effective_gas_price: U256,
    /// The amount of gas used by this specific transaction alone.
    pub gas_used: U256,
    /// The contract address created, if the transaction was a contract creation, otherwise null.
    pub contract_address: Option<H160>,
    /// The logs emitted during contract execution.
    pub logs: Vec<IndexedLog>,
    /// The bloom filter corresponding to the logs.
    /// It basically contains all addresses and topics from log objects.
    pub logs_bloom: Bloom,
    /// Transaction type.
    pub type_: TransactionType,
    /// Transaction status.
    pub status: TransactionStatus,
    /// The amount of gas set by the sender.
    pub sender_gas: U256,
    /// The amount of gas price provided by the sender in Wei.
    pub sender_gas_price: U256,
    /// The data send along with the transaction.
    pub input: Vec<u8>,
    /// The number of transactions made by the sender prior to this one.
    pub nonce: u64,
    /// Value transferred in Wei.
    pub value: U256,
    /// ECDSA signature
    pub signature: Option<TxSignature>,
}

// DO NOT RENAME: function name is used during benchmark
// Never inlined when the kernel is compiled for benchmarks, to ensure the
// function is visible in the profiling results.
#[cfg_attr(feature = "benchmark", inline(never))]
pub fn logs_to_bloom(logs: &[IndexedLog]) -> Bloom {
    let mut bloom = Bloom::default();
    // According to
    // https://github.com/ethereum/go-ethereum/blob/41ee96fdfee5924004e8fbf9bbc8aef783893917/core/types/bloom9.go#L119
    for log in logs {
        bloom.accrue(Input::Raw(log.log.address.as_bytes()));
        for topic in log.log.topics.iter() {
            bloom.accrue(Input::Raw(topic.as_bytes()));
        }
    }
    bloom
}

impl Decodable for TransactionInfo {
    fn decode(decoder: &Rlp<'_>) -> Result<Self, DecoderError> {
        if !decoder.is_list() {
            return Err(DecoderError::RlpExpectedToBeList);
        }
        if Ok(21) != decoder.item_count() {
            return Err(DecoderError::RlpIncorrectListLen);
        }

        let mut it = decoder.iter();
        let hash: TransactionHash = decode_transaction_hash(&next(&mut it)?)?;
        let index: u32 = decode_field(&next(&mut it)?, "index")?;
        let block_number: U256 = decode_field_u256_le(&next(&mut it)?, "block_number")?;
        let from: H160 = decode_field(&next(&mut it)?, "from")?;
        let to: Option<H160> = decode_option(&next(&mut it)?, "to")?;
        let cumulative_gas_used: U256 =
            decode_field_u256_le(&next(&mut it)?, "cumulative_gas_used")?;
        let effective_gas_price: U256 =
            decode_field_u256_le(&next(&mut it)?, "effective_gas_price")?;
        let gas_used: U256 = decode_field_u256_le(&next(&mut it)?, "gas_used")?;
        let contract_address: Option<H160> =
            decode_option(&next(&mut it)?, "contract_address")?;
        let logs = decode_list(&next(&mut it)?, "logs")?;
        let logs_bloom = decode_field(&next(&mut it)?, "logs_bloom")?;
        let type_: TransactionType = decode_transaction_type(&next(&mut it)?)?;
        let status: TransactionStatus = decode_transaction_status(&next(&mut it)?)?;

        let sender_gas: U256 = decode_field_u256_le(&next(&mut it)?, "sender_gas")?;
        let sender_gas_price: U256 =
            decode_field_u256_le(&next(&mut it)?, "sender_gas_price")?;
        let input: Vec<u8> = decode_field(&next(&mut it)?, "input")?;
        let nonce: u64 = decode_field_u64_le(&next(&mut it)?, "nonce")?;
        let value: U256 = decode_field_u256_le(&next(&mut it)?, "value")?;
        let signature = rlp_decode_opt(&mut it)?;

        Ok(Self {
            hash,
            index,
            block_number,
            from,
            to,
            cumulative_gas_used,
            effective_gas_price,
            gas_used,
            contract_address,
            logs,
            logs_bloom,
            type_,
            status,
            sender_gas,
            sender_gas_price,
            input,
            nonce,
            value,
            signature,
        })
    }
}

impl Encodable for TransactionInfo {
    fn rlp_append(&self, stream: &mut RlpStream) {
        stream.begin_list(21);
        stream.append(&self.hash.to_vec());
        stream.append(&self.index);
        append_u256_le(stream, &self.block_number);
        stream.append(&self.from);
        match &self.to {
            Some(to) => stream.append(to),
            None => stream.append_empty_data(),
        };
        append_u256_le(stream, &self.cumulative_gas_used);
        append_u256_le(stream, &self.effective_gas_price);
        append_u256_le(stream, &self.gas_used);
        match &self.contract_address {
            Some(address) => stream.append(address),
            None => stream.append_empty_data(),
        };
        stream.append_list(&self.logs);
        stream.append(&self.logs_bloom);
        stream.append::<u8>(&self.type_.into());
        stream.append::<u8>(&self.status.into());

        append_u256_le(stream, &self.sender_gas);
        append_u256_le(stream, &self.sender_gas_price);
        stream.append(&self.input);
        append_u64_le(stream, &self.nonce);
        append_u256_le(stream, &self.value);

        rlp_append_opt(&self.signature, stream);
    }
}

impl TryFrom<&[u8]> for TransactionInfo {
    type Error = DecoderError;

    fn try_from(bytes: &[u8]) -> Result<Self, Self::Error> {
        Self::from_rlp_bytes(bytes)
    }
}

/// Transaction object, https://ethereum.org/en/developers/docs/apis/json-rpc/#eth_gettransactionbyhash
/// The structure is kept for the simulation results that returns the transaction
/// object to the EVM node. It is no longer used by the kernel in "normal"
/// application.
#[derive(Debug, PartialEq, Clone)]
pub struct TransactionObject {
    /// Block number where this transaction was in. null when its pending.
    pub block_number: U256,
    /// Address of the sender.
    pub from: H160,
    /// The amount of gas used by this specific transaction alone.
    pub gas_used: U256,
    /// The amount of gas price provided by the sender in Wei.
    pub gas_price: U256,
    /// Hash of the transaction.
    pub hash: TransactionHash,
    /// The data send along with the transaction.
    pub input: Vec<u8>,
    /// The number of transactions made by the sender prior to this one.
    pub nonce: u64,
    /// Address of the receiver. null when its a contract creation transaction.
    pub to: Option<H160>,
    /// Integer of the transactions index position in the block.
    pub index: u32,
    /// Value transferred in Wei.
    pub value: U256,
    /// ECDSA signature
    pub signature: Option<TxSignature>,
}

impl Decodable for TransactionObject {
    fn decode(decoder: &Rlp<'_>) -> Result<Self, DecoderError> {
        if decoder.is_list() {
            if Ok(13) == decoder.item_count() {
                let mut it = decoder.iter();
                let block_number: U256 =
                    decode_field_u256_le(&next(&mut it)?, "block_number")?;
                let from: H160 = decode_field(&next(&mut it)?, "from")?;
                let gas_used: U256 = decode_field_u256_le(&next(&mut it)?, "gas_used")?;
                let gas_price: U256 = decode_field_u256_le(&next(&mut it)?, "gas_price")?;
                let hash: TransactionHash = decode_transaction_hash(&next(&mut it)?)?;
                let input: Vec<u8> = decode_field(&next(&mut it)?, "input")?;
                let nonce: u64 = decode_field_u64_le(&next(&mut it)?, "nonce")?;
                let to: Option<H160> = decode_option(&next(&mut it)?, "to")?;
                let index: u32 = decode_field(&next(&mut it)?, "index")?;
                let value: U256 = decode_field_u256_le(&next(&mut it)?, "value")?;
                let signature = rlp_decode_opt(&mut it)?;
                Ok(Self {
                    block_number,
                    from,
                    gas_used,
                    gas_price,
                    hash,
                    input,
                    nonce,
                    to,
                    index,
                    value,
                    signature,
                })
            } else {
                Err(DecoderError::RlpIncorrectListLen)
            }
        } else {
            Err(DecoderError::RlpExpectedToBeList)
        }
    }
}

impl Encodable for TransactionObject {
    fn rlp_append(&self, stream: &mut RlpStream) {
        stream.begin_list(13);
        append_u256_le(stream, &self.block_number);
        stream.append(&self.from);
        append_u256_le(stream, &self.gas_used);
        append_u256_le(stream, &self.gas_price);
        stream.append(&self.hash.to_vec());
        stream.append(&self.input);
        append_u64_le(stream, &self.nonce);
        match &self.to {
            Some(to) => stream.append(to),
            None => stream.append_empty_data(),
        };
        stream.append(&self.index);
        append_u256_le(stream, &self.value);
        rlp_append_opt(&self.signature, stream);
    }
}
