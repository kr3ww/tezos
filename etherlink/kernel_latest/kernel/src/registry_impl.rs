use std::any::{Any, TypeId};
use std::cell::RefCell;
use std::collections::HashMap;

/// Type-erased container for sharing runtime-specific journal state across
/// runtime boundaries.
///
/// Each runtime can store at most one value per concrete type. Internally
/// values are keyed by [`TypeId`] and stored as `Box<dyn Any>`.
#[derive(Default)]
pub struct JournalBag {
    entries: HashMap<TypeId, Box<dyn Any>>,
}

impl JournalBag {
    /// Insert a value, replacing any previous value of the same type.
    pub fn put<T: tezosx_interfaces::Journal>(&mut self, value: T) {
        self.entries.insert(TypeId::of::<T>(), Box::new(value));
    }

    /// Remove and return the value of type `T`, if present.
    pub fn take<T: tezosx_interfaces::Journal>(&mut self) -> Option<T> {
        self.entries
            .remove(&TypeId::of::<T>())
            .and_then(|boxed| boxed.downcast::<T>().ok())
            .map(|b| *b)
    }
}

pub struct RegistryImpl {
    ethereum: tezosx_ethereum_runtime::EthereumRuntime,
    tezos: tezosx_tezos_runtime::TezosRuntime,
    journal_bag: RefCell<JournalBag>,
}

impl Default for RegistryImpl {
    fn default() -> Self {
        Self::new(U256::from(1337), ChainId::from([1, 3, 3, 7]))
    }
}

impl RegistryImpl {
    pub fn new(eth_chain_id: U256, tez_chain_id: ChainId) -> Self {
        Self {
            ethereum: EthereumRuntime::new(eth_chain_id),
            tezos: TezosRuntime::new(tez_chain_id),
            journal_bag: RefCell::new(JournalBag::default()),
        }
    }

    /// Take the destination runtime's journal from the bag, call the runtime,
    /// then store the (possibly updated) journal back.
    fn call_runtime<Host: Runtime, R: RuntimeInterface>(
        &self,
        runtime: &R,
        host: &mut Host,
        source_address: &[u8],
        destination_address: &[u8],
        amount: U256,
        data: &[u8],
        context: tezosx_interfaces::CrossRuntimeContext,
    ) -> Result<CrossCallResult, tezosx_interfaces::TezosXRuntimeError> {
        // Take the destination runtime's journal from the bag (present if caller is that runtime)
        let mut journal = self.journal_bag.borrow_mut().take();
        let result = runtime.call(
            self,
            host,
            source_address,
            destination_address,
            amount,
            data,
            context,
            &mut journal,
        );
        // Store the (possibly updated) journal back
        if let Some(j) = journal {
            self.journal_bag.borrow_mut().put(j);
        }
        result
    }
}

use primitive_types::U256;
use tezos_crypto_rs::hash::ChainId;
use tezos_evm_runtime::runtime::Runtime;
use tezosx_ethereum_runtime::EthereumRuntime;
use tezosx_interfaces::{CrossCallResult, Registry, RuntimeInterface};
use tezosx_tezos_runtime::TezosRuntime;

impl Registry for RegistryImpl {
    fn bridge<Host: Runtime, J: tezosx_interfaces::Journal>(
        &self,
        host: &mut Host,
        destination_runtime: tezosx_interfaces::RuntimeId,
        destination_address: &[u8],
        source_address: &[u8],
        amount: U256,
        data: &[u8],
        context: tezosx_interfaces::CrossRuntimeContext,
        journal: &mut J,
    ) -> Result<CrossCallResult, tezosx_interfaces::TezosXRuntimeError> {
        // Store the caller's journal in the bag before dispatching
        let caller_journal = std::mem::take(journal);
        self.journal_bag.borrow_mut().put(caller_journal);

        let result = match destination_runtime {
            tezosx_interfaces::RuntimeId::Tezos => self.call_runtime(
                &self.tezos,
                host,
                source_address,
                destination_address,
                amount,
                data,
                context,
            ),
            tezosx_interfaces::RuntimeId::Ethereum => self.call_runtime(
                &self.ethereum,
                host,
                source_address,
                destination_address,
                amount,
                data,
                context,
            ),
        };

        // Restore the caller's (possibly updated) journal from the bag
        if let Some(j) = self.journal_bag.borrow_mut().take::<J>() {
            *journal = j;
        }
        result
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
            tezosx_interfaces::RuntimeId::Tezos => {
                self.tezos.address_from_string(address_str)
            }
            tezosx_interfaces::RuntimeId::Ethereum => {
                self.ethereum.address_from_string(address_str)
            }
        }
    }

    fn serve<Host: Runtime>(
        &self,
        host: &mut Host,
        request: http::Request<Vec<u8>>,
    ) -> Result<http::Response<Vec<u8>>, tezosx_interfaces::TezosXRuntimeError> {
        match request.uri().host() {
            Some(h) if h == self.tezos.host() => self.tezos.serve(self, host, request),
            Some(h) if h == self.ethereum.host() => {
                self.ethereum.serve(self, host, request)
            }
            unknown => Ok(http::Response::builder()
                .status(http::StatusCode::NOT_FOUND)
                .body(
                    format!("No runtime handles host: {}", unknown.unwrap_or("(none)"))
                        .into_bytes(),
                )
                .unwrap()),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use tezos_evm_runtime::runtime::MockKernelHost;

    #[test]
    fn test_serve_unknown_host_returns_404() {
        let registry = RegistryImpl::default();
        let mut host = MockKernelHost::default();

        let request = http::Request::builder()
            .uri("http://unknown/some/path")
            .body(vec![])
            .unwrap();

        let response = registry.serve(&mut host, request).unwrap();
        assert_eq!(response.status(), http::StatusCode::NOT_FOUND);
        let body = String::from_utf8(response.into_body()).unwrap();
        assert!(body.contains("unknown"));
    }

    #[test]
    fn test_serve_no_host_returns_404() {
        let registry = RegistryImpl::default();
        let mut host = MockKernelHost::default();

        let request = http::Request::builder()
            .uri("/some/path")
            .body(vec![])
            .unwrap();

        let response = registry.serve(&mut host, request).unwrap();
        assert_eq!(response.status(), http::StatusCode::NOT_FOUND);
        let body = String::from_utf8(response.into_body()).unwrap();
        assert!(body.contains("(none)"));
    }
}
