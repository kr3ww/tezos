// SPDX-FileCopyrightText: 2025 Functori <contact@functori.com>
//
// SPDX-License-Identifier: MIT

//! Tezos operations

/// The whole module is inspired of `src/proto_alpha/lib_protocol/apply_result.ml` to represent the result of an operation
use ::nom::branch::alt;
use ::nom::bytes::complete::tag;
use ::nom::combinator::map;
use nom::sequence::preceded;
use std::fmt::Debug;
use tezos_data_encoding::enc as tezos_enc;
use tezos_data_encoding::nom as tezos_nom;
use tezos_data_encoding::nom::NomReader;
use tezos_enc::BinWriter;
use tezos_smart_rollup::types::Contract;
use tezos_smart_rollup::types::{PublicKey, PublicKeyHash};

#[derive(Debug, PartialEq, Eq)]
pub enum ValidityError {
    InvalidCounter(num_bigint::BigUint),
    CantPayFees(num_bigint::BigUint),
    EmptyImplicitContract,
}

impl NomReader<'_> for ValidityError {
    fn nom_read(input: &'_ [u8]) -> tezos_data_encoding::nom::NomResult<'_, Self> {
        let (remaining, result) = alt((
            preceded(tag(&[0_u8][..]), |input| {
                let (remaining, counter) = tezos_nom::n_bignum(input)?;
                Ok((remaining, Self::InvalidCounter(counter)))
            }),
            preceded(tag(&[1_u8][..]), |input| {
                let (remaining, fees) = tezos_nom::n_bignum(input)?;
                Ok((remaining, Self::CantPayFees(fees)))
            }),
            map(tag(&[2_u8][..]), |_| Self::EmptyImplicitContract),
        ))(input)?;
        Ok((remaining, result))
    }
}

impl BinWriter for ValidityError {
    fn bin_write(&self, output: &mut Vec<u8>) -> tezos_data_encoding::enc::BinResult {
        match self {
            ValidityError::InvalidCounter(counter) => {
                tezos_enc::u8(&0_u8, output)?;
                tezos_enc::n_bignum(counter, output)?;
                Ok(())
            }
            ValidityError::CantPayFees(fees) => {
                tezos_enc::u8(&1_u8, output)?;
                tezos_enc::n_bignum(fees, output)?;
                Ok(())
            }
            ValidityError::EmptyImplicitContract => tezos_enc::u8(&2_u8, output),
        }
    }
}

#[derive(Debug, PartialEq, Eq, NomReader, BinWriter)]
pub enum ManagerError {
    PreviouslyRevealedKey(PublicKey),
    InconsistentHash(PublicKeyHash),
    InconsistentPublicKey(PublicKeyHash),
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

    fn balance_updates(success: &Self::Success) -> BalanceUpdates;
}

/// Empty struct to implement [ManagerKind] trait for Reveal
#[derive(PartialEq, Debug)]
pub struct Reveal;

#[derive(PartialEq, Debug)]
pub struct RevealSuccess {
    pub consumed_gas: num_bigint::BigUint,
}

impl NomReader<'_> for RevealSuccess {
    fn nom_read(input: &'_ [u8]) -> tezos_nom::NomResult<'_, Self> {
        let (remaining, consumed_gas) = tezos_nom::n_bignum(input)?;
        Ok((remaining, RevealSuccess { consumed_gas }))
    }
}

impl BinWriter for RevealSuccess {
    fn bin_write(&self, output: &mut Vec<u8>) -> tezos_enc::BinResult {
        tezos_enc::n_bignum(&self.consumed_gas, output)
    }
}
#[derive(PartialEq, Debug, NomReader, BinWriter)]
pub struct RevealContent {
    pk: PublicKey,
}

impl ManagerKind for Reveal {
    type Success = RevealSuccess;

    fn kind() -> Self {
        Self
    }

    fn balance_updates(_success: &Self::Success) -> BalanceUpdates {
        BalanceUpdates(vec![])
    }
}

#[derive(PartialEq, Debug)]
pub struct OperationErrors(pub Vec<OperationError>);

impl From<Vec<OperationError>> for OperationErrors {
    fn from(value: Vec<OperationError>) -> Self {
        OperationErrors(value)
    }
}

impl NomReader<'_> for OperationErrors {
    fn nom_read(input: &'_ [u8]) -> tezos_nom::NomResult<'_, Self> {
        let (remaining, errors) = tezos_nom::list(OperationError::nom_read)(input)?;
        Ok((remaining, OperationErrors(errors)))
    }
}

impl BinWriter for OperationErrors {
    fn bin_write(&self, output: &mut Vec<u8>) -> tezos_enc::BinResult {
        tezos_enc::list(OperationError::bin_write)(&self.0, output)
    }
}

// Inspired from `src/proto_alpha/lib_protocol/apply_operation_result.ml`
// Still need to implement Backtracked and Skipped
#[derive(PartialEq, Debug, BinWriter, NomReader)]
pub enum OperationStatus<M: ManagerKind> {
    Applied(M::Success),
    Failed(OperationError),
}

/// A Balance updates can be triggered on different target
#[derive(PartialEq, Debug, NomReader, BinWriter)]
pub enum Balance {
    Account(Contract),
    BlockFees,
}

/// A Balance can be credited or debited, the [Origin] defines
/// which entity is concerned
#[derive(PartialEq, Debug)]
pub enum BalanceUpdate {
    Credited {
        balance: Balance,
        credited: num_bigint::BigUint,
    },
    Debited {
        balance: Balance,
        debited: num_bigint::BigUint,
    },
}

impl NomReader<'_> for BalanceUpdate {
    fn nom_read(input: &'_ [u8]) -> tezos_data_encoding::nom::NomResult<'_, Self> {
        let (remaining, result) = alt((
            preceded(tag(&[0_u8][..]), |input| {
                let (remaining, balance) = Balance::nom_read(input)?;
                let (remaining, credited) = tezos_nom::n_bignum(remaining)?;
                Ok((remaining, BalanceUpdate::Credited { balance, credited }))
            }),
            preceded(tag(&[1_u8][..]), |input| {
                let (remaining, balance) = Balance::nom_read(input)?;
                let (remaining, debited) = tezos_nom::n_bignum(remaining)?;
                Ok((remaining, BalanceUpdate::Debited { balance, debited }))
            }),
        ))(input)?;
        Ok((remaining, result))
    }
}

impl BinWriter for BalanceUpdate {
    fn bin_write(&self, output: &mut Vec<u8>) -> tezos_enc::BinResult {
        match self {
            Self::Credited { balance, credited } => {
                tezos_enc::u8(&0_u8, output)?;
                balance.bin_write(output)?;
                tezos_enc::n_bignum(credited, output)?;
                Ok(())
            }
            Self::Debited { balance, debited } => {
                tezos_enc::u8(&1_u8, output)?;
                balance.bin_write(output)?;
                tezos_enc::n_bignum(debited, output)?;
                Ok(())
            }
        }
    }
}

/// A Balance updates can be triggered on different target
#[derive(PartialEq, Debug)]
pub struct BalanceUpdates(pub Vec<BalanceUpdate>);

impl From<Vec<BalanceUpdate>> for BalanceUpdates {
    fn from(value: Vec<BalanceUpdate>) -> Self {
        BalanceUpdates(value)
    }
}

impl NomReader<'_> for BalanceUpdates {
    fn nom_read(input: &'_ [u8]) -> tezos_nom::NomResult<'_, Self> {
        let (remaining, updates) = tezos_nom::list(BalanceUpdate::nom_read)(input)?;
        Ok((remaining, BalanceUpdates(updates)))
    }
}

impl BinWriter for BalanceUpdates {
    fn bin_write(&self, output: &mut Vec<u8>) -> tezos_enc::BinResult {
        tezos_enc::list(BalanceUpdate::bin_write)(&self.0, output)
    }
}

// Inspired from `src/proto_alpha/lib_protocol/apply_results.ml`
// Still need to implement internal_results
#[derive(PartialEq, Debug, NomReader, BinWriter)]
pub struct ManagerReceipt<M: ManagerKind> {
    pub balance_updates: BalanceUpdates,
    pub result: OperationStatus<M>,
}

#[derive(PartialEq, Debug, NomReader, BinWriter)]
pub enum OperationReceipt {
    RevealReceipt(ManagerReceipt<Reveal>),
}
