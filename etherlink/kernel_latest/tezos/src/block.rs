// SPDX-FileCopyrightText: 2025 Functori <contact@functori.com>
//
// SPDX-License-Identifier: MIT

use crate::enc_wrappers::{BlockHash, BlockNumber, OperationHash};
use crate::operation_result::OperationDataAndMetadata;
use primitive_types::H256;
use rlp::Encodable;
use tezos_crypto_rs::blake2b::digest_256;
use tezos_data_encoding::enc as tezos_enc;
use tezos_data_encoding::nom::NomReader;
use tezos_enc::{BinError, BinWriter};
use tezos_smart_rollup::types::Timestamp;

#[derive(PartialEq, Debug, BinWriter, NomReader)]
pub struct AppliedOperation {
    // OperationHash are 32 bytes long
    pub hash: OperationHash,
    pub branch: BlockHash,
    #[encoding(dynamic)]
    pub op_and_receipt: OperationDataAndMetadata,
}

#[derive(PartialEq, Debug, BinWriter, NomReader)]
pub struct OperationsWithReceipts {
    pub list: Vec<AppliedOperation>,
}

impl Encodable for OperationsWithReceipts {
    fn rlp_append(&self, s: &mut rlp::RlpStream) {
        let bytes = self.to_bytes().unwrap_or_else(|_| {
            let operations = OperationsWithReceipts { list: vec![] };
            // This is a "safe" unwrap as we know exactly what we're trying to
            // convert to bytes.
            operations.to_bytes().unwrap()
        });
        s.append_internal(&bytes);
    }
}

#[derive(PartialEq, Debug, BinWriter, NomReader)]
pub struct TezBlock {
    pub hash: BlockHash,
    pub number: BlockNumber,
    pub previous_hash: BlockHash,
    pub timestamp: Timestamp,
    pub operations: OperationsWithReceipts,
}

const VERSION: u8 = 0;

impl Encodable for TezBlock {
    fn rlp_append(&self, s: &mut rlp::RlpStream) {
        s.begin_list(6);
        s.append(&VERSION);
        s.append(&self.hash);
        s.append(&self.number);
        s.append(&self.previous_hash);
        s.append(&self.timestamp.i64().to_le_bytes().to_vec());
        s.append(&self.operations);
    }
}

impl TezBlock {
    pub fn genesis_block_hash() -> H256 {
        // This H256 comes from this b58 hash 'BLockGenesisGenesisGenesisGenesisGenesis1db77eJNeJ9'
        // That is the ghostnet genesis hash according to 'devtools/get_contracts/config.ml'
        H256::from_slice(
            &hex::decode(
                "8fcf233671b6a04fcf679d2a381c2544ea6c1ea29ba6157776ed8423e7c02934",
            )
            .unwrap(),
        )
    }

    // This function must be used on a TezBlock whose hash field is H256::zero()
    fn hash(&self) -> Result<BlockHash, BinError> {
        let encoded_data = self.to_bytes();
        let hashed_data = digest_256(&encoded_data);
        Ok(BlockHash(H256::from_slice(&hashed_data)))
    }

    pub fn to_bytes(&self) -> Vec<u8> {
        self.rlp_bytes().to_vec()
    }

    /// Compute block hash from raw encoded bytes (used when operations are pre-encoded)
    fn hash_from_raw_bytes(bytes: &[u8]) -> BlockHash {
        let hashed_data = digest_256(bytes);
        BlockHash(H256::from_slice(&hashed_data))
    }

    pub fn new(
        number: BlockNumber,
        timestamp: Timestamp,
        previous_hash: H256,
        operations: Vec<AppliedOperation>,
    ) -> Result<Self, BinError> {
        let block = Self {
            hash: BlockHash(H256::zero()), // Placeholder, will be computed
            number,
            timestamp,
            previous_hash: BlockHash(previous_hash),
            operations: OperationsWithReceipts { list: operations },
        };
        Ok(Self {
            hash: block.hash()?,
            ..block
        })
    }
}

/// A TezBlock that stores operations as pre-encoded bytes.
/// This avoids the need to decode AppliedOperation when creating blocks
/// from accumulated operation bytes.
#[derive(PartialEq, Debug)]
pub struct TezBlockRaw {
    pub hash: BlockHash,
    pub number: BlockNumber,
    pub previous_hash: BlockHash,
    pub timestamp: Timestamp,
    /// Pre-encoded operation bytes (each Vec<u8> is an encoded AppliedOperation)
    pub raw_operations: Vec<Vec<u8>>,
}

impl TezBlockRaw {
    pub fn new(
        number: BlockNumber,
        timestamp: Timestamp,
        previous_hash: H256,
        raw_operations: Vec<Vec<u8>>,
    ) -> Self {
        // Build the raw bytes with placeholder hash to compute the actual hash
        let mut block = Self {
            hash: BlockHash(H256::zero()),
            number,
            timestamp,
            previous_hash: BlockHash(previous_hash),
            raw_operations,
        };
        // Compute hash from the encoded block
        let encoded = block.to_bytes_internal();
        block.hash = TezBlock::hash_from_raw_bytes(&encoded);
        block
    }

    fn to_bytes_internal(&self) -> Vec<u8> {
        let mut data = Vec::new();
        // Encode hash (32 bytes)
        data.extend_from_slice(&self.hash.0.to_fixed_bytes());
        // Encode block number (4 bytes, big-endian per BinWriter for BlockNumber)
        data.extend_from_slice(&self.number.block_number.to_be_bytes());
        // Encode previous_hash (32 bytes)
        data.extend_from_slice(&self.previous_hash.0.to_fixed_bytes());
        // Encode timestamp (8 bytes, i64)
        data.extend_from_slice(&self.timestamp.i64().to_be_bytes());
        // Encode operations as dynamic list:
        // First compute total size of all operations
        let ops_size: usize = self.raw_operations.iter().map(|op| op.len()).sum();
        // Write 4-byte length prefix for the dynamic list
        data.extend_from_slice(&(ops_size as u32).to_be_bytes());
        // Write each operation (they are already encoded with their dynamic prefix)
        for op in &self.raw_operations {
            data.extend_from_slice(op);
        }
        data
    }

    pub fn to_bytes(&self) -> Vec<u8> {
        self.to_bytes_internal()
    }

    pub fn hash(&self) -> H256 {
        self.hash.0
    }

    pub fn number(&self) -> BlockNumber {
        self.number
    }

    pub fn timestamp(&self) -> Timestamp {
        self.timestamp
    }

    pub fn operations_count(&self) -> usize {
        self.raw_operations.len()
    }
}

#[cfg(test)]
mod tests {
    use primitive_types::H256;
    use tezos_data_encoding::enc::BinWriter;
    use tezos_data_encoding::nom::NomReader;
    use tezos_smart_rollup::types::Timestamp;

    use crate::operation_result::{
        OperationBatchWithMetadata, OperationDataAndMetadata, OperationResult,
        OperationResultSum, OperationWithMetadata, RevealSuccess,
    };

    use super::{AppliedOperation, TezBlock};

    pub fn block_roundtrip(block: TezBlock) {
        let bytes = BinWriter::to_bytes(&block).expect("Encoding should succeed");
        let decoded_block =
            TezBlock::nom_read_exact(&bytes).expect("Block should be decodable");
        assert_eq!(block, decoded_block, "Roundtrip failed on {block:?}")
    }

    fn dummy_applied_operation() -> AppliedOperation {
        let hash = H256::random().into();
        let data = crate::operation::make_dummy_reveal_operation();
        let operations = vec![OperationWithMetadata {
            content: data.content[0].clone(),
            receipt: OperationResultSum::Reveal(OperationResult {
                balance_updates: vec![],
                result: crate::operation_result::ContentResult::Applied(RevealSuccess {
                    consumed_milligas: 0u64.into(),
                }),
                internal_operation_results: vec![],
            }),
        }];
        AppliedOperation {
            hash,
            branch: data.branch.clone(),
            op_and_receipt: OperationDataAndMetadata::OperationWithMetadata(
                OperationBatchWithMetadata {
                    operations,
                    signature: data.signature,
                },
            ),
        }
    }

    fn dummy_tezblock(operations: Vec<AppliedOperation>) -> TezBlock {
        let number = 1u32.into();
        let timestamp = Timestamp::from(0);
        let previous_hash = TezBlock::genesis_block_hash();
        TezBlock::new(number, timestamp, previous_hash, operations)
            .expect("Block creation should have succeeded")
    }

    #[test]
    fn test_empty_block_rlp_roundtrip() {
        block_roundtrip(dummy_tezblock(vec![]));
    }

    #[test]
    fn test_block_rlp_roundtrip() {
        block_roundtrip(dummy_tezblock(vec![
            dummy_applied_operation(),
            dummy_applied_operation(),
        ]));
    }
}
