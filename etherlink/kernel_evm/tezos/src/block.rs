// SPDX-FileCopyrightText: 2025 Functori <contact@functori.com>
//
// SPDX-License-Identifier: MIT

use cryptoxide::hashing::sha256;
use primitive_types::{H256, U256};
use rlp::{Decodable, DecoderError, Encodable, Rlp, RlpStream};

use tezos_ethereum::rlp_helpers::{
    append_timestamp, decode_field, decode_timestamp, next,
};
use tezos_smart_rollup::types::Timestamp;

#[derive(PartialEq, Debug)]
pub struct TezBlock {
    pub number: U256,
    pub hash: H256,
    pub timestamp: Timestamp,
    pub previous_hash: H256,
}

impl TezBlock {
    pub fn genesis_block_hash() -> H256 {
        H256([0xff; 32])
    }

    fn hash(number: &U256, timestamp: &Timestamp, previous_hash: &H256) -> H256 {
        let mut data = number.to_string();
        data.push_str(&timestamp.i64().to_string());
        data.push_str(&previous_hash.to_string());
        let encoded_data = hex::encode(&data);
        let hashed_data = sha256(encoded_data.as_bytes());
        H256::from(hashed_data)
    }

    pub fn new(number: U256, timestamp: Timestamp, previous_hash: H256) -> Self {
        let hash = Self::hash(&number, &timestamp, &previous_hash);
        Self {
            number,
            hash,
            timestamp,
            previous_hash,
        }
    }

    pub fn to_bytes(&self) -> Vec<u8> {
        let mut stream = RlpStream::new();
        self.rlp_append(&mut stream);
        stream.out().into()
    }

    pub fn from_bytes(bytes: &[u8]) -> Result<Self, DecoderError> {
        let rlp = Rlp::new(bytes);
        Self::decode(&rlp)
    }
}

impl Encodable for TezBlock {
    fn rlp_append(&self, stream: &mut rlp::RlpStream) {
        stream.begin_list(4);
        stream.append(&self.number);
        stream.append(&self.hash);
        append_timestamp(stream, self.timestamp);
        stream.append(&self.previous_hash);
    }
}

impl Decodable for TezBlock {
    fn decode(decoder: &rlp::Rlp) -> Result<Self, rlp::DecoderError> {
        if decoder.item_count() != Ok(4) {
            return Err(DecoderError::RlpIncorrectListLen);
        }
        let mut it = decoder.iter();
        let number: U256 = decode_field(&next(&mut it)?, "number")?;
        let hash = decode_field(&next(&mut it)?, "hash")?;
        let timestamp = decode_timestamp(&next(&mut it)?)?;
        let previous_hash = decode_field(&next(&mut it)?, "previous_hash")?;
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
        assert_eq!(v, v2, "Roundtrip failed on {:?}", v)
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
