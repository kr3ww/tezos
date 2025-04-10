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
