use std::ops::Deref;

use alloy_primitives::{hex::FromHex, Bytes, Keccak256, B256};
use revm_etherlink::{
    helpers::legacy::u256_to_alloy,
    precompiles::constants::ALWAYS_REVERT_SOL_CONTRACT,
    storage::{code::CodeStorage, world_state_handler::StorageAccount},
};
use tezos_data_encoding::{
    enc::BinWriter,
    nom::{NomReader, NomResult},
};
use tezos_evm_runtime::runtime::Runtime;
use tezosx_interfaces::RuntimeInterface;
use thiserror::Error;

pub struct EthereumRuntime;

#[derive(Debug, Error)]
pub enum EthereumRuntimeError {
    // Define specific errors as needed
    #[error("Unimplemented feature")]
    Unimplemented,
    #[error("Custom error: {0}")]
    Custom(String),
    #[error("Internal error: {0}")]
    InternalError(revm_etherlink::Error),
    #[error("Runtime error: {0}")]
    RuntimeError(tezos_smart_rollup_host::runtime::RuntimeError),
    #[error("Path error: {0}")]
    PathError(tezos_smart_rollup_host::path::PathError),
}

impl From<revm_etherlink::Error> for EthereumRuntimeError {
    fn from(err: revm_etherlink::Error) -> Self {
        EthereumRuntimeError::InternalError(err)
    }
}

impl From<tezos_smart_rollup_host::runtime::RuntimeError> for EthereumRuntimeError {
    fn from(err: tezos_smart_rollup_host::runtime::RuntimeError) -> Self {
        EthereumRuntimeError::RuntimeError(err)
    }
}

impl From<tezos_smart_rollup_host::path::PathError> for EthereumRuntimeError {
    fn from(err: tezos_smart_rollup_host::path::PathError) -> Self {
        EthereumRuntimeError::PathError(err)
    }
}

// Implemented because we can't implement it for alloy_primitives::Address directly.
pub struct Address(pub alloy_primitives::Address);

impl BinWriter for Address {
    fn bin_write(
        &self,
        output: &mut Vec<u8>,
    ) -> Result<(), tezos_data_encoding::enc::BinError> {
        output.extend_from_slice(&self.0 .0 .0);
        Ok(())
    }
}

impl NomReader<'_> for Address {
    fn nom_read(input: &[u8]) -> NomResult<'_, Address> {
        let (input, bytes) = nom::bytes::complete::take(20usize)(input)?;
        let mut addr = [0u8; 20];
        addr.copy_from_slice(bytes);
        Ok((input, Address(alloy_primitives::Address::from(addr))))
    }
}

impl From<alloy_primitives::Address> for Address {
    fn from(addr: alloy_primitives::Address) -> Self {
        Address(addr)
    }
}

impl Deref for Address {
    type Target = alloy_primitives::Address;

    fn deref(&self) -> &Self::Target {
        &self.0
    }
}

impl RuntimeInterface for EthereumRuntime {
    type AddressType<'a> = Address;
    type Error = EthereumRuntimeError;

    fn generate_alias(
        &self,
        host: &mut impl Runtime,
        native_address: &[u8],
    ) -> Result<Self::AddressType<'_>, Self::Error> {
        let bytes = match native_address.len() {
            20 => {
                let mut addr = [0u8; 20];
                addr.copy_from_slice(native_address);
                addr
            }
            0..20 => {
                let mut addr = [0u8; 20];
                addr[20 - native_address.len()..].copy_from_slice(native_address);
                addr
            }
            21.. => {
                let mut addr = [0u8; 20];
                addr.copy_from_slice(&native_address[native_address.len() - 20..]);
                addr
            }
        };
        let mut hasher = Keccak256::new();
        hasher.update(bytes);
        let hash = hasher.finalize();
        let alias = alloy_primitives::Address::from_slice(&hash[0..20]);
        // TODO: Launch a real EVM invocation to set up the contract properly.
        let mut account = StorageAccount::from_address(&alias)?;
        let mut info = account.info(host)?;
        let code_hash = B256::from_hex(
            "0xa85256e50449f7b9fe36c643b8948b3278486baf964070f84d5c3d51760d020d",
        )
        .map_err(|e| {
            EthereumRuntimeError::Custom(format!("Failed to compute code hash: {e}"))
        })?;
        info.code_hash = code_hash;
        account.set_info(host, info)?;
        CodeStorage::add(
            host,
            &Bytes::from_hex(ALWAYS_REVERT_SOL_CONTRACT).unwrap(),
            Some(code_hash),
        )
        .map_err(|e| {
            EthereumRuntimeError::Custom(format!("Failed to store code: {e}"))
        })?;
        Ok(Address(alias))
    }

    fn call(
        &self,
        host: &mut impl Runtime,
        _from: &Self::AddressType<'_>,
        to: &Self::AddressType<'_>,
        amount: primitive_types::U256,
        _data: &[u8],
    ) -> Result<Vec<u8>, Self::Error> {
        // TODO: Implement a real EVM call here.
        // For now it only implements a transfer of amount.
        let amount = u256_to_alloy(&amount);
        let mut to_account = StorageAccount::from_address(to)?;
        let mut to_info = to_account.info(host)?;
        to_info.balance = to_info.balance.checked_add(amount).ok_or_else(|| {
            EthereumRuntimeError::Custom("Balance overflow".to_string())
        })?;
        to_account.set_info(host, to_info)?;
        Ok(vec![])
    }
}
