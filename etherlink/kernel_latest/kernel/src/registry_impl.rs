pub struct RegistryImpl {
    ethereum: tezosx_ethereum_runtime::EthereumRuntime,
    tezos: tezosx_tezos_runtime::TezosRuntime,
}

impl RegistryImpl {
    pub fn new() -> Self {
        Self {
            ethereum: EthereumRuntime {},
            tezos: TezosRuntime {},
        }
    }
}

use primitive_types::U256;
use tezos_evm_runtime::runtime::Runtime;
use tezosx_ethereum_runtime::EthereumRuntime;
use tezosx_interfaces::{Registry, RuntimeInterface};
use tezosx_tezos_runtime::TezosRuntime;
impl Registry for RegistryImpl {
    fn bridge<Host: Runtime>(
        &self,
        host: &mut Host,
        destination_runtime: tezosx_interfaces::RuntimeId,
        destination_address: &[u8],
        source_address: &[u8],
        amount: U256,
        data: &[u8],
    ) -> Result<Vec<u8>, tezosx_interfaces::TezosXRuntimeError> {
        match destination_runtime {
            tezosx_interfaces::RuntimeId::Tezos => self.tezos.call(
                self,
                host,
                source_address,
                destination_address,
                amount,
                data,
            ),
            tezosx_interfaces::RuntimeId::Ethereum => self.ethereum.call(
                self,
                host,
                source_address,
                destination_address,
                amount,
                data,
            ),
        }
    }

    fn generate_alias<Host: Runtime>(
        &self,
        host: &mut Host,
        native_address: &[u8],
        runtime_id: tezosx_interfaces::RuntimeId,
    ) -> Result<Vec<u8>, tezosx_interfaces::TezosXRuntimeError> {
        match runtime_id {
            tezosx_interfaces::RuntimeId::Tezos => {
                self.ethereum.generate_alias(self, host, native_address)
            }
            tezosx_interfaces::RuntimeId::Ethereum => {
                self.ethereum.generate_alias(self, host, native_address)
            }
        }
    }

    fn address_from_string(
        &self,
        address_str: &str,
        runtime_id: tezosx_interfaces::RuntimeId,
    ) -> Result<Vec<u8>, tezosx_interfaces::TezosXRuntimeError> {
        todo!()
    }

    #[cfg(feature = "testing")]
    fn string_from_address(
        &self,
        address: &[u8],
        runtime_id: tezosx_interfaces::RuntimeId,
    ) -> Result<String, tezosx_interfaces::TezosXRuntimeError> {
        todo!()
    }

    #[cfg(feature = "testing")]
    fn get_balance<Host: Runtime>(
        &self,
        host: &mut Host,
        address: &[u8],
        runtime_id: tezosx_interfaces::RuntimeId,
    ) -> Result<U256, tezosx_interfaces::TezosXRuntimeError> {
        todo!()
    }
}
