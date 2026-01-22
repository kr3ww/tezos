// SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>
//
// SPDX-License-Identifier: MIT

use std::collections::HashMap;

use primitive_types::U256;
use tezos_evm_runtime::runtime::Runtime;
use thiserror::Error;

#[derive(Eq, PartialEq, Debug, Error)]
pub enum TezosXRuntimeError {
    #[error("RuntimeId not in registry")]
    RuntimeNotFound(RuntimeId),
}

/// Structure storing all runtimes. This allows a runtime to use another one,
/// without needing to know about the implementation, without needing to depend
/// on the crate.
pub struct Registry<Host: Runtime> {
    pub runtimes: HashMap<RuntimeId, Box<dyn RuntimeInterfaceV2<Host>>>,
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
        runtime: Box<dyn RuntimeInterfaceV2<Host>>,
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
        runtime.generate_alias(host, native_address)
    }
}

pub trait RuntimeInterfaceV2<Host: Runtime> {
    // TODO: Probably need to pass more data to initialize
    // a real operation when creating an alias.
    fn generate_alias(
        &self,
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

/// previous interface, still included to allow compilation
pub trait RuntimeInterface {
    type AddressType;
    type Error: std::error::Error;
    // TODO: Probably need to pass more data to initialize
    // a real operation when creating an alias.
    fn generate_alias(
        &self,
        host: &mut impl Runtime,
        native_address: &[u8],
    ) -> Result<Self::AddressType, Self::Error>;
    // This is a just a placeholder for now to show how the
    //interface would look like.
    // TODO: Probably need to pass and return more data to
    // initialize a real operation when we will implement this.
    // Amounts should have been subtracted from the sender
    // before calling this function.
    fn call(
        &self,
        host: &mut impl Runtime,
        from: &Self::AddressType,
        to: &Self::AddressType,
        amount: U256,
        data: &[u8],
    ) -> Result<Vec<u8>, Self::Error>;

    fn encode_address(&self, address: &Self::AddressType)
        -> Result<Vec<u8>, Self::Error>;
    fn decode_address(&self, data: &[u8]) -> Result<Self::AddressType, Self::Error>;
}
