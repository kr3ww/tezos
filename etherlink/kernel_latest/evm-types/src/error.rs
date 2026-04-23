// SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>
// SPDX-FileCopyrightText: 2026 Functori <contact@functori.com>
//
// SPDX-License-Identifier: MIT

use revm_database_interface::DBErrorMarker;
use rlp::DecoderError;
use std::string::FromUtf8Error;
use tezos_smart_rollup_host::{path::PathError, runtime::RuntimeError};
use thiserror::Error;

#[derive(Error, Debug, PartialEq, Eq, Clone)]
pub enum StorageError {
    #[error("Runtime error: {0}")]
    Runtime(#[from] RuntimeError),
    #[error("Path error: {0}")]
    Path(#[from] PathError),
}

#[derive(Error, Debug, PartialEq, Eq, Clone)]
pub enum DecodeError {
    #[error("UTF-8 decoding failed: {0}")]
    Utf8(#[from] FromUtf8Error),
    #[error("Bytecode decoding failed: {0}")]
    Bytecode(String),
    #[error("RLP decoding failed: {0}")]
    Rlp(#[from] DecoderError),
    #[error("Base58Check decoding failed: {0}")]
    Base58(String),
    #[error("Malformed block hash")]
    MalformedBlockHash,
}

#[derive(Error, Debug, PartialEq, Eq, Clone)]
pub enum ArithmeticError {
    #[error("Balance overflow")]
    BalanceOverflow,
    #[error("Balance underflow")]
    BalanceUnderflow,
    #[error("Global counter overflow")]
    GlobalCounterOverflow,
    #[error("Amount conversion overflow")]
    AmountConversion,
    #[error("Invalid base-fee-per-gas conversion")]
    BaseFeePerGas,
}

#[derive(Error, Debug, PartialEq, Eq, Clone)]
pub enum StateError {
    #[error("Authorization list cannot be empty per EIP-7702.")]
    EmptyAuthorizationList,
    #[error("Building the transaction environment failed with: {0}")]
    TxEnvBuild(String),
    #[error("Access list should only be set once per context")]
    AccessListAlreadySet,
    #[error("Invalid routing info length")]
    InvalidRoutingInfoLength,
    #[error("Bytecode encoding failure: {0}")]
    BinWrite(String),
    #[error("Indexable storage failure: {0}")]
    IndexableStorage(String),
    #[error("Can't convert deposit receiver")]
    InvalidDepositReceiver,
    #[error("Deposit already removed")]
    DepositAlreadyRemoved,
    #[error("DELEGATECALLs and CALLCODEs are not allowed")]
    DelegateOrCallcodeNotAllowed,
    #[error("invalid transfer target address")]
    InvalidTransferTargetAddress,
    #[error("STATICCALLs are not allowed")]
    StaticCallNotAllowed,
    #[error("unauthorized caller")]
    UnauthorizedCaller,
}

#[derive(Error, Debug, PartialEq, Eq, Clone)]
pub enum InternalError {
    #[error(transparent)]
    Storage(#[from] StorageError),
    #[error(transparent)]
    Decode(#[from] DecodeError),
    #[error(transparent)]
    Arithmetic(#[from] ArithmeticError),
    #[error(transparent)]
    State(#[from] StateError),
}

impl From<RuntimeError> for InternalError {
    fn from(e: RuntimeError) -> Self {
        InternalError::Storage(StorageError::Runtime(e))
    }
}

impl From<PathError> for InternalError {
    fn from(e: PathError) -> Self {
        InternalError::Storage(StorageError::Path(e))
    }
}

impl From<FromUtf8Error> for InternalError {
    fn from(e: FromUtf8Error) -> Self {
        InternalError::Decode(DecodeError::Utf8(e))
    }
}

impl From<DecoderError> for InternalError {
    fn from(e: DecoderError) -> Self {
        InternalError::Decode(DecodeError::Rlp(e))
    }
}

impl DBErrorMarker for InternalError {}
