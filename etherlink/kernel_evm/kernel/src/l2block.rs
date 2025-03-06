use tezos_ethereum::block::EthBlock;
use tezos_tezos::block::TezBlock;

use crate::blueprint_storage::{BlockHeader, ChainHeader};

#[derive(PartialEq, Debug)]
pub enum L2Block {
    Etherlink(Box<EthBlock>),
    Tezlink(TezBlock),
}

impl L2Block {
    pub fn header(self) -> BlockHeader<ChainHeader> {
        match self {
            Self::Etherlink(block) => (*block).into(),
            Self::Tezlink(block) => block.into(),
        }
    }
}
