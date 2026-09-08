// SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>
//
// SPDX-License-Identifier: MIT

//! [`RuntimeKeyspaces`]: the storage handle threaded through kernel execution.
//!
//! It holds the host and the keyspaces the execution reads and writes, and
//! lends them out one at a time. [`RuntimeKeyspaces::init`] builds it, and is
//! the only keyspace load of a kernel invocation.

use std::borrow::{Borrow, BorrowMut};

use tezos_smart_rollup_host::path::OwnedPath;
use tezos_smart_rollup_keyspace::{KeySpaceLoader, KeySpaceLoaderError, Name};
use tezos_smart_rollup_mock::MockHost;

use crate::runtime::{KernelHost, MockKernelHost};
use crate::safe_storage::SafeStorage;

/// Name of the `/evm/eth_accounts` keyspace, holding the EVM runtime's
/// account state.
pub const ETH_ACCOUNTS_KEYSPACE_NAME: Name = Name::from_static("/evm/eth_accounts");

/// Storage handle threaded through kernel execution.
pub struct RuntimeKeyspaces<Host, KS> {
    host: Host,
    keyspaces: Keyspaces<KS>,
}

impl<Host, KS> RuntimeKeyspaces<Host, KS> {
    /// The `/evm/eth_accounts` keyspace.
    pub fn eth_accounts(&self) -> &KS {
        &self.keyspaces.eth_accounts
    }

    /// The `/evm/eth_accounts` keyspace, for the writers.
    pub fn eth_accounts_mut(&mut self) -> &mut KS {
        &mut self.keyspaces.eth_accounts
    }

    /// The host, for the durable accesses that have no keyspace yet.
    pub fn host(&self) -> &Host {
        &self.host
    }

    /// The host, for the durable accesses that have no keyspace yet.
    pub fn host_mut(&mut self) -> &mut Host {
        &mut self.host
    }

    /// Wrap the host in the failsafe mirror.
    pub fn to_safe_host(
        &mut self,
        world_states: Vec<OwnedPath>,
    ) -> RuntimeKeyspaces<SafeStorage<&mut Host>, &mut KS> {
        RuntimeKeyspaces {
            host: SafeStorage {
                host: &mut self.host,
                world_states,
            },
            keyspaces: Keyspaces {
                eth_accounts: &mut self.keyspaces.eth_accounts,
            },
        }
    }
}

impl<R, H>
    RuntimeKeyspaces<KernelHost<R, H>, <KernelHost<R, H> as KeySpaceLoader>::KeySpace>
where
    KernelHost<R, H>: KeySpaceLoader,
    H: BorrowMut<R> + Borrow<R>,
{
    /// Build the kernel host over `host` and load `/evm/eth_accounts`.
    pub fn init(host: H) -> Result<Self, KeySpaceLoaderError> {
        let mut host = KernelHost::init(host);
        let eth_accounts = host.load_or_create(ETH_ACCOUNTS_KEYSPACE_NAME)?;
        Ok(Self {
            host,
            keyspaces: Keyspaces { eth_accounts },
        })
    }
}

/// A field of its own so that `self.host` and `self.keyspaces` can be
/// borrowed at the same time.
struct Keyspaces<KS> {
    eth_accounts: KS,
}

/// A keyspace a [`MockKernelHost`] mints, for the tests.
pub type MockKeySpace = <MockKernelHost as KeySpaceLoader>::KeySpace;

/// The handle a [`MockKernelHost`] mints, for the tests.
pub type MockRuntimeKeyspaces = RuntimeKeyspaces<MockKernelHost, MockKeySpace>;

/// Handle over a fresh mock host, for the tests.
impl Default for MockRuntimeKeyspaces {
    fn default() -> Self {
        Self::init(MockHost::default()).expect("failed to init the runtime keyspaces")
    }
}
