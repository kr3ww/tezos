// SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>
//
// SPDX-License-Identifier: MIT

use std::collections::HashMap;

use primitive_types::U256;
use tezos_evm_runtime::runtime::Runtime;
use tezos_smart_rollup_host::runtime::RuntimeError;
use thiserror::Error;

#[derive(Eq, PartialEq, Debug, Error)]
pub enum TezosXRuntimeError {
    #[error("RuntimeId not in registry")]
    RuntimeNotFound(RuntimeId),
    #[error("Conversion error: {0}")]
    ConversionError(String),
    #[error("Runtime error: {0}")]
    Runtime(#[from] RuntimeError),
    #[error("Storage error: {0}")]
    Storage(#[from] tezos_storage::error::Error),
    #[error("Path error: {0}")]
    Path(#[from] tezos_smart_rollup_host::path::PathError),
    #[error("Custom error: {0}")]
    Custom(String),
}

/// Structure storing all runtimes. This allows a runtime to use another one,
/// without needing to know about the implementation, without needing to depend
/// on the crate.
#[derive(Default)]
pub struct Registry<Host: Runtime> {
    pub runtimes: HashMap<RuntimeId, Box<dyn RuntimeInterface<Host>>>,
}

impl<Host: Runtime> Registry<Host> {
    pub fn new() -> Self {
        Registry {
            runtimes: HashMap::new(),
        }
    }
    pub fn push_runtime(
        &mut self,
        runtime_id: RuntimeId,
        runtime: Box<dyn RuntimeInterface<Host>>,
    ) {
        self.runtimes.insert(runtime_id, runtime);
    }

    pub fn bridge(
        &self,
        host: &mut Host,
        destination_runtime: RuntimeId,
        destination_address: &[u8],
        source_address: &[u8],
        amount: U256,
        data: &[u8],
    ) -> Result<Vec<u8>, TezosXRuntimeError> {
        let runtime = self
            .runtimes
            .get(&destination_runtime)
            .ok_or(TezosXRuntimeError::RuntimeNotFound(destination_runtime))?;
        runtime.call(
            self,
            host,
            source_address,
            destination_address,
            amount,
            data,
        )
    }

    pub fn generate_alias(
        &self,
        host: &mut Host,
        native_address: &[u8],
        runtime_id: RuntimeId,
    ) -> Result<Vec<u8>, TezosXRuntimeError> {
        let runtime = self
            .runtimes
            .get(&runtime_id)
            .ok_or(TezosXRuntimeError::RuntimeNotFound(runtime_id))?;
        runtime.generate_alias(self, host, native_address)
    }

    pub fn address_from_string(
        &self,
        address_str: &str,
        runtime_id: RuntimeId,
    ) -> Result<Vec<u8>, TezosXRuntimeError> {
        let runtime = self
            .runtimes
            .get(&runtime_id)
            .ok_or(TezosXRuntimeError::RuntimeNotFound(runtime_id))?;
        runtime.address_from_string(address_str)
    }

    #[cfg(feature = "testing")]
    pub fn string_from_address(
        &self,
        address: &[u8],
        runtime_id: RuntimeId,
    ) -> Result<String, TezosXRuntimeError> {
        let runtime = self
            .runtimes
            .get(&runtime_id)
            .ok_or(TezosXRuntimeError::RuntimeNotFound(runtime_id))?;
        runtime.string_from_address(address)
    }

    #[cfg(feature = "testing")]
    pub fn get_balance(
        &self,
        host: &mut Host,
        address: &[u8],
        runtime_id: RuntimeId,
    ) -> Result<U256, TezosXRuntimeError> {
        let runtime = self
            .runtimes
            .get(&runtime_id)
            .ok_or(TezosXRuntimeError::RuntimeNotFound(runtime_id))?;
        runtime.get_balance(host, address)
    }
}

pub trait RuntimeInterface<Host: Runtime> {
    // TODO: Probably need to pass more data to initialize
    // a real operation when creating an alias.
    fn generate_alias(
        &self,
        registry: &Registry<Host>,
        host: &mut Host,
        native_address: &[u8],
    ) -> Result<Vec<u8>, TezosXRuntimeError>;

    // This is a just a placeholder for now to show how the
    //interface would look like.
    // TODO: Probably need to pass and return more data to
    // initialize a real operation when we will implement this.
    // Amounts should have been subtracted from the sender
    // before calling this function.
    fn call(
        &self,
        registry: &Registry<Host>,
        host: &mut Host,
        from: &[u8],
        to: &[u8],
        amount: U256,
        data: &[u8],
    ) -> Result<Vec<u8>, TezosXRuntimeError>;

    fn address_from_string(
        &self,
        address_str: &str,
    ) -> Result<Vec<u8>, TezosXRuntimeError>;

    #[cfg(feature = "testing")]
    fn string_from_address(&self, address: &[u8]) -> Result<String, TezosXRuntimeError>;

    #[cfg(feature = "testing")]
    fn get_balance(
        &self,
        host: &mut Host,
        address: &[u8],
    ) -> Result<U256, TezosXRuntimeError>;
}

#[derive(Eq, PartialEq, Hash, Debug)]
pub enum RuntimeId {
    Tezos = 0,
    Ethereum = 1,
}

impl From<RuntimeId> for u8 {
    fn from(value: RuntimeId) -> Self {
        match value {
            RuntimeId::Tezos => 0,
            RuntimeId::Ethereum => 1,
        }
    }
}

impl TryFrom<u8> for RuntimeId {
    type Error = &'static str;
    fn try_from(value: u8) -> Result<Self, Self::Error> {
        match value {
            0 => Ok(RuntimeId::Tezos),
            1 => Ok(RuntimeId::Ethereum),
            _ => Err("Invalid RuntimeId value"),
        }
    }
}
