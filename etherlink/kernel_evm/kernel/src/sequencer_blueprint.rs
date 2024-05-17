// SPDX-FileCopyrightText: 2023 Nomadic Labs <contact@nomadic-labs.com>
// SPDX-FileCopyrightText: 2024 Trilitech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

use primitive_types::{H256, U256};
use rlp::{Decodable, DecoderError, Encodable, Rlp, RlpStream};
use sha3::{Digest, Keccak256};
use tezos_crypto_rs::hash::Signature;
use tezos_ethereum::rlp_helpers::{
    self, append_timestamp, append_u16_le, append_u256_le, decode_field_u16_le,
    decode_field_u256_le, decode_timestamp,
};
use tezos_smart_rollup::types::Timestamp;

use crate::{attestation::Attestation, delayed_inbox::Hash};

/// Versioned blueprint type submitted by the EVM node to inbox.
///
/// Versioning is implemented in a EIP-2718 fashion by exploiting the RLP list encoding specifics:
///
/// * If the total payload of a list is more than 55 bytes long, the RLP encoding consists of a single byte with value 0xf7
/// plus the length in bytes of the length of the payload in binary form, followed by the length of the payload, followed by
/// the concatenation of the RLP encodings of the items. The range of the first byte is thus [0xf8, 0xff] (dec. [248, 255]).
///
/// * If the total payload of a list (i.e. the combined length of all its items being RLP encoded) is 0-55 bytes long,
/// the RLP encoding consists of a single byte with value 0xc0 plus the length of the payload followed by the concatenation
/// of the RLP encodings of the items. The range of the first byte is thus [0xc0, 0xf7] (dec. [192, 247]).
///
/// The encoded blueprint can be both less and more than 55 bytes long, so the upper bound for the version tag is 0xc0.
#[derive(Debug, Clone, PartialEq)]
pub struct BlueprintWithDelayedHashes {
    /// Version is a binary tag in range [0, 0xc0)
    /// where 0 is reserved for legacy (unversioned) blueprints.
    pub version: u8,
    pub parent_hash: H256,
    pub delayed_hashes: Vec<Hash>,
    // We are using `Vec<u8>` for the transaction instead of `EthereumTransactionCommon`
    // to avoid decoding then re-encoding to compute the hash.
    pub transactions: Vec<Vec<u8>>,
    pub timestamp: Timestamp,
    /// Attestations (since v1) are signatures provided by TE keyholders.
    /// Blueprint is valid only if there are enough (quorum met) valid signatures
    /// produced by distinct parties belonging to the keyholders committee.
    pub attestations: Vec<Attestation>,
}

impl BlueprintWithDelayedHashes {
    /// Returns the blueprint digest that is signed by attesting authorities.
    /// In includes:
    ///  - parent block hash
    ///  - delayed hashes
    ///  - transactions
    pub fn payload_hash(&self) -> H256 {
        let mut hasher = Keccak256::new();
        hasher.update(self.parent_hash);
        for hash in self.delayed_hashes.iter() {
            hasher.update(hash);
        }
        for tx in self.transactions.iter() {
            hasher.update(&tx);
        }
        H256(hasher.finalize().into())
    }

    fn rlp_encode_legacy(&self, stream: &mut RlpStream) {
        stream.begin_list(4);
        rlp_helpers::append_h256(stream, self.parent_hash);
        stream.append_list(&self.delayed_hashes);
        stream.append_list::<Vec<u8>, _>(&self.transactions);
        append_timestamp(stream, self.timestamp);
    }

    fn rlp_decode_legacy(decoder: &Rlp, version: u8) -> Result<Self, DecoderError> {
        if !decoder.is_list() {
            return Err(DecoderError::RlpExpectedToBeList);
        }
        if decoder.item_count()? != 4 {
            return Err(DecoderError::RlpIncorrectListLen);
        }

        let mut it = decoder.iter();
        let parent_hash =
            rlp_helpers::decode_field_h256(&rlp_helpers::next(&mut it)?, "parent_hash")?;
        let delayed_hashes =
            rlp_helpers::decode_list(&rlp_helpers::next(&mut it)?, "delayed_hashes")?;
        let transactions =
            rlp_helpers::decode_list(&rlp_helpers::next(&mut it)?, "transactions")?;
        let timestamp = decode_timestamp(&rlp_helpers::next(&mut it)?)?;

        Ok(Self {
            version,
            delayed_hashes,
            parent_hash,
            transactions,
            timestamp,
            attestations: vec![],
        })
    }

    fn rlp_encode_v1(&self, stream: &mut RlpStream) {
        stream.begin_list(5);
        rlp_helpers::append_h256(stream, self.parent_hash);
        stream.append_list(&self.delayed_hashes);
        stream.append_list::<Vec<u8>, _>(&self.transactions);
        append_timestamp(stream, self.timestamp);
        stream.append_list(&self.attestations);
    }

    fn rlp_decode_v1(decoder: &Rlp, version: u8) -> Result<Self, DecoderError> {
        if !decoder.is_list() {
            return Err(DecoderError::RlpExpectedToBeList);
        }
        if decoder.item_count()? != 5 {
            return Err(DecoderError::RlpIncorrectListLen);
        }

        let mut it = decoder.iter();
        let parent_hash =
            rlp_helpers::decode_field_h256(&rlp_helpers::next(&mut it)?, "parent_hash")?;
        let delayed_hashes =
            rlp_helpers::decode_list(&rlp_helpers::next(&mut it)?, "delayed_hashes")?;
        let transactions =
            rlp_helpers::decode_list(&rlp_helpers::next(&mut it)?, "transactions")?;
        let timestamp = decode_timestamp(&rlp_helpers::next(&mut it)?)?;
        let attestations =
            rlp_helpers::decode_list(&rlp_helpers::next(&mut it)?, "attestations")?;

        Ok(Self {
            version,
            delayed_hashes,
            parent_hash,
            transactions,
            timestamp,
            attestations,
        })
    }

    fn to_rlp_any(&self, stream: &mut RlpStream) {
        match self.version {
            1 => self.rlp_encode_v1(stream),
            _ => self.rlp_encode_legacy(stream),
        }
    }

    pub fn from_bytes(bytes: &[u8]) -> Result<Self, DecoderError> {
        let first = *bytes.first().ok_or(DecoderError::Custom("Empty bytes"))?;
        if first == 0x01 {
            let decoder = Rlp::new(&bytes[1..]);
            Self::rlp_decode_v1(&decoder, 1)
        } else if first >= 0xc0 {
            let decoder = Rlp::new(bytes);
            Self::rlp_decode_legacy(&decoder, 0)
        } else {
            Err(DecoderError::Custom("Unsupported blueprint version"))
        }
    }

    pub fn to_bytes(&self) -> Vec<u8> {
        let mut stream = RlpStream::new();
        self.to_rlp_any(&mut stream);
        let mut rlp_enc = stream.out().to_vec();
        match self.version {
            version if 1 <= version && version <= 1 => {
                rlp_enc.insert(0, version);
                rlp_enc
            }
            _ => rlp_enc,
        }
    }
}

#[derive(PartialEq, Debug, Clone)]
pub struct UnsignedSequencerBlueprint {
    pub chunk: Vec<u8>,
    pub number: U256,
    pub nb_chunks: u16,
    pub chunk_index: u16,
}

#[derive(PartialEq, Debug, Clone)]
pub struct SequencerBlueprint {
    pub blueprint: UnsignedSequencerBlueprint,
    pub signature: Signature,
}

impl From<&SequencerBlueprint> for UnsignedSequencerBlueprint {
    fn from(val: &SequencerBlueprint) -> UnsignedSequencerBlueprint {
        val.blueprint.clone()
    }
}

impl Encodable for UnsignedSequencerBlueprint {
    fn rlp_append(&self, stream: &mut rlp::RlpStream) {
        stream.begin_list(4);
        stream.append(&self.chunk);
        append_u256_le(stream, &self.number);
        append_u16_le(stream, &self.nb_chunks);
        append_u16_le(stream, &self.chunk_index);
    }
}

impl Encodable for SequencerBlueprint {
    fn rlp_append(&self, stream: &mut rlp::RlpStream) {
        stream.begin_list(5);
        stream.append(&self.blueprint.chunk);
        append_u256_le(stream, &self.blueprint.number);
        append_u16_le(stream, &self.blueprint.nb_chunks);
        append_u16_le(stream, &self.blueprint.chunk_index);
        stream.append(&self.signature.0);
    }
}

impl Decodable for SequencerBlueprint {
    fn decode(decoder: &rlp::Rlp) -> Result<Self, DecoderError> {
        if !decoder.is_list() {
            return Err(DecoderError::RlpExpectedToBeList);
        }
        if decoder.item_count()? != 5 {
            return Err(DecoderError::RlpIncorrectListLen);
        }
        let mut it = decoder.iter();
        let chunk = rlp_helpers::decode_field(&rlp_helpers::next(&mut it)?, "chunk")?;
        let number = decode_field_u256_le(&rlp_helpers::next(&mut it)?, "number")?;
        let nb_chunks = decode_field_u16_le(&rlp_helpers::next(&mut it)?, "nb_chunks")?;
        let chunk_index =
            decode_field_u16_le(&rlp_helpers::next(&mut it)?, "chunk_index")?;
        let bytes: Vec<u8> =
            rlp_helpers::decode_field(&rlp_helpers::next(&mut it)?, "signature")?;
        let signature = Signature::try_from(bytes.as_slice())
            .map_err(|_| DecoderError::Custom("Invalid signature encoding"))?;
        let blueprint = UnsignedSequencerBlueprint {
            chunk,
            number,
            nb_chunks,
            chunk_index,
        };
        Ok(Self {
            blueprint,
            signature,
        })
    }
}

#[cfg(test)]
mod tests {
    use super::{
        BlueprintWithDelayedHashes, SequencerBlueprint, UnsignedSequencerBlueprint,
    };
    use crate::attestation::Attestation;
    use crate::blueprint::Blueprint;
    use crate::delayed_inbox::Hash;
    use crate::inbox::Transaction;
    use crate::inbox::TransactionContent::Ethereum;
    use primitive_types::{H160, H256, U256};
    use rlp::Encodable;
    use tezos_crypto_rs::hash::Signature;
    use tezos_ethereum::rlp_helpers::FromRlpBytes;
    use tezos_ethereum::{
        transaction::TRANSACTION_HASH_SIZE, tx_common::EthereumTransactionCommon,
    };
    use tezos_smart_rollup::types::Timestamp;

    fn sequencer_blueprint_roundtrip(v: SequencerBlueprint) {
        let bytes = v.rlp_bytes();
        let v2: SequencerBlueprint = FromRlpBytes::from_rlp_bytes(&bytes)
            .expect("Sequencer blueprint should be decodable");
        assert_eq!(v, v2, "Roundtrip failed on {:?}", v)
    }

    fn address_from_str(s: &str) -> Option<H160> {
        let data = &hex::decode(s).unwrap();
        Some(H160::from_slice(data))
    }

    fn tx_(i: u64) -> EthereumTransactionCommon {
        EthereumTransactionCommon::new(
            tezos_ethereum::transaction::TransactionType::Legacy,
            Some(U256::one()),
            i,
            U256::from(40000000u64),
            U256::from(40000000u64),
            21000u64,
            address_from_str("423163e58aabec5daa3dd1130b759d24bef0f6ea"),
            U256::from(500000000u64),
            vec![],
            vec![],
            None,
        )
    }

    fn dummy_transaction(i: u8) -> Transaction {
        Transaction {
            tx_hash: [i; TRANSACTION_HASH_SIZE],
            content: Ethereum(tx_(i.into())),
        }
    }

    fn dummy_blueprint() -> SequencerBlueprint {
        let transactions = vec![dummy_transaction(0), dummy_transaction(1)];
        let timestamp = Timestamp::from(42);
        let blueprint = Blueprint {
            timestamp,
            transactions,
        };
        let chunk = rlp::Encodable::rlp_bytes(&blueprint);
        let signature = Signature::from_base58_check(
            "sigdGBG68q2vskMuac4AzyNb1xCJTfuU8MiMbQtmZLUCYydYrtTd5Lessn1EFLTDJzjXoYxRasZxXbx6tHnirbEJtikcMHt3"
        ).expect("signature decoding should work");

        SequencerBlueprint {
            blueprint: UnsignedSequencerBlueprint {
                chunk: chunk.into(),
                number: U256::from(42),
                nb_chunks: 1u16,
                chunk_index: 0u16,
            },
            signature,
        }
    }

    #[test]
    fn roundtrip_rlp() {
        let v = dummy_blueprint();
        sequencer_blueprint_roundtrip(v);
    }

    #[test]
    fn legacy_blueprint_codec() {
        // If the total payload of a list is more than 55 bytes long, the RLP encoding consists of a single byte with value 0xf7
        // plus the length in bytes of the length of the payload in binary form, followed by the length of the payload, followed by
        // the concatenation of the RLP encodings of the items. The range of the first byte is thus [0xf8, 0xff] (dec. [248, 255]).
        let bp_f7 = BlueprintWithDelayedHashes {
            version: 0,
            parent_hash: H256([1u8; 32]),
            delayed_hashes: vec![Hash([2u8; 32])],
            transactions: vec![vec![3u8; 128]],
            timestamp: 42.into(),
            attestations: vec![],
        };
        // If the total payload of a list (i.e. the combined length of all its items being RLP encoded) is 0-55 bytes long,
        // the RLP encoding consists of a single byte with value 0xc0 plus the length of the payload followed by the concatenation
        // of the RLP encodings of the items. The range of the first byte is thus [0xc0, 0xf7] (dec. [192, 247]).
        let bp_c0 = BlueprintWithDelayedHashes {
            version: 0,
            parent_hash: H256([7u8; 32]),
            delayed_hashes: vec![],
            transactions: vec![],
            timestamp: 0.into(),
            attestations: vec![],
        };
        let bp_f7_bytes = bp_f7.to_bytes();
        let bp_c0_bytes = bp_c0.to_bytes();
        assert!(bp_f7_bytes[0] >= 0xf7);
        assert!(bp_c0_bytes[0] >= 0xc0 && bp_c0_bytes[0] <= 0xf7);
        // Check decoding
        let res = BlueprintWithDelayedHashes::from_bytes(&bp_f7_bytes).unwrap();
        assert_eq!(bp_f7, res);
    }

    #[test]
    fn blueprint_v1_codec() {
        let bp = BlueprintWithDelayedHashes {
            version: 1,
            parent_hash: H256([1u8; 32]),
            delayed_hashes: vec![Hash([2u8; 32])],
            transactions: vec![vec![3u8; 128]],
            timestamp: 42.into(),
            attestations: vec![Attestation::zero()],
        };
        let bp_bytes = bp.to_bytes();
        assert_eq!(bp_bytes[0], 1);
        let res = BlueprintWithDelayedHashes::from_bytes(&bp_bytes).unwrap();
        assert_eq!(bp, res);
    }

    #[test]
    fn future_blueprint_decoding_error() {
        let bp_bytes = vec![0xbf];
        let res = BlueprintWithDelayedHashes::from_bytes(&bp_bytes);
        assert!(res.is_err());
    }
}
