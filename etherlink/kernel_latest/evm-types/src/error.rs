// SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>
// SPDX-FileCopyrightText: 2026 Functori <contact@functori.com>
//
// SPDX-License-Identifier: MIT

use revm_database_interface::DBErrorMarker;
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
    Utf8(String),
    #[error("Bytecode decoding failed: {0}")]
    Bytecode(String),
    #[error("Bytes array conversion failed: {0}")]
    BytesConversion(String),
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
    #[error("Amount conversion overflow: {0}")]
    AmountConversion(String),
    #[error("Invalid base-fee-per-gas conversion: {0}")]
    BaseFeePerGas(String),
}

#[derive(Error, Debug, PartialEq, Eq, Clone)]
pub enum StateError {
    #[error("Authorization list cannot be empty per EIP-7702.")]
    EmptyAuthorizationList,
    #[error("Building the transaction environment failed with: {0}")]
    TxEnvBuild(String),
    #[error("Access list propagation failed: {0}")]
    AccessListPropagation(String),
    #[error("CRAC block abort: {0}")]
    CracBlockAbort(String),
    #[error("Invalid routing info length")]
    InvalidRoutingInfoLength,
    #[error("Bytecode encoding failure: {0}")]
    BinWrite(String),
    #[error("Indexable storage failure: {0}")]
    IndexableStorage(String),
    #[error("Can't convert deposit receiver")]
    InvalidDepositReceiver,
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
    #[error("Gas for fees overflowed u64::max in conversion")]
    FeesToGasOverflow,
    #[error("Insufficient gas to cover the non-execution fees")]
    GasToFeesUnderflow,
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

impl DBErrorMarker for InternalError {}
