pub struct RegistryImpl {
    ethereum: tezosx_ethereum_runtime::EthereumRuntime,
    tezos: tezosx_tezos_runtime::TezosRuntime,
}

impl Default for RegistryImpl {
    fn default() -> Self {
        Self::new(U256::from(1337))
    }
}

impl RegistryImpl {
    pub fn new(eth_chain_id: U256) -> Self {
        Self {
            ethereum: EthereumRuntime::new(eth_chain_id),
            tezos: TezosRuntime {},
        }
    }
}

impl tezosx_interfaces::Registry2<tezosx_ethereum_runtime::EthereumRuntimeTry>
    for RegistryImpl
{
    #[allow(clippy::too_many_arguments)]
    fn bridge_try<Host: Runtime>(
        &self,
        host: &mut Host,
        destination_runtime: tezosx_interfaces::RuntimeId,
        destination_address: &[u8],
        source_address: &[u8],
        amount: U256,
        data: &[u8],
        context: tezosx_interfaces::CrossRuntimeContext,
        journal: revm_etherlink::journal::JournalInner,
    ) -> Result<
        (
            tezosx_interfaces::CrossCallResult,
            revm_etherlink::journal::JournalInner,
        ),
        tezosx_interfaces::TezosXRuntimeError,
    > {
        let res = self.bridge(
            host,
            destination_runtime,
            destination_address,
            source_address,
            amount,
            data,
            context,
        )?;
        Ok((res, journal))
    }
}

impl tezosx_interfaces::Registry2<tezosx_tezos_runtime::TezosRuntimeTry>
    for RegistryImpl
{
    #[allow(clippy::too_many_arguments)]
    fn bridge_try<Host: Runtime>(
        &self,
        host: &mut Host,
        destination_runtime: tezosx_interfaces::RuntimeId,
        destination_address: &[u8],
        source_address: &[u8],
        amount: U256,
        data: &[u8],
        context: tezosx_interfaces::CrossRuntimeContext,
        journal: (),
    ) -> Result<
        (tezosx_interfaces::CrossCallResult, ()),
        tezosx_interfaces::TezosXRuntimeError,
    > {
        let res = self.bridge(
            host,
            destination_runtime,
            destination_address,
            source_address,
            amount,
            data,
            context,
        )?;
        Ok((res, journal))
    }
}

use primitive_types::U256;
use tezos_evm_runtime::runtime::Runtime;
use tezosx_ethereum_runtime::EthereumRuntime;
use tezosx_interfaces::{CrossCallResult, Registry, RuntimeInterface};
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
        context: tezosx_interfaces::CrossRuntimeContext,
    ) -> Result<CrossCallResult, tezosx_interfaces::TezosXRuntimeError> {
        match destination_runtime {
            tezosx_interfaces::RuntimeId::Tezos => self.tezos.call(
                self,
                host,
                source_address,
                destination_address,
                amount,
                data,
                context,
            ),
            tezosx_interfaces::RuntimeId::Ethereum => self.ethereum.call(
                self,
                host,
                source_address,
                destination_address,
                amount,
                data,
                context,
            ),
        }
    }

    fn generate_alias<Host: Runtime>(
        &self,
        host: &mut Host,
        native_address: &[u8],
        runtime_id: tezosx_interfaces::RuntimeId,
        context: tezosx_interfaces::CrossRuntimeContext,
    ) -> Result<Vec<u8>, tezosx_interfaces::TezosXRuntimeError> {
        match runtime_id {
            tezosx_interfaces::RuntimeId::Tezos => {
                self.tezos
                    .generate_alias(self, host, native_address, context)
            }
            tezosx_interfaces::RuntimeId::Ethereum => {
                self.ethereum
                    .generate_alias(self, host, native_address, context)
            }
        }
    }

    fn address_from_string(
        &self,
        address_str: &str,
        runtime_id: tezosx_interfaces::RuntimeId,
    ) -> Result<Vec<u8>, tezosx_interfaces::TezosXRuntimeError> {
        match runtime_id {
            tezosx_interfaces::RuntimeId::Tezos => <TezosRuntime as RuntimeInterface<
                Self,
            >>::address_from_string(
                &self.tezos, address_str
            ),
            tezosx_interfaces::RuntimeId::Ethereum => {
                <EthereumRuntime as RuntimeInterface<Self>>::address_from_string(
                    &self.ethereum,
                    address_str,
                )
            }
        }
    }
}
