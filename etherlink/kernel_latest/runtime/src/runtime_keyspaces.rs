// SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>
//
// SPDX-License-Identifier: MIT

//! [`RuntimeKeyspaces`]: the storage handle threaded through kernel execution.
//!
//! It holds the host and the keyspaces the execution reads and writes, and
//! lends them out one at a time. [`RuntimeKeyspaces::init`] builds it, and is
//! the only keyspace load of a kernel invocation.

use std::borrow::{Borrow, BorrowMut};

use tezos_evm_logging::set_global_verbosity;
use tezos_smart_rollup_host::path::OwnedPath;
use tezos_smart_rollup_keyspace::{KeySpaceLoader, KeySpaceLoaderError, Name};

#[cfg(any(test, feature = "testing"))]
use crate::runtime::MockKernelHost;
use crate::runtime::{read_logs_verbosity, KernelHost};
use crate::safe_storage::SafeStorage;
use crate::snapshot::{SnapshotError, SnapshotOps, SnapshottedKeySpace};
#[cfg(any(test, feature = "testing"))]
use tezos_smart_rollup_mock::MockHost;

/// Name of the `/base` keyspace, holding kernel configuration and
/// node-interaction values that do not belong to any world state.
pub const BASE_KEYSPACE_NAME: Name = Name::from_static("/base");

/// Name of the `/tez/tez_accounts` keyspace, holding the account state of the
/// Michelson runtime.
pub const TEZ_ACCOUNTS_KEYSPACE_NAME: Name = Name::from_static("/tez/tez_accounts");

/// Storage handle threaded through kernel execution.
///
/// Every keyspace it holds has the same type: each one is transactional, and
/// one that is never protected simply never opens a transaction.
pub struct RuntimeKeyspaces<Host, KS> {
    host: Host,
    base: KS,
    tez_accounts: KS,
}

impl<Host, KS> RuntimeKeyspaces<Host, KS> {
    /// The `/base` keyspace.
    pub fn base(&self) -> &KS {
        &self.base
    }

    /// The `/base` keyspace, for the writers.
    pub fn base_mut(&mut self) -> &mut KS {
        &mut self.base
    }

    /// The `/tez/tez_accounts` keyspace.
    pub fn tez_accounts(&self) -> &KS {
        &self.tez_accounts
    }

    /// The `/tez/tez_accounts` keyspace, for the writers.
    pub fn tez_accounts_mut(&mut self) -> &mut KS {
        &mut self.tez_accounts
    }

    /// The host, for the durable accesses that have no keyspace yet.
    pub fn host(&self) -> &Host {
        &self.host
    }

    /// The host, for the durable accesses that have no keyspace yet.
    pub fn host_mut(&mut self) -> &mut Host {
        &mut self.host
    }

    /// Open the `/tez/tez_accounts` transaction for a fresh block.
    pub fn tez_accounts_start(&mut self) -> Result<(), SnapshotError>
    where
        Host: KeySpaceLoader,
        KS: SnapshotOps<KeySpace = Host::KeySpace>,
    {
        self.tez_accounts.start(&mut self.host)
    }

    /// Re-attach to the `/tez/tez_accounts` transaction a reboot interrupted.
    pub fn tez_accounts_resume(&mut self) -> Result<(), SnapshotError>
    where
        Host: KeySpaceLoader,
        KS: SnapshotOps<KeySpace = Host::KeySpace>,
    {
        self.tez_accounts.resume(&mut self.host)
    }

    /// Open a nested `/tez/tez_accounts` sub-transaction.
    pub fn tez_accounts_savepoint(&mut self) -> Result<(), SnapshotError>
    where
        Host: KeySpaceLoader,
        KS: SnapshotOps<KeySpace = Host::KeySpace>,
    {
        self.tez_accounts.savepoint(&mut self.host)
    }

    /// Wrap the host in the failsafe mirror shadowing `world_states`, and
    /// lend the same `/base` to the handle it returns.
    ///
    /// `world_states` must not overlap: no path may be a prefix of another.
    /// On a handle whose host is already a mirror, this stacks a second one.
    pub fn to_safe_host(
        &mut self,
        world_states: Vec<OwnedPath>,
    ) -> RuntimeKeyspaces<SafeStorage<&mut Host>, &mut KS> {
        RuntimeKeyspaces {
            host: SafeStorage {
                host: &mut self.host,
                world_states,
            },
            base: &mut self.base,
            tez_accounts: &mut self.tez_accounts,
        }
    }
}

/// A keyspace as the handle holds it.
pub type Keyspace<Host> = SnapshottedKeySpace<<Host as KeySpaceLoader>::KeySpace>;

impl<R, H> RuntimeKeyspaces<KernelHost<R, H>, Keyspace<KernelHost<R, H>>>
where
    KernelHost<R, H>: KeySpaceLoader,
    H: BorrowMut<R> + Borrow<R>,
{
    /// Build the kernel host over `host`, load the keyspaces the execution
    /// reads and writes, and apply the log verbosity `/base` records.
    ///
    /// The `Err` cannot fire: the `KernelHost` it builds starts from an empty
    /// registry, and the names loaded here do not overlap.
    pub fn init(host: H) -> Result<Self, KeySpaceLoaderError> {
        let mut host = KernelHost::init(host);
        let base = host.load_or_create(BASE_KEYSPACE_NAME)?;
        set_global_verbosity(read_logs_verbosity(&base));
        let tez_accounts = host.load_or_create(TEZ_ACCOUNTS_KEYSPACE_NAME)?;
        Ok(Self {
            host,
            base: SnapshottedKeySpace::new(base),
            tez_accounts: SnapshottedKeySpace::new(tez_accounts),
        })
    }
}

/// A keyspace a [`MockKernelHost`] mints, for the tests.
#[cfg(any(test, feature = "testing"))]
pub type MockKeySpace = Keyspace<MockKernelHost>;

/// The handle a [`MockKernelHost`] mints, for the tests.
#[cfg(any(test, feature = "testing"))]
pub type MockRuntimeKeyspaces = RuntimeKeyspaces<MockKernelHost, MockKeySpace>;

/// Handle over a fresh mock host, for the tests.
#[cfg(any(test, feature = "testing"))]
impl Default for MockRuntimeKeyspaces {
    fn default() -> Self {
        Self::init(MockHost::default()).expect("failed to init the runtime keyspaces")
    }
}
