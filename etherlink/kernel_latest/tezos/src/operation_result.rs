// SPDX-FileCopyrightText: 2025 Functori <contact@functori.com>
//
// SPDX-License-Identifier: MIT

//! Tezos operations

/// The whole module is inspired of `src/proto_alpha/lib_protocol/apply_result.ml` to represent the result of an operation
/// In Tezlink, operation is equivalent to manager operation because there is no other type of operation that interests us.
use nom::branch::alt;
use nom::bytes::complete::tag;
use nom::sequence::preceded;
use tezos_data_encoding::encoding;
use std::fmt::Debug;
use tezos_crypto_rs::hash::UnknownSignature;
use tezos_data_encoding::enc as tezos_enc;
use tezos_data_encoding::enc::u8;
use tezos_data_encoding::nom as tezos_nom;
use tezos_data_encoding::types::Narith;
use tezos_data_encoding::types::Zarith;
use tezos_enc::BinWriter;
use tezos_nom::NomReader;
use tezos_smart_rollup::types::Contract;
use tezos_smart_rollup::types::{PublicKey, PublicKeyHash};

use crate::operation::ManagerOperationContent;

#[derive(Debug, PartialEq, Eq, NomReader, BinWriter)]
pub enum ValidityError {
    InvalidCounter(Narith),
    CantPayFees(Narith),
    EmptyImplicitContract,
}

#[derive(Debug, PartialEq, Eq, NomReader, BinWriter)]
pub enum RevealError {
    PreviouslyRevealedKey(PublicKey),
    InconsistentHash(PublicKeyHash),
    InconsistentPublicKey(PublicKeyHash),
}

#[derive(Debug, PartialEq, Eq)]
pub enum TransferError {
    BalanceTooLow {
        contract: Contract,
        balance: Narith,
        amount: Narith,
    },
    UnspendableContract(Contract),
}

impl BinWriter for TransferError {
    fn bin_write(&self, output: &mut Vec<u8>) -> tezos_enc::BinResult {
        match self {
            Self::BalanceTooLow {
                contract,
                balance,
                amount,
            } => {
                u8(&0_u8, output)?;
                contract.bin_write(output)?;
                balance.bin_write(output)?;
                amount.bin_write(output)?;
                Ok(())
            }
            Self::UnspendableContract(contract) => {
                u8(&1_u8, output)?;
                contract.bin_write(output)?;
                Ok(())
            }
        }
    }
}

impl NomReader<'_> for TransferError {
    fn nom_read(input: &'_ [u8]) -> tezos_nom::NomResult<'_, Self> {
        let balance_too_low_parser = preceded(tag(0_u8.to_be_bytes()), |input| {
            let (input, contract) = Contract::nom_read(input)?;
            let (input, balance) = Narith::nom_read(input)?;
            let (input, amount) = Narith::nom_read(input)?;
            Ok((
                input,
                Self::BalanceTooLow {
                    contract,
                    balance,
                    amount,
                },
            ))
        });
        let unspendable_contract_parser = preceded(tag(1_u8.to_be_bytes()), |input| {
            let (input, contract) = Contract::nom_read(input)?;
            Ok((input, Self::UnspendableContract(contract)))
        });
        alt((balance_too_low_parser, unspendable_contract_parser))(input)
    }
}

#[derive(Debug, PartialEq, Eq, NomReader, BinWriter)]
pub enum ApplyOperationError {
    Reveal(RevealError),
    Transfer(TransferError),
}

impl From<RevealError> for ApplyOperationError {
    fn from(value: RevealError) -> Self {
        Self::Reveal(value)
    }
}

impl From<TransferError> for ApplyOperationError {
    fn from(value: TransferError) -> Self {
        Self::Transfer(value)
    }
}

impl From<RevealError> for OperationError {
    fn from(value: RevealError) -> Self {
        Self::Apply(value.into())
    }
}

impl From<TransferError> for OperationError {
    fn from(value: TransferError) -> Self {
        Self::Apply(value.into())
    }
}

#[derive(Debug, PartialEq, Eq, NomReader, BinWriter)]
pub enum OperationError {
    Validation(ValidityError),
    Apply(ApplyOperationError),
}

impl From<ValidityError> for OperationError {
    fn from(value: ValidityError) -> Self {
        Self::Validation(value)
    }
}

impl From<ApplyOperationError> for OperationError {
    fn from(value: ApplyOperationError) -> Self {
        Self::Apply(value)
    }
}

pub trait OperationKind {
    type Success: PartialEq + Debug + BinWriter + for<'a> NomReader<'a>;
}

/// Empty struct to implement [OperationKind] trait for Reveal
#[derive(PartialEq, Debug)]
pub struct Reveal;

#[derive(PartialEq, Debug, NomReader, BinWriter)]
pub struct RevealSuccess {
    pub consumed_gas: Narith,
}

#[derive(PartialEq, Debug, NomReader, BinWriter)]
pub struct RevealContent {
    pk: PublicKey,
}

#[derive(PartialEq, Debug, Clone)]
pub struct Empty;

impl BinWriter for Empty {
    fn bin_write(&self, _: &mut Vec<u8>) -> tezos_enc::BinResult {
        Ok(())
    }
}

impl NomReader<'_> for Empty {
    fn nom_read(input: &'_ [u8]) -> tezos_nom::NomResult<'_, Self> {
        Ok((input, Self))
    }
}

#[derive(PartialEq, Debug, NomReader, BinWriter)]
pub struct TransferSuccess {
    pub storage: Option<Vec<u8>>,
    #[encoding(dynamic, list)]
    pub balance_updates: Vec<BalanceUpdate>,
    #[encoding(dynamic, list)]
    pub ticket_receipt: Vec<Empty>,
    #[encoding(dynamic, list)]
    pub originated_contracts: Vec<Empty>,
    pub consumed_gas: Narith,
    pub storage_size: Narith,
    pub paid_storage_size_diff: Narith,
    pub allocated_destination_contract: bool,
    pub lazy_storage_diff: Option<Empty>,
}


#[derive(PartialEq, Debug, NomReader, BinWriter)]
pub enum TransferTarget {
    ToContrat(TransferSuccess),
}

/// Empty struct to implement [OperationKind] trait for Transfer
#[derive(PartialEq, Debug)]
pub struct Transfer;

impl OperationKind for Transfer {
    type Success = TransferTarget;
}

impl OperationKind for Reveal {
    type Success = RevealSuccess;
}

// Inspired from `operation_result` in `src/proto_alpha/lib_protocol/apply_operation_result.ml`
// Still need to implement Backtracked and Skipped
#[derive(PartialEq, Debug, BinWriter, NomReader)]
pub enum ContentResult<M: OperationKind> {
    Applied(M::Success),
    Failed(Vec<OperationError>),
}

/// A [Balance] updates can be triggered on different target
#[derive(PartialEq, Debug, NomReader, BinWriter)]
pub enum Balance {
    Account(Contract),
    Block,
}

#[derive(PartialEq, Debug, NomReader, BinWriter)]
pub enum UpdateOrigin {
    BlockApplication,
}

/// Depending of the sign of [changes], the balance is credited or debited
#[derive(PartialEq, Debug, NomReader, BinWriter)]
pub struct BalanceUpdate {
    pub balance: Balance,
    pub changes: i64,
    pub update_origin: UpdateOrigin,
}

// Inspired from `Manager_operation_result` case in 'kind contents_result type
// from `src/proto_alpha/lib_protocol/apply_results.ml` file.
// Still need to implement internal_results
#[derive(PartialEq, Debug, NomReader, BinWriter)]
pub struct OperationResult<M: OperationKind> {
    #[encoding(dynamic, list)]
    pub balance_updates: Vec<BalanceUpdate>,
    pub result: ContentResult<M>,
    #[encoding(dynamic, list)]
    pub internal_operation_results: Vec<Empty>,
}

#[derive(PartialEq, Debug, NomReader)]
pub enum OperationResultSum {
    Reveal(OperationResult<Reveal>),
    Transfer(OperationResult<Transfer>),
}

impl BinWriter for OperationResultSum {
    fn bin_write(&self, output: &mut Vec<u8>) -> tezos_enc::BinResult {
        match self {
            Self::Reveal(result) => result.bin_write(output),
            Self::Transfer(result) => result.bin_write(output),
        }
    }
}

pub fn produce_operation_result<M: OperationKind>(
    result: Result<M::Success, OperationError>,
) -> OperationResult<M> {
    match result {
        Ok(success) => OperationResult {
            balance_updates: vec![],
            result: ContentResult::Applied(success),
            internal_operation_results: vec![],
        },
        Err(operation_error) => OperationResult {
            balance_updates: vec![],
            result: ContentResult::Failed(vec![operation_error]),
            internal_operation_results: vec![],
        },
    }
}

#[derive(PartialEq, Debug, NomReader, BinWriter)]
pub enum OperationDataAndMetadata {
    OperationWithMetadata(OperationBatchWithMetadata),
}

#[derive(PartialEq, Debug, NomReader, BinWriter)]
pub struct OperationWithMetadata {
    pub content: ManagerOperationContent,
    pub receipt: OperationResultSum,
}

#[derive(PartialEq, Debug, NomReader, BinWriter)]
pub struct OperationBatchWithMetadata {
    #[encoding(dynamic, list)]
    pub operations: Vec<OperationWithMetadata>,
    pub signature: UnknownSignature,
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::operation::{ManagerOperation, TransferContent};
    use pretty_assertions::assert_eq;

    #[test]
    fn test_operation_with_metadata_tezos_compatibility() {
        let test_operation_with_metadata: OperationDataAndMetadata = OperationDataAndMetadata::OperationWithMetadata (
                 OperationBatchWithMetadata {
                    operations: vec![OperationWithMetadata {
                        content: ManagerOperationContent::Transfer(ManagerOperation { source: PublicKeyHash::from_b58check("tz1KqTpEZ7Yob7QbPE4Hy4Wo8fHG8LhKxZSx").unwrap(), fee: 468.into(), counter: 1.into(), gas_limit: 2169.into(), storage_limit: 0.into(), operation: TransferContent {
                            amount: 42000000.into(),
                            destination: Contract::from_b58check("tz1gjaF81ZRRvdzjobyfVNsAeSC6PScjfQwN").unwrap(),
                            parameters: None,
                        } }),
                        receipt: OperationResultSum::Transfer(OperationResult { balance_updates: vec![], result: ContentResult::Applied(
                            TransferTarget::ToContrat(
                            TransferSuccess { storage: None, lazy_storage_diff: None, balance_updates: vec![
                            BalanceUpdate { balance: Balance::Account(Contract::Implicit(PublicKeyHash::from_b58check("tz1KqTpEZ7Yob7QbPE4Hy4Wo8fHG8LhKxZSx").unwrap())), changes: -42000000,update_origin : UpdateOrigin::BlockApplication },
                            BalanceUpdate { balance: Balance::Account(Contract::Implicit(PublicKeyHash::from_b58check("tz1gjaF81ZRRvdzjobyfVNsAeSC6PScjfQwN").unwrap())), changes: 42000000,update_origin : UpdateOrigin::BlockApplication}
                            ], ticket_receipt: vec![], originated_contracts: vec![], consumed_gas: 2169000.into(), storage_size: 0.into(), paid_storage_size_diff: 0.into(), allocated_destination_contract: false }
                            ))

                        , internal_operation_results: vec![] })
                    }],
                    signature:  UnknownSignature::from_base58_check(
                        "sigPc9gwEse2o5nsicnNeWLjLgoMbEGumXw7PErAkMMa1asXVKRq43RPd7TnUKYwuHmejxEu15XTyV1iKGiaa8akFHK7CCEF"
                    ).unwrap(),
                });

        let mut output = vec![];
        let _kernel_operation_and_receipt = OperationDataAndMetadata::bin_write(
            &test_operation_with_metadata,
            &mut output,
        );

        let operation_and_receipt_bytes = "00000000966c0002298c03ed7d454a101eb7022bc95f7e5f41ac78d40301f9100080bd83140000e7670f32038107a59a2b9cfefae36ea21f5aa63c00000000000000000000004000000002298c03ed7d454a101eb7022bc95f7e5f41ac78fffffffffd7f218000000000e7670f32038107a59a2b9cfefae36ea21f5aa63c000000000280de80000000000000000000a8b1840100000000000000000c5e6f3021d6effcc1b99d918a3db6dd4820893f076386fb9c85bf62f497870936898e970901e5f8b3e41a8eb0aa1a578811c110415c01719e6ed2dc6e96bb0a";

        assert_eq!(hex::encode(output), operation_and_receipt_bytes);
    }
}
