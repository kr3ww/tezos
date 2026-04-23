// SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>
// SPDX-FileCopyrightText: 2026 Functori <contact@functori.com>
//
// SPDX-License-Identifier: MIT

use revm_interpreter::Gas;
use tezos_smart_rollup_host::runtime::RuntimeError;

use crate::error::{
    ArithmeticError, DecodeError, InternalError, StateError, StorageError,
};

/// Actual errors produced by custom precompiles. These are propagated
/// up the stack as regular errors (as opposed to the revert-like
/// variants of [`CustomPrecompileError`], which the provider catches
/// and turns into an [`revm_interpreter::InterpreterResult`]).
#[derive(Debug)]
pub enum CustomPrecompileAbort {
    Runtime(RuntimeError),
    Crac(String),
}

#[derive(Debug)]
pub enum CustomPrecompileError {
    Revert(String),
    RevertKeepGas(String, Gas),
    OutOfGas(Gas),
    Abort(CustomPrecompileAbort),
}

impl From<CustomPrecompileAbort> for CustomPrecompileError {
    fn from(abort: CustomPrecompileAbort) -> Self {
        CustomPrecompileError::Abort(abort)
    }
}

impl From<RuntimeError> for CustomPrecompileError {
    fn from(error: RuntimeError) -> Self {
        match error {
            RuntimeError::PathNotFound => {
                CustomPrecompileError::Revert("Path not found".to_string())
            }
            other => CustomPrecompileError::Abort(CustomPrecompileAbort::Runtime(other)),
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
        CustomPrecompileError::Revert(error.to_string())
    }
}

impl From<InternalError> for CustomPrecompileError {
    fn from(error: InternalError) -> Self {
        match error {
            InternalError::Storage(e) => e.into(),
            InternalError::Decode(e) => e.into(),
            InternalError::Arithmetic(e) => e.into(),
            InternalError::State(e) => e.into(),
        }
    }
}
