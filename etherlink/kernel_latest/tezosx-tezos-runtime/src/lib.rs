use tezos_crypto_rs::{
    blake2b,
    hash::{ContractKt1Hash, HashTrait},
};
use tezos_evm_runtime::runtime::Runtime;
use tezos_protocol::contract::Contract;
use thiserror::Error;

pub struct TezosRuntime;

#[derive(Debug, Error)]
pub enum TezosRuntimeError {
    // Define specific errors as needed
    #[error("Unimplemented feature")]
    Unimplemented,
    #[error("Conversion error: {0}")]
    ConversionError(String),
}

impl tezosx_interfaces::RuntimeInterface for TezosRuntime {
    type AddressType = Contract;
    type Error = TezosRuntimeError;

    fn generate_alias(
        &self,
        _host: &mut impl Runtime,
        native_address: &[u8],
    ) -> Result<Self::AddressType, Self::Error> {
        let bytes = match native_address.len() {
            22 => {
                let mut addr = [0u8; 22];
                addr.copy_from_slice(native_address);
                addr
            }
            0..22 => {
                let mut addr = [0u8; 22];
                addr[20 - native_address.len()..].copy_from_slice(native_address);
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

    fn call(
        &self,
        _to: &Self::AddressType,
        _data: &[u8],
    ) -> Result<Vec<u8>, Self::Error> {
        // Placeholder implementation
        Err(TezosRuntimeError::Unimplemented)
    }
}
