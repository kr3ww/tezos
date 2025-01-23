// SPDX-FileCopyrightText: 2023 Nomadic Labs <contact@nomadic-labs.com>
// SPDX-FileCopyrightText: 2024 Trilitech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

use primitive_types::{H256, U256};
use rlp::{Decodable, DecoderError, Encodable};
use tezos_crypto_rs::hash::UnknownSignature;
use tezos_ethereum::rlp_helpers::{
    self, append_timestamp, append_u16_le, append_u256_le, decode_field,
    decode_field_u16_le, decode_field_u256_le, decode_timestamp,
};
use tezos_smart_rollup::types::Timestamp;

use crate::delayed_inbox::Hash;

#[derive(Debug, Clone)]
pub struct ChainBlueprintWithDelayedHashes {
    pub parent_hash: H256,
    pub delayed_hashes: Vec<Hash>,
    // We are using `Vec<u8>` for the transaction instead of `EthereumTransactionCommon`
    // to avoid decoding then re-encoding to compute the hash.
    pub transactions: Vec<Vec<u8>>,
}

impl Encodable for ChainBlueprintWithDelayedHashes {
    fn rlp_append(&self, stream: &mut rlp::RlpStream) {
        let ChainBlueprintWithDelayedHashes {
            parent_hash,
            delayed_hashes,
            transactions,
        } = self;
        stream.begin_list(3);
        stream.append(parent_hash);
        stream.append_list(delayed_hashes);
        stream.append_list::<Vec<u8>, _>(transactions);
    }
}

impl Decodable for ChainBlueprintWithDelayedHashes {
    fn decode(decoder: &rlp::Rlp) -> Result<Self, DecoderError> {
        rlp_helpers::check_list(decoder, 3)?;

        let mut it = decoder.iter();
        let parent_hash =
            rlp_helpers::decode_field(&rlp_helpers::next(&mut it)?, "parent_hash")?;
        let delayed_hashes =
            rlp_helpers::decode_list(&rlp_helpers::next(&mut it)?, "delayed_hashes")?;
        let transactions =
            rlp_helpers::decode_list(&rlp_helpers::next(&mut it)?, "transactions")?;

        Ok(Self {
            delayed_hashes,
            parent_hash,
            transactions,
        })
    }
}

#[derive(Debug, Clone)]
pub struct BlueprintWithDelayedHashes {
    pub chain_blueprints: Vec<ChainBlueprintWithDelayedHashes>,
    pub timestamp: Timestamp,
}

impl Encodable for BlueprintWithDelayedHashes {
    fn rlp_append(&self, stream: &mut rlp::RlpStream) {
        let BlueprintWithDelayedHashes {
            chain_blueprints,
            timestamp,
        } = self;
        match chain_blueprints.len() {
            1 => {
                if let Some(ChainBlueprintWithDelayedHashes {
                    delayed_hashes,
                    parent_hash,
                    transactions,
                }) = chain_blueprints.first()
                {
                    stream.begin_list(4);
                    stream.append(parent_hash);
                    stream.append_list(delayed_hashes);
                    stream.append_list::<Vec<u8>, _>(transactions);
                    append_timestamp(stream, *timestamp);
                }
            }
            _ => {
                stream.begin_list(3);
                stream.append(&1u8);
                stream.append_list(&self.chain_blueprints);
                append_timestamp(stream, *timestamp);
            }
        }
    }
}

impl Decodable for BlueprintWithDelayedHashes {
    fn decode(decoder: &rlp::Rlp) -> Result<Self, DecoderError> {
        if !decoder.is_list() {
            return Err(DecoderError::RlpExpectedToBeList);
        }

        match decoder.item_count()? {
            4 => {
                // 4 fields instead of 3 means that we are decoding a legacy, monochain blueprint.
                let mut it = decoder.iter();
                let parent_hash = rlp_helpers::decode_field(
                    &rlp_helpers::next(&mut it)?,
                    "parent_hash",
                )?;
                let delayed_hashes = rlp_helpers::decode_list(
                    &rlp_helpers::next(&mut it)?,
                    "delayed_hashes",
                )?;
                let transactions = rlp_helpers::decode_list(
                    &rlp_helpers::next(&mut it)?,
                    "transactions",
                )?;
                let timestamp = decode_timestamp(&rlp_helpers::next(&mut it)?)?;
                Ok(Self {
                    chain_blueprints: vec![ChainBlueprintWithDelayedHashes {
                        parent_hash,
                        delayed_hashes,
                        transactions,
                    }],
                    timestamp,
                })
            }
            3 => {
                let mut it = decoder.iter();
                let version: u8 =
                    rlp_helpers::decode_field(&rlp_helpers::next(&mut it)?, "version")?;
                match version {
                    1 => {}
                    _ => {
                        return Err(DecoderError::Custom("Invalid version field, the only known version for the format of multi-chain blueprints is version 1."));
                    }
                };

                let chain_blueprints = rlp_helpers::decode_list(
                    &rlp_helpers::next(&mut it)?,
                    "chain_blueprints",
                )?;
                let timestamp = decode_timestamp(&rlp_helpers::next(&mut it)?)?;

                Ok(Self {
                    chain_blueprints,
                    timestamp,
                })
            }
            _ => Err(DecoderError::RlpIncorrectListLen),
        }
    }
}

#[derive(PartialEq, Debug, Clone)]
pub struct UnsignedSequencerBlueprint {
    pub chunk: Vec<u8>,
    pub number: U256,
    pub nb_chunks: u16,
    pub chunk_index: u16,
    pub chain_id: Option<U256>,
}

#[derive(PartialEq, Debug, Clone)]
pub struct SequencerBlueprint {
    pub blueprint: UnsignedSequencerBlueprint,
    pub signature: UnknownSignature,
}

impl From<&SequencerBlueprint> for UnsignedSequencerBlueprint {
    fn from(val: &SequencerBlueprint) -> UnsignedSequencerBlueprint {
        val.blueprint.clone()
    }
}

impl Encodable for UnsignedSequencerBlueprint {
    fn rlp_append(&self, stream: &mut rlp::RlpStream) {
        let Self {
            chunk,
            number,
            nb_chunks,
            chunk_index,
            chain_id,
        } = self;
        stream.begin_list(4 + if chain_id.is_some() { 1 } else { 0 });
        stream.append(chunk);
        append_u256_le(stream, number);
        append_u16_le(stream, nb_chunks);
        append_u16_le(stream, chunk_index);
        if let Some(chain_id) = chain_id {
            stream.append(chain_id);
        }
    }
}

impl Encodable for SequencerBlueprint {
    fn rlp_append(&self, stream: &mut rlp::RlpStream) {
        let UnsignedSequencerBlueprint {
            chunk,
            number,
            nb_chunks,
            chunk_index,
            chain_id,
        } = &self.blueprint;
        stream.begin_list(5 + if chain_id.is_some() { 1 } else { 0 });
        stream.append(chunk);
        append_u256_le(stream, number);
        append_u16_le(stream, nb_chunks);
        append_u16_le(stream, chunk_index);
        if let Some(chain_id) = chain_id {
            stream.append(chain_id);
        }
        stream.append(&self.signature.as_ref());
    }
}

impl Decodable for UnsignedSequencerBlueprint {
    fn decode(decoder: &rlp::Rlp) -> Result<Self, DecoderError> {
        if !decoder.is_list() {
            return Err(DecoderError::RlpExpectedToBeList);
        }
        match decoder.item_count()? {
            4 => {
                // Optional chain_id field is absent
                let mut it = decoder.iter();
                let chunk =
                    rlp_helpers::decode_field(&rlp_helpers::next(&mut it)?, "chunk")?;
                let number =
                    decode_field_u256_le(&rlp_helpers::next(&mut it)?, "number")?;
                let nb_chunks =
                    decode_field_u16_le(&rlp_helpers::next(&mut it)?, "nb_chunks")?;
                let chunk_index =
                    decode_field_u16_le(&rlp_helpers::next(&mut it)?, "chunk_index")?;
                Ok(Self {
                    chunk,
                    number,
                    nb_chunks,
                    chunk_index,
                    chain_id: None,
                })
            }
            5 => {
                // Optional chain_id field is provided
                let mut it = decoder.iter();
                let chunk =
                    rlp_helpers::decode_field(&rlp_helpers::next(&mut it)?, "chunk")?;
                let number =
                    decode_field_u256_le(&rlp_helpers::next(&mut it)?, "number")?;
                let nb_chunks =
                    decode_field_u16_le(&rlp_helpers::next(&mut it)?, "nb_chunks")?;
                let chunk_index =
                    decode_field_u16_le(&rlp_helpers::next(&mut it)?, "chunk_index")?;
                let chain_id = decode_field(&rlp_helpers::next(&mut it)?, "chain_id")?;
                Ok(Self {
                    chunk,
                    number,
                    nb_chunks,
                    chunk_index,
                    chain_id: Some(chain_id),
                })
            }
            _ => Err(DecoderError::RlpExpectedToBeList),
        }
    }
}

impl Decodable for SequencerBlueprint {
    fn decode(decoder: &rlp::Rlp) -> Result<Self, DecoderError> {
        if !decoder.is_list() {
            return Err(DecoderError::RlpExpectedToBeList);
        }
        match decoder.item_count()? {
            5 => {
                // Optional chain_id field is absent
                rlp_helpers::check_list(decoder, 5)?;
                let mut it = decoder.iter();
                let chunk =
                    rlp_helpers::decode_field(&rlp_helpers::next(&mut it)?, "chunk")?;
                let number =
                    decode_field_u256_le(&rlp_helpers::next(&mut it)?, "number")?;
                let nb_chunks =
                    decode_field_u16_le(&rlp_helpers::next(&mut it)?, "nb_chunks")?;
                let chunk_index =
                    decode_field_u16_le(&rlp_helpers::next(&mut it)?, "chunk_index")?;
                let bytes: Vec<u8> =
                    rlp_helpers::decode_field(&rlp_helpers::next(&mut it)?, "signature")?;
                let signature = UnknownSignature::try_from(bytes.as_slice())
                    .map_err(|_| DecoderError::Custom("Invalid signature encoding"))?;
                let blueprint = UnsignedSequencerBlueprint {
                    chunk,
                    number,
                    nb_chunks,
                    chunk_index,
                    chain_id: None,
                };
                Ok(Self {
                    blueprint,
                    signature,
                })
            }
            6 => {
                // Optional chain_id field is absent
                rlp_helpers::check_list(decoder, 5)?;
                let mut it = decoder.iter();
                let chunk =
                    rlp_helpers::decode_field(&rlp_helpers::next(&mut it)?, "chunk")?;
                let number =
                    decode_field_u256_le(&rlp_helpers::next(&mut it)?, "number")?;
                let nb_chunks =
                    decode_field_u16_le(&rlp_helpers::next(&mut it)?, "nb_chunks")?;
                let chunk_index =
                    decode_field_u16_le(&rlp_helpers::next(&mut it)?, "chunk_index")?;
                let bytes: Vec<u8> =
                    rlp_helpers::decode_field(&rlp_helpers::next(&mut it)?, "signature")?;
                let chain_id = decode_field(&rlp_helpers::next(&mut it)?, "chain_id")?;
                let signature = UnknownSignature::try_from(bytes.as_slice())
                    .map_err(|_| DecoderError::Custom("Invalid signature encoding"))?;
                let blueprint = UnsignedSequencerBlueprint {
                    chunk,
                    number,
                    nb_chunks,
                    chunk_index,
                    chain_id: Some(chain_id),
                };
                Ok(Self {
                    blueprint,
                    signature,
                })
            }
            _ => Err(DecoderError::RlpExpectedToBeList),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::{SequencerBlueprint, UnsignedSequencerBlueprint};
    use crate::configuration::ChainConfiguration;
    use crate::delayed_inbox::DelayedInbox;
    use crate::inbox::ProxyInboxContent;
    use crate::inbox::Transaction;
    use crate::inbox::TransactionContent::Ethereum;
    use primitive_types::{H160, U256};
    use rlp::Encodable;
    use tezos_crypto_rs::hash::UnknownSignature;
    use tezos_ethereum::rlp_helpers::FromRlpBytes;
    use tezos_ethereum::{
        transaction::TRANSACTION_HASH_SIZE, tx_common::EthereumTransactionCommon,
    };
    use tezos_evm_runtime::runtime::MockKernelHost;
    use tezos_evm_runtime::runtime::Runtime;
    use tezos_smart_rollup_encoding::timestamp::Timestamp;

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

    fn dummy_chain_config(
        host: &impl Runtime<true>,
        chain_id: U256,
    ) -> ChainConfiguration {
        let delayed_inbox = DelayedInbox::new(host, &chain_id).unwrap();
        ChainConfiguration {
            chain_id,
            delayed_inbox,
        }
    }

    fn dummy_blueprint<Host: Runtime<true>>(host: &mut Host, chain_id: Option<U256>) -> SequencerBlueprint {
        let transactions = vec![dummy_transaction(0), dummy_transaction(1)];
        let timestamp = Timestamp::from(42);
        let mut res = ProxyInboxContent::new();
        for tx in transactions {
            res.add_tx(tx)
        }
        let blueprint = res
            .blueprint(host, timestamp, &vec![dummy_chain_config(host, 1.into())])
            .unwrap();
        let chunk = rlp::Encodable::rlp_bytes(&blueprint);
        let signature = UnknownSignature::from_base58_check(
            "sigdGBG68q2vskMuac4AzyNb1xCJTfuU8MiMbQtmZLUCYydYrtTd5Lessn1EFLTDJzjXoYxRasZxXbx6tHnirbEJtikcMHt3"
        ).expect("signature decoding should work");

        SequencerBlueprint {
            blueprint: UnsignedSequencerBlueprint {
                chunk: chunk.into(),
                number: U256::from(42),
                nb_chunks: 1u16,
                chunk_index: 0u16,
                chain_id: None,
            },
            signature,
        }
    }

    #[test]
    fn roundtrip_rlp() {
        let mut host = MockKernelHost::default();
        let chain_id = U256::one ();
        let chunk = dummy_blueprint(&mut host, Some(chain_id));
        sequencer_blueprint_roundtrip(chunk);
        let chunk = dummy_blueprint(&mut host, None);
        sequencer_blueprint_roundtrip(chunk);
    }
}
