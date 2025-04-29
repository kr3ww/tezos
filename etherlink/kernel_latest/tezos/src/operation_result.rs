// SPDX-FileCopyrightText: 2025 Functori <contact@functori.com>
//
// SPDX-License-Identifier: MIT

//! Tezos operations

use nom::branch::alt;
use nom::bytes::complete::tag;
use nom::sequence::preceded;
/// The whole module is inspired of `src/proto_alpha/lib_protocol/apply_result.ml` to represent the result of an operation
use std::fmt::Debug;
use tezos_data_encoding::enc as tezos_enc;
use tezos_data_encoding::enc::u8;
use tezos_data_encoding::nom as tezos_nom;
use tezos_data_encoding::types::Narith;
use tezos_data_encoding::types::Zarith;
use tezos_enc::BinWriter;
use tezos_nom::NomReader;
use tezos_smart_rollup::types::Contract;
use tezos_smart_rollup::types::{PublicKey, PublicKeyHash};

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
pub enum TransactionError {
    BalanceTooLow {
        contract: Contract,
        balance: Narith,
        amount: Narith,
    },
    UnspendableContract(Contract),
}

impl BinWriter for TransactionError {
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

impl NomReader<'_> for TransactionError {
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
pub enum ManagerError {
    Reveal(RevealError),
    Transaction(TransactionError),
}

impl From<RevealError> for ManagerError {
    fn from(value: RevealError) -> Self {
        Self::Reveal(value)
    }
}

impl From<TransactionError> for ManagerError {
    fn from(value: TransactionError) -> Self {
        Self::Transaction(value)
    }
}

impl From<RevealError> for OperationError {
    fn from(value: RevealError) -> Self {
        Self::Manager(value.into())
    }
}

impl From<TransactionError> for OperationError {
    fn from(value: TransactionError) -> Self {
        Self::Manager(value.into())
    }
}

#[derive(Debug, PartialEq, Eq, NomReader, BinWriter)]
pub enum OperationError {
    Validation(ValidityError),
    Manager(ManagerError),
}

impl From<ValidityError> for OperationError {
    fn from(value: ValidityError) -> Self {
        Self::Validation(value)
    }
}

impl From<ManagerError> for OperationError {
    fn from(value: ManagerError) -> Self {
        Self::Manager(value)
    }
}

pub trait ManagerKind {
    type Success: PartialEq + Debug + BinWriter + for<'a> NomReader<'a>;

    fn kind() -> Self;
}

/// Empty struct to implement [ManagerKind] trait for Reveal
#[derive(PartialEq, Debug)]
pub struct Reveal;

#[derive(PartialEq, Debug, NomReader, BinWriter)]
pub struct RevealSuccess {
    pub consumed_gas: Narith,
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

#[derive(PartialEq, Debug, BinWriter, NomReader)]
pub struct TransferSuccess {
    pub storage: Option<Empty>,
    pub lazy_storage_diff: Option<Empty>,
    pub balance_updates: Vec<BalanceUpdate>,
    pub ticket_receipt: Vec<Empty>,
    pub originated_contracts: Vec<Empty>,
    pub consumed_gas: Narith,
    pub storage_size: Narith,
    pub paid_storage_size_diff: Narith,
    pub allocated_destination_contract: bool,
}

/// Empty struct to implement [ManagerKind] trait for Transfer
#[derive(PartialEq, Debug)]
pub struct Transfer;

impl ManagerKind for Transfer {
    type Success = TransferSuccess;

    fn kind() -> Self {
        Self
    }
}

impl ManagerKind for Reveal {
    type Success = RevealSuccess;

    fn kind() -> Self {
        Self
    }
}

// Inspired from `src/proto_alpha/lib_protocol/apply_operation_result.ml`
// Still need to implement Backtracked and Skipped
#[derive(PartialEq, Debug, BinWriter, NomReader)]
pub enum OperationStatus<M: ManagerKind> {
    Applied(M::Success),
    Failed(Vec<OperationError>),
}

/// A [Balance] updates can be triggered on different target
#[derive(PartialEq, Debug, NomReader, BinWriter)]
pub enum Balance {
    Account(Contract),
    BlockFees,
}

/// Depending of the sign of [credited], the account is credited or debited
#[derive(PartialEq, Debug, NomReader, BinWriter)]
pub struct BalanceUpdate {
    pub balance: Balance,
    pub credited: Zarith,
}

// Inspired from `src/proto_alpha/lib_protocol/apply_results.ml`
// Still need to implement internal_results
#[derive(PartialEq, Debug, NomReader, BinWriter)]
pub struct ManagerReceipt<M: ManagerKind> {
    pub balance_updates: Vec<BalanceUpdate>,
    pub result: OperationStatus<M>,
}

#[derive(PartialEq, Debug, NomReader, BinWriter)]
pub enum OperationReceipt {
    RevealReceipt(ManagerReceipt<Reveal>),
    TransferReceipt(ManagerReceipt<Transfer>),
}

pub fn produce_operation_result<M: ManagerKind>(
    result: Result<M::Success, OperationError>,
) -> ManagerReceipt<M> {
    match result {
        Ok(success) => ManagerReceipt {
            balance_updates: vec![],
            result: OperationStatus::Applied(success),
        },
        Err(operation_error) => ManagerReceipt {
            balance_updates: vec![],
            result: OperationStatus::Failed(vec![operation_error]),
        },
    }
}
