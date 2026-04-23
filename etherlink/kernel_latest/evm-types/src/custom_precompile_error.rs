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
    RevertKeepGas(String, Gas),
    OutOfGas(Gas),
    Abort(CustomPrecompileAbort),
}

impl From<CustomPrecompileAbort> for CustomPrecompileError {
    fn from(abort: CustomPrecompileAbort) -> Self {
        CustomPrecompileError::Abort(abort)
    }
}

/// Classify a source error as an abort or a revert carrying the
/// remaining `gas`. There is no gas-less revert variant on
/// [`CustomPrecompileError`], so the gas context is required at the
/// conversion boundary.
pub trait IntoWithRemainder {
    fn into_with_remainder(self, gas: Gas) -> CustomPrecompileError;
}

impl IntoWithRemainder for RuntimeError {
    fn into_with_remainder(self, gas: Gas) -> CustomPrecompileError {
        match self {
            RuntimeError::PathNotFound => {
                CustomPrecompileError::RevertKeepGas("Path not found".to_string(), gas)
            }
            other => CustomPrecompileError::Abort(CustomPrecompileAbort::Runtime(other)),
        }
    }
}

impl IntoWithRemainder for StorageError {
    fn into_with_remainder(self, gas: Gas) -> CustomPrecompileError {
        match self {
            StorageError::Runtime(e) => e.into_with_remainder(gas),
            StorageError::Path(e) => {
                CustomPrecompileError::RevertKeepGas(e.to_string(), gas)
            }
        }
    }
}

impl IntoWithRemainder for DecodeError {
    fn into_with_remainder(self, gas: Gas) -> CustomPrecompileError {
        CustomPrecompileError::RevertKeepGas(self.to_string(), gas)
    }
}

impl IntoWithRemainder for ArithmeticError {
    fn into_with_remainder(self, gas: Gas) -> CustomPrecompileError {
        CustomPrecompileError::RevertKeepGas(self.to_string(), gas)
    }
}

impl IntoWithRemainder for StateError {
    fn into_with_remainder(self, gas: Gas) -> CustomPrecompileError {
        CustomPrecompileError::RevertKeepGas(self.to_string(), gas)
    }
}

impl IntoWithRemainder for InternalError {
    fn into_with_remainder(self, gas: Gas) -> CustomPrecompileError {
        match self {
            InternalError::Storage(e) => e.into_with_remainder(gas),
            InternalError::Decode(e) => e.into_with_remainder(gas),
            InternalError::Arithmetic(e) => e.into_with_remainder(gas),
            InternalError::State(e) => e.into_with_remainder(gas),
        }
    }
}
