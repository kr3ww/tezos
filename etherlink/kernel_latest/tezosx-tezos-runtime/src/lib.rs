use primitive_types::U256;
use tezos_crypto_rs::{
    blake2b,
    hash::{ContractKt1Hash, HashTrait},
};
use tezos_evm_runtime::runtime::Runtime;
use tezos_protocol::contract::Contract;
use tezos_smart_rollup::types::PublicKeyHash;
use tezos_smart_rollup_host::{path::PathError, runtime::RuntimeError};
use thiserror::Error;

use crate::account::{get_tezos_account_info_or_init, set_tezos_account_info};

pub struct TezosRuntime;

#[derive(Debug, Error)]
pub enum TezosRuntimeError {
    // Define specific errors as needed
    #[error("Unimplemented feature")]
    Unimplemented,
    #[error("Conversion error: {0}")]
    ConversionError(String),
    #[error("Custom error: {0}")]
    Custom(String),
    #[error("Path error: {0}")]
    Path(PathError),
    #[error("Runtime error: {0}")]
    Runtime(RuntimeError),
}

impl From<PathError> for TezosRuntimeError {
    fn from(err: PathError) -> Self {
        TezosRuntimeError::Path(err)
    }
}

impl From<RuntimeError> for TezosRuntimeError {
    fn from(err: RuntimeError) -> Self {
        TezosRuntimeError::Runtime(err)
    }
}

pub mod account;
pub mod context;

impl tezosx_interfaces::RuntimeInterface for TezosRuntime {
    type AddressType<'a> = Contract;
    type Error = TezosRuntimeError;

    fn generate_alias(
        &self,
        _host: &mut impl Runtime,
        native_address: &[u8],
    ) -> Result<Self::AddressType<'_>, Self::Error> {
        let bytes = match native_address.len() {
            22 => {
                let mut addr = [0u8; 22];
                addr.copy_from_slice(native_address);
                addr
            }
            0..22 => {
                let mut addr = [0u8; 22];
                addr[22 - native_address.len()..].copy_from_slice(native_address);
                addr
            }
            23.. => {
                let mut addr = [0u8; 22];
                addr.copy_from_slice(&native_address[native_address.len() - 22..]);
                addr
            }
        };
        let digest = blake2b::digest(&bytes, ContractKt1Hash::hash_size()).unwrap();
        // TODO: Add code in this contract.
        Ok(Contract::Originated(
            HashTrait::try_from_bytes(digest.as_slice())
                .map_err(|e| TezosRuntimeError::ConversionError(e.to_string()))?,
        ))
    }

    // For now only implement transfers with implicit accounts.
    fn call(
        &self,
        host: &mut impl Runtime,
        _from: &Self::AddressType<'_>,
        to: &Self::AddressType<'_>,
        amount: U256,
        _data: &[u8],
    ) -> Result<Vec<u8>, Self::Error> {
        let to = match to {
            Contract::Implicit(pkh) => pkh,
            Contract::Originated(_) => return Err(TezosRuntimeError::Unimplemented),
        };
        let mut account = account::get_tezos_account_info_or_init(host, to)?;
        account.balance = account.balance.checked_add(amount).ok_or_else(|| {
            TezosRuntimeError::ConversionError("Balance overflow".to_string())
        })?;
        account::set_tezos_account_info(host, to, account)?;
        Ok(vec![])
    }
}

impl TezosRuntime {
    pub fn add_balance(
        host: &mut impl Runtime,
        pub_key_hash: &PublicKeyHash,
        amount: U256,
    ) -> Result<(), TezosRuntimeError> {
        let mut info = get_tezos_account_info_or_init(host, pub_key_hash)?;
        info.balance = info
            .balance
            .checked_add(amount)
            .ok_or(TezosRuntimeError::Custom("Balance overflow".to_string()))?;
        set_tezos_account_info(host, pub_key_hash, info)
    }
}
