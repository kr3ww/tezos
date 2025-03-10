use primitive_types::H256;
use rlp::Encodable;
use tezos_crypto_rs::hash::BlockHash;
use tezos_ethereum::block::EthBlock;
use tezos_tezos::block::{encode_rlp_block_hash, TezBlock};

use crate::blueprint_storage::BlockHeader;

#[allow(dead_code)]
#[derive(PartialEq, Debug, Clone)]
pub enum L2BlockHash {
    Etherlink(H256),
    Tezlink(BlockHash),
}

// This implementation of L2BlockHash is wrong and should be remove
// It just exists to pass compile and pass the test-suite
impl L2BlockHash {
    pub fn h256(&self) -> H256 {
        match self {
            Self::Etherlink(hash) => *hash,
            Self::Tezlink(_) => H256::zero(),
        }
    }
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

#[derive(PartialEq, Debug)]
pub enum L2Block {
    Etherlink(Box<EthBlock>),
    Tezlink(TezBlock),
}

impl L2Block {
    pub fn header(self) -> BlockHeader {
        match self {
            Self::Etherlink(block) => (*block).into(),
            Self::Tezlink(block) => block.into(),
        }
    }
}
