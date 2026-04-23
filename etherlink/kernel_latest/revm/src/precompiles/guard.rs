// SPDX-FileCopyrightText: 2025 Nomadic Labs <contact@nomadic-labs.com>
// SPDX-FileCopyrightText: 2025 Functori <contact@functori.com>
//
// SPDX-License-Identifier: MIT

use evm_types::{InternalError, StateError};
use revm::{
    interpreter::{CallInputs, Gas, InstructionResult, InterpreterResult},
    primitives::{Address, Bytes},
};
use std::fmt::Display;

pub(crate) fn guard(
    current: Address,
    authorized: &[Address],
    inputs: &CallInputs,
) -> Result<(), InternalError> {
    if inputs.target_address != inputs.bytecode_address {
        return Err(StateError::DelegateOrCallcodeNotAllowed.into());
    }
    if inputs.target_address != current {
        return Err(StateError::InvalidTransferTargetAddress.into());
    }
    if inputs.is_static {
        return Err(StateError::StaticCallNotAllowed.into());
    }
    if !authorized.contains(&inputs.caller) {
        return Err(StateError::UnauthorizedCaller.into());
    }
    Ok(())
}

pub(crate) fn revert<R>(reason: R, gas: Gas) -> InterpreterResult
where
    R: Display,
{
    InterpreterResult {
        result: InstructionResult::Revert,
        gas,
        output: Bytes::copy_from_slice(reason.to_string().as_bytes()),
    }
}

pub(crate) fn out_of_gas(gas: u64) -> InterpreterResult {
    InterpreterResult {
        result: InstructionResult::OutOfGas,
        gas: Gas::new_spent(gas),
        output: Bytes::new(),
    }
}
