// SPDX-FileCopyrightText: 2025 Functori <contact@functori.com>
//
// SPDX-License-Identifier: MIT

//! Tezos operations

/// The whole module is inspired of `src/proto_alpha/lib_protocol/operation_repr.ml` to represent the operation
use primitive_types::H256;
use tezos_crypto_rs::{
    hash::{HashType, UnknownSignature},
    signature::Signature,
};
use tezos_data_encoding::{
    enc::{BinError, BinResult, BinWriter},
    nom::NomReader,
};

/// This module is for failing_noop
mod failing_noop {
    use tezos_data_encoding::{
        enc::{self, BinResult, BinWriter},
        nom,
    };
    #[derive(PartialEq, Debug)]
    pub struct Operation(pub String);

    pub const FAILING_NOOP_TAG: u8 = 17_u8;

    impl BinWriter for Operation {
        fn bin_write(&self, data: &mut Vec<u8>) -> BinResult {
            enc::string(self.0.as_str(), data)
        }
    }

    impl Operation {
        /// Function returns the decoded [Operation] and also the remaining slice for decoding
        pub fn from_bytes(
            tag: u8,
            bytes: &[u8],
        ) -> tezos_data_encoding::nom::NomResult<Self> {
            match tag {
                FAILING_NOOP_TAG => {
                    let (bytes, str) = nom::string(bytes)?;
                    Ok((bytes, Operation(str)))
                }
                _ => panic!("TODO: Failing noop fails"),
            }
        }
    }
}

// There is no tag for each kind of operation, but a tag for each
// operation. We'll use this enum to know which module to use
// when decoding an operation
pub enum Kind {
    FailingNoop,
    Unknown,
}

impl Kind {
    #[allow(clippy::match_single_binding)]
    // Every tag will have its kind
    pub fn from_tag(tag: u8) -> Self {
        match tag {
            failing_noop::FAILING_NOOP_TAG => Self::FailingNoop,
            _ => Self::Unknown,
        }
    }
}

// This enum represents different types of Tezos operations
#[derive(PartialEq, Debug)]
pub enum Content {
    FailingNoop(failing_noop::Operation),
}

impl BinWriter for Content {
    fn bin_write(&self, data: &mut Vec<u8>) -> BinResult {
        match self {
            Content::FailingNoop(op) => {
                data.push(failing_noop::FAILING_NOOP_TAG);
                op.bin_write(data)?;
                Ok(())
            }
        }
    }
}

impl NomReader<'_> for Content {
    /// Function returns the decoded [Content] and also the remaining slice for decoding
    fn nom_read(bytes: &[u8]) -> tezos_data_encoding::nom::NomResult<Self> {
        // Retrieve the kind of the transaction to use the right module
        let tag = bytes[0];
        match Kind::from_tag(tag) {
            Kind::FailingNoop => {
                // Skip the tag
                let bytes = &bytes[1..];
                let (bytes, operation) = failing_noop::Operation::from_bytes(tag, bytes)?;
                Ok((bytes, Content::FailingNoop(operation)))
            }
            Kind::Unknown => panic!("TODO faire le typage"),
        }
    }
}
#[derive(PartialEq, Debug)]
pub struct Operation {
    pub branch: H256,
    pub content: Content,
    pub signature: Signature,
}

impl BinWriter for Operation {
    #[allow(dead_code)]
    fn bin_write(&self, data: &mut Vec<u8>) -> BinResult {
        // Encode branch field
        let branch: [u8; 32] = self.branch.to_fixed_bytes();

        data.extend_from_slice(&branch);
        self.content.bin_write(data)?;

        // In an operation, the signature is always encoded as an UnknownSignature
        // 'bin_write' function for signature adds 4 bytes for the size which
        // makes the decoding fail
        let b58_repr = self.signature.to_base58_check();

        let encoded_sig = HashType::UnknownSignature
            .b58check_to_hash(&b58_repr)
            .map_err(|b58_err| BinError::custom(format!("{:?}", b58_err)))?;

        data.extend_from_slice(&encoded_sig);
        Ok(())
    }
}

impl NomReader<'_> for Operation {
    #[allow(dead_code)]
    fn nom_read(bytes: &[u8]) -> tezos_data_encoding::nom::NomResult<Self> {
        let branch = H256::from_slice(&bytes[..32]);

        // We'll use the returned slice to decode the signature
        let (bytes, content) = Content::nom_read(&bytes[32..])?;

        // Can't use Signature 'nom_read' function because it expect 4 bytes for the size
        // which is not the case in an operation (it's always an Unknown signature)

        let (bytes, unknown_sig) = UnknownSignature::nom_read(bytes)?;
        Ok((
            bytes,
            Operation {
                branch,
                content,
                signature: Signature::Unknown(unknown_sig),
            },
        ))
    }
}

// TODO: Found a better error, this one is just to avoid unwrap
#[derive(Debug)]
pub enum DecodeError {
    Fail,
}

impl Operation {
    pub fn to_bytes(&self) -> Result<Vec<u8>, BinError> {
        let mut data = Vec::new();
        self.bin_write(&mut data)?;
        Ok(data)
    }

    pub fn try_from_bytes(data: &[u8]) -> Result<Self, DecodeError> {
        let (_, operation) = Self::nom_read(data).map_err(|_| DecodeError::Fail)?;
        Ok(operation)
    }
}

#[cfg(test)]
mod tests {
    use super::{failing_noop, Content, Operation};
    use crate::block::TezBlock;
    use primitive_types::H256;
    use tezos_crypto_rs::{hash::HashType, signature::Signature};

    fn dummy_failing_noop() -> Operation {
        let branch = TezBlock::genesis_block_hash();
        let signature = Signature::from_base58_check("sigSPESPpW4p44JK181SmFCFgZLVvau7wsJVN85bv5ciigMu7WSRnxs9H2NydN5ecxKHJBQTudFPrUccktoi29zHYsuzpzBX").unwrap();
        Operation {
            branch,
            content: Content::FailingNoop(failing_noop::Operation(String::from(
                "Hello world !",
            ))),
            signature,
        }
    }

    #[test]
    fn test_failing_noop_operation_roundtrip_encoding() {
        let operation = dummy_failing_noop();

        let bytes = operation
            .to_bytes()
            .expect("Encoding reveal operation should have succeed");
        let operation_from_bytes = Operation::try_from_bytes(&bytes)
            .expect("Decoding reveal operation should have succeed");

        assert_eq!(operation, operation_from_bytes);
    }

    // octez-codec encode alpha.operation from \
    // '{
    //     "branch": "BLockGenesisGenesisGenesisGenesisGenesisf79b5d1CoW2",
    //     "contents":
    //         [
    //             {
    //                 "kind": "failing_noop",
    //                 "arbitrary": "54657374"
    //             }
    //         ],
    //     "signature": "sigSPESPpW4p44JK181SmFCFgZLVvau7wsJVN85bv5ciigMu7WSRnxs9H2NydN5ecxKHJBQTudFPrUccktoi29zHYsuzpzBX"
    // }'
    #[test]
    fn tezos_compatibility_failing_noop() {
        // The goal of this test is to try to decode an encoding generated by 'octez-codec encode' command
        let branch_vec = HashType::b58check_to_hash(
            &HashType::BlockHash,
            "BLockGenesisGenesisGenesisGenesisGenesisf79b5d1CoW2",
        )
        .unwrap();
        let branch = H256::from_slice(&branch_vec);
        let signature = Signature::from_base58_check("sigSPESPpW4p44JK181SmFCFgZLVvau7wsJVN85bv5ciigMu7WSRnxs9H2NydN5ecxKHJBQTudFPrUccktoi29zHYsuzpzBX").unwrap();
        let expected_operation = Operation {
            branch,
            content: Content::FailingNoop(failing_noop::Operation("Test".to_string())),
            signature,
        };

        // This bytes sequence comes from the command just above the test
        let operation_bytes = hex::decode("8fcf233671b6a04fcf679d2a381c2544ea6c1ea29ba6157776ed8424c7ccd00b1100000004546573742198e4f93b5c3c0ab2caf2a97636922e2fcebf743d88357256ca6190054af0328a6f84fe708d83a622c16a6ea8d298313555c2258d48501f960a8d82611e250c").unwrap();

        let operation = Operation::try_from_bytes(&operation_bytes)
            .expect("Decoding operation should have succeded");

        assert_eq!(operation, expected_operation);
    }
}
