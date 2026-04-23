// SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>
// SPDX-FileCopyrightText: 2026 Functori <contact@functori.com>
//
// SPDX-License-Identifier: MIT

use revm_interpreter::Gas;
use tezos_smart_rollup_host::runtime::RuntimeError;

use crate::error::{
    ArithmeticError, DecodeError, InternalError, StateError, StorageError,
};

#[derive(Debug)]
pub enum CustomPrecompileError {
    RuntimeAbort(RuntimeError),
    CracAbort(String),
    Revert(String),
    RevertKeepGas(String, Gas),
    OutOfGas(Gas),
}

impl From<RuntimeError> for CustomPrecompileError {
    fn from(error: RuntimeError) -> Self {
        match error {
            RuntimeError::PathNotFound => {
                CustomPrecompileError::Revert("Path not found".to_string())
            }
            other => CustomPrecompileError::RuntimeAbort(other),
        }
    }
}

impl From<StorageError> for CustomPrecompileError {
    fn from(error: StorageError) -> Self {
        match error {
            StorageError::Runtime(runtime) => runtime.into(),
            StorageError::Path(path) => CustomPrecompileError::Revert(path.to_string()),
        }
    }
}

impl From<DecodeError> for CustomPrecompileError {
    fn from(error: DecodeError) -> Self {
        CustomPrecompileError::Revert(error.to_string())
    }
}

impl From<ArithmeticError> for CustomPrecompileError {
    fn from(error: ArithmeticError) -> Self {
        CustomPrecompileError::Revert(error.to_string())
    }
}

impl From<StateError> for CustomPrecompileError {
    fn from(error: StateError) -> Self {
        match error {
            StateError::CracBlockAbort(msg) => CustomPrecompileError::CracAbort(msg),
            other => CustomPrecompileError::Revert(other.to_string()),
        }
    }
}

impl From<InternalError> for CustomPrecompileError {
    fn from(error: InternalError) -> Self {
        match error {
            InternalError::Storage(e) => e.into(),
            InternalError::Decode(e) => e.into(),
            InternalError::Arithmetic(e) => e.into(),
            InternalError::State(e) => e.into(),
            InternalError::FeesToGasOverflow => CustomPrecompileError::Revert(
                "Fees to gas conversion overflow".to_string(),
            ),
            InternalError::GasToFeesUnderflow => CustomPrecompileError::Revert(
                "Gas to fees conversion underflow".to_string(),
            ),
        }
    }
}
