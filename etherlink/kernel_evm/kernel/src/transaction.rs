use crate::bridge::Deposit;
use crate::fees::tx_execution_gas_limit;

use crate::tick_model::constants::BASE_GAS;
use evm_execution::fa_bridge::{deposit::FaDeposit, FA_DEPOSIT_PROXY_GAS_LIMIT};
use evm_execution::EthereumError;
use rlp::{Decodable, DecoderError, Encodable};
use sha3::{Digest, Keccak256};
use tezos_ethereum::block::BlockFees;
use tezos_ethereum::rlp_helpers::{decode_field, decode_tx_hash, next};
use tezos_ethereum::transaction::{TransactionHash, TransactionType};
use tezos_ethereum::tx_common::EthereumTransactionCommon;

pub trait TransactionL2: Encodable + Decodable + Clone + std::fmt::Debug {
    // A transaction L2 has a Hash type
    type Hash: IntoIterator<Item = u8>
        + std::fmt::Debug
        + Clone
        + PartialEq
        + Encodable
        + Decodable
        + std::convert::AsRef<[u8]>;

    // A function to decode a transaction hash from an RLP item
    fn decode_tx_hash(item: rlp::Rlp<'_>) -> Result<Self::Hash, DecoderError>;

    // A decode function
    fn from_bytes(bytes: &[u8]) -> Result<Self, DecoderError>;

    // Encode function
    fn to_bytes(&self) -> Vec<u8>;

    // Encode function for Hash
    fn tx_hash_to_u8(hash: &Self::Hash) -> &[u8];

    // Function to hash a transaction
    fn hash_body(data: &[u8]) -> Self::Hash;

    // Function that tries to convert a slice of u8 to a transaction hash
    fn hash_try_into(hash: &[u8]) -> Option<Self::Hash>;

    // The size of the transaction to compute the fees
    fn l2_data_size(&self) -> u64;

    // Deposit is a specific notion of the kernel so we need to implement how
    // we're going to hash it
    fn hash_deposit(seed: &[u8], deposit: &Deposit) -> Self::Hash;

    // Same as Deposit
    fn hash_fa_deposit(seed: &[u8], fa_deposit: &FaDeposit) -> Self::Hash;
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct EthHash(pub TransactionHash);

impl IntoIterator for EthHash {
    type Item = u8;

    type IntoIter = <TransactionHash as IntoIterator>::IntoIter;

    fn into_iter(self) -> Self::IntoIter {
        self.0.into_iter()
    }
}

impl From<TransactionHash> for EthHash {
    fn from(v: TransactionHash) -> Self {
        Self(v)
    }
}

impl Encodable for EthHash {
    fn rlp_append(&self, s: &mut rlp::RlpStream) {
        s.encoder().encode_value(&self.0);
    }
}

impl Decodable for EthHash {
    fn decode(decoder: &rlp::Rlp) -> Result<Self, rlp::DecoderError> {
        let hash: Vec<u8> = decoder.as_val()?;
        let hash = hash
            .try_into()
            .map_err(|_| DecoderError::Custom("expected a vec of 32 elements"))?;
        Ok(EthHash(hash))
    }
}

impl AsRef<[u8]> for EthHash {
    fn as_ref(&self) -> &[u8] {
        &self.0
    }
}

impl TransactionL2 for EthereumTransactionCommon {
    type Hash = EthHash;

    fn decode_tx_hash(item: rlp::Rlp<'_>) -> Result<Self::Hash, DecoderError> {
        let tx_hash = decode_tx_hash(item)?;
        Ok(EthHash(tx_hash))
    }

    fn from_bytes(bytes: &[u8]) -> Result<Self, DecoderError> {
        EthereumTransactionCommon::from_bytes(bytes)
    }

    fn to_bytes(&self) -> Vec<u8> {
        EthereumTransactionCommon::to_bytes(self)
    }

    fn tx_hash_to_u8(hash: &Self::Hash) -> &[u8] {
        &hash.0
    }

    fn hash_try_into(hash: &[u8]) -> Option<Self::Hash> {
        let tx_hash: TransactionHash = hash.try_into().ok()?;
        Some(EthHash(tx_hash))
    }

    fn hash_body(data: &[u8]) -> Self::Hash {
        let tx_hash: TransactionHash = Keccak256::digest(data).into();
        EthHash(tx_hash)
    }

    fn l2_data_size(&self) -> u64 {
        self.data.len() as u64
    }

    fn hash_deposit(seed: &[u8], deposit: &Deposit) -> Self::Hash {
        let tx_hash: TransactionHash = deposit.hash(seed).into();
        EthHash(tx_hash)
    }

    fn hash_fa_deposit(seed: &[u8], fa_deposit: &FaDeposit) -> Self::Hash {
        let tx_hash: TransactionHash = fa_deposit.hash(seed).into();
        EthHash(tx_hash)
    }
}

#[allow(clippy::large_enum_variant)]
#[derive(Debug, PartialEq, Clone)]
pub enum TransactionContent<Tx: TransactionL2> {
    L2(Tx),
    Deposit(Deposit),
    L2Delayed(Tx),
    FaDeposit(FaDeposit),
}

const ETHEREUM_TX_TAG: u8 = 1;
const DEPOSIT_TX_TAG: u8 = 2;
const ETHEREUM_DELAYED_TX_TAG: u8 = 3;
const FA_DEPOSIT_TX_TAG: u8 = 4;

impl<Tx: TransactionL2> Encodable for TransactionContent<Tx> {
    fn rlp_append(&self, stream: &mut rlp::RlpStream) {
        stream.begin_list(2);
        match &self {
            TransactionContent::L2(eth) => {
                stream.append(&ETHEREUM_TX_TAG);
                eth.rlp_append(stream)
            }
            TransactionContent::Deposit(dep) => {
                stream.append(&DEPOSIT_TX_TAG);
                dep.rlp_append(stream)
            }
            TransactionContent::L2Delayed(eth) => {
                stream.append(&ETHEREUM_DELAYED_TX_TAG);
                eth.rlp_append(stream)
            }
            TransactionContent::FaDeposit(fa_dep) => {
                stream.append(&FA_DEPOSIT_TX_TAG);
                fa_dep.rlp_append(stream)
            }
        }
    }
}

impl<Tx: TransactionL2> Decodable for TransactionContent<Tx> {
    fn decode(decoder: &rlp::Rlp) -> Result<Self, DecoderError> {
        if !decoder.is_list() {
            return Err(DecoderError::RlpExpectedToBeList);
        }
        if decoder.item_count()? != 2 {
            return Err(DecoderError::RlpIncorrectListLen);
        }
        let tag: u8 = decoder.at(0)?.as_val()?;
        let tx = decoder.at(1)?;
        match tag {
            DEPOSIT_TX_TAG => {
                let deposit = Deposit::decode(&tx)?;
                Ok(Self::Deposit(deposit))
            }
            ETHEREUM_TX_TAG => {
                let eth = Tx::decode(&tx)?;
                Ok(Self::L2(eth))
            }
            ETHEREUM_DELAYED_TX_TAG => {
                let eth = Tx::decode(&tx)?;
                Ok(Self::L2Delayed(eth))
            }
            FA_DEPOSIT_TX_TAG => {
                let fa_deposit = FaDeposit::decode(&tx)?;
                Ok(Self::FaDeposit(fa_deposit))
            }
            _ => Err(DecoderError::Custom("Unknown transaction tag.")),
        }
    }
}

#[derive(Debug, PartialEq, Clone)]
pub struct Transaction<Tx: TransactionL2> {
    pub tx_hash: Tx::Hash,
    pub content: TransactionContent<Tx>,
}

impl<Tx: TransactionL2> Transaction<Tx> {
    pub fn data_size(&self) -> u64 {
        match &self.content {
            TransactionContent::Deposit(_) => 0,
            TransactionContent::L2(e) | TransactionContent::L2Delayed(e) => {
                // FIXME: probably need to take into account the access list
                e.l2_data_size()
            }
            TransactionContent::FaDeposit(_) => 0,
        }
    }

    pub fn is_delayed(&self) -> bool {
        match &self.content {
            TransactionContent::Deposit(_)
            | TransactionContent::L2Delayed(_)
            | TransactionContent::FaDeposit(_) => true,
            TransactionContent::L2(_) => false,
        }
    }
}

impl Transaction<EthereumTransactionCommon> {
    pub fn execution_gas_limit(&self, fees: &BlockFees) -> Result<u64, EthereumError> {
        match &self.content {
            TransactionContent::Deposit(_) => Ok(BASE_GAS),
            TransactionContent::L2(e) => tx_execution_gas_limit(e, fees, false),
            TransactionContent::L2Delayed(e) => tx_execution_gas_limit(e, fees, true),
            TransactionContent::FaDeposit(_) => Ok(FA_DEPOSIT_PROXY_GAS_LIMIT),
        }
    }
}

impl<Tx: TransactionL2> Encodable for Transaction<Tx> {
    fn rlp_append(&self, stream: &mut rlp::RlpStream) {
        stream.begin_list(2);
        stream.append_iter(self.tx_hash.clone());
        stream.append(&self.content);
    }
}

impl<Tx: TransactionL2> Decodable for Transaction<Tx> {
    fn decode(decoder: &rlp::Rlp) -> Result<Self, rlp::DecoderError> {
        if !decoder.is_list() {
            return Err(DecoderError::RlpExpectedToBeList);
        }
        if decoder.item_count()? != 2 {
            return Err(DecoderError::RlpIncorrectListLen);
        }
        let mut it = decoder.iter();
        let tx_hash: Tx::Hash = Tx::decode_tx_hash(next(&mut it)?)?;
        let content: TransactionContent<Tx> =
            decode_field(&next(&mut it)?, "Transaction content")?;
        Ok(Transaction { tx_hash, content })
    }
}

impl Transaction<EthereumTransactionCommon> {
    pub fn type_(&self) -> TransactionType {
        match &self.content {
            // The deposit is considered arbitrarily as a legacy transaction
            TransactionContent::Deposit(_) | TransactionContent::FaDeposit(_) => {
                TransactionType::Legacy
            }
            TransactionContent::L2(tx) | TransactionContent::L2Delayed(tx) => tx.type_,
        }
    }
}
