// SPDX-FileCopyrightText: 2023-2024 Functori <contact@functori.com>
//
// SPDX-License-Identifier: MIT

use primitive_types::U256;
use rlp::{Decodable, DecoderError, Encodable};
use tezos_crypto_rs::hash::{BlockHash, HashTrait};
use tezos_ethereum::rlp_helpers::{
    append_timestamp, decode_field, decode_timestamp, next,
};
use tezos_smart_rollup::types::Timestamp;

#[derive(PartialEq, Debug)]
pub struct TezBlock {
    pub number: U256,
    pub hash: BlockHash,
    pub timestamp: Timestamp,
    pub previous_hash: BlockHash,
}

impl TezBlock {
    pub fn genesis_block_hash() -> BlockHash {
        BlockHash::from_base58_check(
            "BLockGenesisGenesisGenesisGenesisGenesisGeneskvg68z",
        )
        .unwrap()
    }
}

pub fn encode_rlp_block_hash(stream: &mut rlp::RlpStream, hash: &BlockHash) {
    stream.append(&hash.as_ref());
}

impl Encodable for TezBlock {
    fn rlp_append(&self, stream: &mut rlp::RlpStream) {
        stream.begin_list(4);
        stream.append(&self.number);
        encode_rlp_block_hash(stream, &self.hash);
        append_timestamp(stream, self.timestamp);
        encode_rlp_block_hash(stream, &self.previous_hash);
    }
}

pub fn decode_rlp_block_hash(decoder: &rlp::Rlp<'_>) -> Result<BlockHash, DecoderError> {
    let hash = decoder.decoder().decode_value(|bytes| {
        BlockHash::try_from_bytes(bytes)
            .map_err(|_| DecoderError::Custom("Block hash can't decode"))
    })?;
    Ok(hash)
}

impl Decodable for TezBlock {
    fn decode(decoder: &rlp::Rlp) -> Result<Self, rlp::DecoderError> {
        if decoder.item_count() != Ok(4) {
            return Err(DecoderError::RlpIncorrectListLen);
        }
        let mut it = decoder.iter();
        let number: U256 = decode_field(&next(&mut it)?, "number")?;
        let hash = decode_rlp_block_hash(&next(&mut it)?)?;
        let timestamp = decode_timestamp(&next(&mut it)?)?;
        let previous_hash = decode_rlp_block_hash(&next(&mut it)?)?;
        Ok(Self {
            number,
            hash,
            timestamp,
            previous_hash,
        })
    }
}

#[cfg(test)]
mod tests {
    use primitive_types::U256;
    use tezos_smart_rollup::types::Timestamp;

    use super::TezBlock;
    use rlp::{Decodable, Encodable};

    #[cfg(test)]
    pub fn rlp_roundtrip<S: Encodable + Decodable + PartialEq + std::fmt::Debug>(v: S) {
        use tezos_ethereum::rlp_helpers;

        let bytes = v.rlp_bytes();
        let v2: S = rlp_helpers::FromRlpBytes::from_rlp_bytes(&bytes)
            .expect("Should be decodable");
        assert_eq!(v, v2, "Roundtrips failed on {:?}", v)
    }

    fn dummy_tezblock() -> TezBlock {
        let number = U256::one();
        let timestamp = Timestamp::from(0);
        let previous_hash = TezBlock::genesis_block_hash();
        TezBlock {
            number,
            hash: TezBlock::genesis_block_hash(),
            timestamp,
            previous_hash,
        }
    }

    #[test]
    fn test_block_rlp_roundtrip() {
        rlp_roundtrip(dummy_tezblock());
    }
}
