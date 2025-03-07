// SPDX-FileCopyrightText: 2023-2024 Functori <contact@functori.com>
//
// SPDX-License-Identifier: MIT

use cryptoxide::hashing::sha256;
use primitive_types::U256;
use rlp::{Decodable, DecoderError, Encodable, Rlp, RlpStream};
use tezos_crypto_rs::{
    base58::FromBase58CheckError,
    hash::{BlockHash, HashTrait},
};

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
    fn hash(
        number: &U256,
        timestamp: &Timestamp,
        previous_hash: &BlockHash,
    ) -> Result<BlockHash, FromBase58CheckError> {
        let mut data = number.to_string();
        data.push_str(&timestamp.i64().to_string());
        data.push_str(&BlockHash::to_base58_check(previous_hash));
        let encoded_data = hex::encode(&data);
        let hashed_data = sha256(encoded_data.as_bytes());
        let hash_type = BlockHash::hash_type();
        let b58_hash = hash_type
            .hash_to_b58check(&hashed_data)
            .map_err(|_| FromBase58CheckError::InvalidBase58)?;
        let hash = BlockHash::from_base58_check(&b58_hash)?;
        Ok(hash)
    }

    pub fn new(
        number: U256,
        timestamp: Timestamp,
        previous_hash: BlockHash,
    ) -> Result<Self, FromBase58CheckError> {
        let hash = Self::hash(&number, &timestamp, &previous_hash)?;
        Ok(Self {
            number,
            hash,
            timestamp,
            previous_hash,
        })
    }

    pub fn genesis_block_hash() -> BlockHash {
        BlockHash::from_base58_check(
            "BLockGenesisGenesisGenesisGenesisGenesisGeneskvg68z",
        )
        .unwrap()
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

    #[test]
    fn test_create_a_tezos_block() {
        let number = U256::one();
        let timestamp = Timestamp::from(0);
        let previous_hash = TezBlock::genesis_block_hash();
        let block = TezBlock::new(number, timestamp, previous_hash);
        match block {
            Ok(_) => (),
            Err(err) => panic!("Block creation failed {:?}", err),
        }
    }
}
