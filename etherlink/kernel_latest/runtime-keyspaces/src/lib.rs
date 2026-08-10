// SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>
//
// SPDX-License-Identifier: MIT

//! [`RuntimeKeyspaces`]: the storage handle threaded through kernel execution.
//!
//! It holds the host and the keyspaces the execution reads and writes, and
//! lends them out one at a time.
//!
//! It lives in its own leaf crate so the crates that only need to *name* the
//! handle — `tezosx-interfaces` above all, which puts it in the `Registry` /
//! `RuntimeInterface` signatures — can depend on it without pulling in
//! `KernelHost` and the mock host it drags along.
//!
//! The handle is all that lives here. Anything that wraps the host in
//! something concrete — the `SafeStorage` failsafe mirror, the `Snapshot`
//! replacing it — stays in `tezos-evm-runtime` next to `KernelHost`, and
//! reaches the two halves through [`RuntimeKeyspaces::map_host`]. Keeping
//! those out means this crate does not churn when they do.

use tezos_evm_logging::{set_global_verbosity, Level};
use tezos_smart_rollup_keyspace::{
    Key, KeySpace, KeySpaceLoader, KeySpaceLoaderError, Name,
};

/// Name of the `/base` keyspace, holding kernel configuration and
/// node-interaction values that do not belong to any world state.
pub const BASE_KEYSPACE_NAME: Name = Name::from_static("/base");

// Set by the node, contains the verbosity for the logs. Key inside the `/base`
// keyspace, resolving to `/base/logging_verbosity`.
const VERBOSITY_KEY: Key = Key::from_static(b"/logging_verbosity");

pub fn read_logs_verbosity(base: &impl KeySpace) -> Level {
    match base.get_prefix_exact::<1>(&VERBOSITY_KEY) {
        Some([value]) => Level::try_from(value).unwrap_or(Level::default()),
        None => Level::default(),
    }
}

/// Storage handle threaded through kernel execution.
pub struct RuntimeKeyspaces<Host, KS> {
    host: Host,
    base: KS,
}

impl<Host, KS> RuntimeKeyspaces<Host, KS> {
    /// The `/base` keyspace.
    ///
    /// Beware under a host wrapper that shadows durable paths: [`map_host`]
    /// rewraps the host half only, so the same logical `/base/x` can resolve
    /// to a shadowed path through [`host`] and to `/base/x` through here.
    ///
    /// [`map_host`]: RuntimeKeyspaces::map_host
    /// [`host`]: RuntimeKeyspaces::host
    pub fn base(&self) -> &KS {
        &self.base
    }

    /// The `/base` keyspace, for the writers.
    ///
    /// Writes here are never shadowed by a host wrapper: see
    /// [`RuntimeKeyspaces::base`] and [`RuntimeKeyspaces::map_host`].
    pub fn base_mut(&mut self) -> &mut KS {
        &mut self.base
    }

    /// The host, for the durable accesses that have no keyspace yet.
    pub fn host(&self) -> &Host {
        &self.host
    }

    /// The host, for the durable accesses that have no keyspace yet.
    pub fn host_mut(&mut self) -> &mut Host {
        &mut self.host
    }

    /// Rewrap the host through `f`, and lend the same `/base` to the handle it
    /// returns.
    ///
    /// This is the only way to build a handle over a wrapped host, and the
    /// seam that keeps the wrappers themselves — `SafeStorage` and the
    /// `Snapshot` replacing it, both in `tezos-evm-runtime` — out of this
    /// crate.
    ///
    /// `f` gets the host half alone. `/base` is passed through untouched, so a
    /// wrapper that shadows durable paths does not shadow what is written
    /// through [`RuntimeKeyspaces::base_mut`], and unwinding the wrapper
    /// leaves those writes in place.
    pub fn map_host<'a, NewHost, F>(
        &'a mut self,
        f: F,
    ) -> RuntimeKeyspaces<NewHost, &'a mut KS>
    where
        F: FnOnce(&'a mut Host) -> NewHost,
    {
        RuntimeKeyspaces {
            host: f(&mut self.host),
            base: &mut self.base,
        }
    }
}

impl<L: KeySpaceLoader> RuntimeKeyspaces<L, L::KeySpace> {
    /// Load the `/base` keyspace out of `host` and apply the log verbosity it
    /// records.
    ///
    /// Callers that also need to build the kernel host go through
    /// `tezos_evm_runtime::runtime_keyspaces::init`, which wraps this.
    pub fn load(mut host: L) -> Result<Self, KeySpaceLoaderError> {
        let base = host.load_or_create(BASE_KEYSPACE_NAME)?;
        set_global_verbosity(read_logs_verbosity(&base));
        Ok(Self { host, base })
    }
}

/// Handle over a freshly built loader, for the tests.
///
/// The `Err` cannot fire: a loader that is `Default` starts from an empty
/// registry, so this first load has no name to collide with.
impl<L: KeySpaceLoader + Default> Default for RuntimeKeyspaces<L, L::KeySpace> {
    fn default() -> Self {
        Self::load(L::default()).expect("failed to init the runtime keyspaces")
    }
}
