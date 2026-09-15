// SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>
//
// SPDX-License-Identifier: MIT

//! [`RuntimeKeyspaces`]: the storage handle threaded through kernel execution.
//!
//! It borrows the host and holds the keyspaces the execution reads and
//! writes, and lends them out one at a time. [`RuntimeKeyspaces::init`]
//! builds it, and is the only keyspace load of a kernel invocation.

use thiserror::Error;

use tezos_smart_rollup_host::path::RefPath;
use tezos_smart_rollup_host::runtime::RuntimeError;
use tezos_smart_rollup_keyspace::{KeySpaceLoader, Name};

use crate::runtime::MockKernelHost;
use crate::safe_storage::KeySpaceHome;
use crate::snapshot::SnapshotError;

/// Name of the `/base` keyspace, holding kernel configuration and
/// node-interaction values that do not belong to any world state.
pub const BASE_KEYSPACE_NAME: Name = Name::from_static("/base");

/// Name of the `/evm/eth_accounts` keyspace, holding the EVM runtime's
/// account state.
pub const ETH_ACCOUNTS_KEYSPACE_NAME: Name = Name::from_static("/evm/eth_accounts");

/// Durable root of the `/evm/eth_accounts` keyspace.
///
/// A keyspace is transactional because the mirror covers it, which it only
/// does for a root the mirror was told to copy. This is that root, for the
/// callers that build the list. `eth_accounts_root_is_its_name` holds it to
/// [`ETH_ACCOUNTS_KEYSPACE_NAME`].
pub const ETH_ACCOUNTS_ROOT: RefPath = RefPath::assert_from(b"/evm/eth_accounts");

/// Storage handle threaded through kernel execution.
///
/// The host is borrowed for `'host`: its owner keeps it, and gets it back
/// once the handle is gone.
pub struct RuntimeKeyspaces<'host, Host, KeySpace> {
    host: &'host mut Host,
    keyspaces: Keyspaces<KeySpace>,
}

impl<'host, Host, KeySpace> RuntimeKeyspaces<'host, Host, KeySpace> {
    /// The `/evm/eth_accounts` keyspace.
    pub fn eth_accounts(&self) -> &KeySpace {
        &self.keyspaces.eth_accounts
    }

    /// The `/evm/eth_accounts` keyspace, for the writers.
    pub fn eth_accounts_mut(&mut self) -> &mut KeySpace {
        &mut self.keyspaces.eth_accounts
    }

    /// The host, for the durable accesses that have no keyspace yet.
    pub fn host(&self) -> &Host {
        &*self.host
    }

    /// The host, for the durable accesses that have no keyspace yet.
    pub fn host_mut(&mut self) -> &mut Host {
        &mut *self.host
    }

    /// Runs `body` over a handle whose host is what `wrap` makes of this one's.
    ///
    /// `wrap` sees the host alone, so what it wraps it in is the caller's
    /// business and not this module's. The wrapper lives for the call, and
    /// this handle is frozen until `body` returns.
    ///
    /// The keyspaces are lent, never loaded again: their names stay registered
    /// to this handle, and loading a name a handle already holds is refused.
    pub fn with_host<'a, Wrapped, T>(
        &'a mut self,
        wrap: impl FnOnce(&'a mut Host) -> Wrapped,
        body: impl FnOnce(&mut RuntimeKeyspaces<'_, Wrapped, &mut KeySpace>) -> T,
    ) -> T {
        let Self { host, keyspaces } = self;
        let mut wrapped = wrap(&mut **host);
        let mut lent = RuntimeKeyspaces {
            host: &mut wrapped,
            keyspaces: keyspaces.as_mut(),
        };
        body(&mut lent)
    }
}

/// A root [`RuntimeKeyspaces::revert_both`] could not revert.
#[derive(Debug, Error)]
pub enum RevertError {
    #[error("cannot revert the /tmp copy: {0:?}")]
    TmpCopy(RuntimeError),
    #[error("cannot revert the keyspace frames: {0}")]
    Frames(#[from] SnapshotError),
}

impl<'host, Host, KS> RuntimeKeyspaces<'host, Host, KS>
where
    Host: KeySpaceLoader<KeySpace = KS> + KeySpaceHome,
{
    /// Loads the keyspaces the execution reads and writes from `host`.
    ///
    /// Every keyspace here is under transaction, so `host` decides which
    /// transaction: loaded from a mirror, they live inside it and the
    /// mirror's promote and revert carry them; loaded from a bare host, they
    /// are the live state. A mirror must have been started before this runs,
    /// since a keyspace whose root it has not copied yet reads empty.
    ///
    /// `/base` is not among them and is not loaded here: what a run records
    /// there stands whether the block it was producing is kept or dropped, so
    /// it is loaded once from the bare host and passed alongside.
    pub fn init(host: &'host mut Host) -> Result<Self, SnapshotError> {
        let eth_accounts = host.keyspace_home(ETH_ACCOUNTS_KEYSPACE_NAME)?;
        let eth_accounts = host.load_or_create(eth_accounts)?;
        Ok(Self {
            host,
            keyspaces: Keyspaces { eth_accounts },
        })
    }
}

/// The keyspaces under transactional control. `/base` is not one of them.
///
/// A field of its own so that `self.host` and `self.keyspaces` can be
/// borrowed at the same time.
struct Keyspaces<KS> {
    eth_accounts: KS,
}

impl<KS> Keyspaces<KS> {
    /// Lends every keyspace at once, as a set.
    fn as_mut(&mut self) -> Keyspaces<&mut KS> {
        Keyspaces {
            eth_accounts: &mut self.eth_accounts,
        }
    }
}

/// A keyspace a [`MockKernelHost`] mints, for the tests.
pub type MockKeySpace = <MockKernelHost as KeySpaceLoader>::KeySpace;

/// The handle over a borrowed [`MockKernelHost`], for the tests.
pub type MockRuntimeKeyspaces<'host> =
    RuntimeKeyspaces<'host, MockKernelHost, MockKeySpace>;

#[cfg(test)]
mod tests {
    use super::*;
    use tezos_smart_rollup_host::path::Path;

    /// The root the mirror is told to copy and the name the keyspace is
    /// loaded under must be the same place, or the keyspace would read a
    /// subtree nobody filled.
    #[test]
    fn eth_accounts_root_is_its_name() {
        assert_eq!(
            ETH_ACCOUNTS_ROOT.as_bytes(),
            ETH_ACCOUNTS_KEYSPACE_NAME.as_ref().as_bytes()
        );
    }
}
