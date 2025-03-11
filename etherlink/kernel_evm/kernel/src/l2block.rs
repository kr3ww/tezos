use primitive_types::{H256, U256};
use rlp::{DecoderError, Encodable};
use tezos_crypto_rs::hash::BlockHash;
use tezos_ethereum::{
    block::EthBlock, rlp_helpers::VersionedEncoding, transaction::TransactionHash,
};
use tezos_smart_rollup::types::Timestamp;
use tezos_tezos::block::{encode_rlp_block_hash, TezBlock};

use crate::{
    blueprint_storage::{BlockHeader, EffectiveBlockHeader},
    chains::ChainFamily,
};

#[derive(PartialEq, Debug, Clone)]
pub enum L2BlockHash {
    Etherlink(H256),
    Tezlink(BlockHash),
}

// We should always know what kind of block we are encoding (with ChainFamily for example)
// So there's no need a add a byte to differentiate them
impl Encodable for L2BlockHash {
    fn rlp_append(&self, stream: &mut rlp::RlpStream) {
        match self {
            L2BlockHash::Etherlink(hash) => {
                stream.append(hash);
            }
            L2BlockHash::Tezlink(hash) => encode_rlp_block_hash(stream, hash),
        }
    }
}

impl L2BlockHash {
    pub fn encode(&self) -> String {
        match self {
            Self::Etherlink(hash) => hex::encode(hash),
            Self::Tezlink(hash) => BlockHash::to_base58_check(hash),
        }
    }

    pub fn as_bytes(&self) -> Vec<u8> {
        match self {
            Self::Etherlink(hash) => Vec::from(hash.as_bytes()),
            Self::Tezlink(hash) => {
                let hash_str = BlockHash::to_base58_check(hash);
                Vec::from(hash_str.as_bytes())
            }
        }
    }
}

#[derive(PartialEq, Debug)]
pub enum L2Block {
    Etherlink(Box<EthBlock>),
    Tezlink(TezBlock),
}

impl L2Block {
    pub fn number(&self) -> U256 {
        match self {
            Self::Etherlink(block) => block.number,
            Self::Tezlink(block) => block.number,
        }
    }

    pub fn timestamp(&self) -> Timestamp {
        match self {
            Self::Etherlink(block) => block.timestamp,
            Self::Tezlink(block) => block.timestamp,
        }
    }

    pub fn transactions(&self) -> Vec<TransactionHash> {
        match self {
            Self::Etherlink(block) => block.transactions.clone(),
            Self::Tezlink(_) => vec![],
        }
    }

    pub fn gas_used(&self) -> U256 {
        match self {
            Self::Etherlink(block) => block.gas_used,
            Self::Tezlink(_) => U256::zero(),
        }
    }

    pub fn header(self) -> BlockHeader<EffectiveBlockHeader> {
        match self {
            Self::Etherlink(block) => (*block).into(),
            Self::Tezlink(block) => block.into(),
        }
    }

    pub fn hash(&self) -> L2BlockHash {
        match self {
            Self::Etherlink(block) => L2BlockHash::Etherlink(block.hash),
            Self::Tezlink(block) => L2BlockHash::Tezlink(block.hash.clone()),
        }
    }

    pub fn to_bytes(&self) -> Vec<u8> {
        match self {
            Self::Etherlink(block) => block.to_bytes(),
            Self::Tezlink(block) => block.to_bytes(),
        }
    }

    #[cfg(test)]
    pub fn base_fee_per_gas(&self) -> U256 {
        use crate::fees::MINIMUM_BASE_FEE_PER_GAS;
        match self {
            Self::Etherlink(block) => block.base_fee_per_gas,
            Self::Tezlink(_) => MINIMUM_BASE_FEE_PER_GAS.into(),
        }
    }

    pub fn from_bytes(
        chain_family: &ChainFamily,
        bytes: &[u8],
    ) -> Result<L2Block, DecoderError> {
        match chain_family {
            ChainFamily::Evm => {
                Ok(L2Block::Etherlink(Box::new(EthBlock::from_bytes(bytes)?)))
            }
            ChainFamily::Michelson => Ok(L2Block::Tezlink(TezBlock::from_bytes(bytes)?)),
        }
    }
}
