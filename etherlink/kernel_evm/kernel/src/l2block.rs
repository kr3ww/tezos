use primitive_types::{H256, U256};
use rlp::DecoderError;
use tezos_ethereum::{
    block::EthBlock, rlp_helpers::VersionedEncoding, transaction::TransactionHash,
};
use tezos_smart_rollup::types::Timestamp;
use tezos_tezos::block::TezBlock;

use crate::{
    blueprint_storage::{BlockHeader, ChainHeader},
    chains::ChainFamily,
};

#[derive(PartialEq, Debug)]
pub enum L2Block {
    Etherlink(Box<EthBlock>),
    Tezlink(TezBlock),
}

#[allow(dead_code)]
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

    pub fn header(self) -> BlockHeader<ChainHeader> {
        match self {
            Self::Etherlink(block) => (*block).into(),
            Self::Tezlink(block) => block.into(),
        }
    }

    pub fn hash(&self) -> H256 {
        match self {
            Self::Etherlink(block) => block.hash,
            Self::Tezlink(block) => block.hash,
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
