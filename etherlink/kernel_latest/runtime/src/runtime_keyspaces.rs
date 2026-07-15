// SPDX-FileCopyrightText: 2026 Functori <contact@functori.com>
//
// SPDX-License-Identifier: MIT

//! [`RuntimeKeyspaces`]: the storage handle threaded through block execution
//! once the runtimes' [`SafeStorage`] is created.
//!
//! It wraps that `SafeStorage` and forwards [`StorageV1`] to it, so the roots
//! still on the `/tmp` working-copy scheme (`/evm/eth_accounts`, the Michelson
//! roots) keep their block-level rollback. It does not implement
//! [`KeySpaceLoader`]: the (upcoming) `/evm/world_state` handle is loaded
//! **once**, inside [`RuntimeKeyspaces::new`], from the *raw* host
//! ([`SafeStorage::host`]) — i.e. against the real durable tree, never through
//! the `/tmp` redirection. Anything else that needs to load a keyspace (the
//! `Snapshot` backups) does so through `self.safe.host` directly.
//!
//! The orchestration layer that also needs [`WithGas`]/[`IsEvmNode`] keeps
//! reaching them through [`RuntimeKeyspaces::safe`] (the `SafeStorage` already
//! implements them), and `WasmHost`/reveal through `self.safe.host`.
//!
//! This first step wraps nothing but the `SafeStorage`, so `safe_host` can be
//! replaced by `RuntimeKeyspaces` along the world-state cone with no
//! behavioural change. A follow-up adds the held `/evm/world_state` keyspace
//! handle and flips the world-state accessors onto it.
//!
//! [`SafeStorage`]: crate::safe_storage::SafeStorage
//! [`KeySpaceLoader`]: tezos_smart_rollup_keyspace::KeySpaceLoader
//! [`WithGas`]: crate::extensions::WithGas
//! [`IsEvmNode`]: crate::runtime::IsEvmNode

use crate::safe_storage::SafeStorage;
use tezos_smart_rollup_core::STORE_HASH_SIZE;
use tezos_smart_rollup_host::path::Path;
use tezos_smart_rollup_host::runtime::{RuntimeError, ValueType};
use tezos_smart_rollup_host::storage::StorageV1;

/// The storage handle threaded through block execution. See the module
/// documentation.
pub struct RuntimeKeyspaces<Runtime> {
    /// The wrapped runtimes' `SafeStorage`. Reached directly for the
    /// capabilities `RuntimeKeyspaces` does not forward (`WithGas`,
    /// `IsEvmNode`) and for the raw host (`self.safe.host`, `WasmHost`/reveal
    /// and keyspace loading).
    pub safe: SafeStorage<Runtime>,
}

impl<'a, Host: StorageV1> RuntimeKeyspaces<&'a mut Host> {
    /// Wrap the runtimes' `SafeStorage`.
    pub fn new(safe: SafeStorage<&'a mut Host>) -> Self {
        Self { safe }
    }
}

impl<Host: StorageV1> StorageV1 for RuntimeKeyspaces<&mut Host> {
    #[inline(always)]
    fn store_has<T: Path>(&self, path: &T) -> Result<Option<ValueType>, RuntimeError> {
        self.safe.store_has(path)
    }

    #[inline(always)]
    fn store_read<T: Path>(
        &self,
        path: &T,
        from_offset: usize,
        max_bytes: usize,
    ) -> Result<Vec<u8>, RuntimeError> {
        self.safe.store_read(path, from_offset, max_bytes)
    }

    #[inline(always)]
    fn store_read_slice<T: Path>(
        &self,
        path: &T,
        from_offset: usize,
        buffer: &mut [u8],
    ) -> Result<usize, RuntimeError> {
        self.safe.store_read_slice(path, from_offset, buffer)
    }

    #[inline(always)]
    fn store_read_all(&self, path: &impl Path) -> Result<Vec<u8>, RuntimeError> {
        self.safe.store_read_all(path)
    }

    #[inline(always)]
    fn store_write<T: Path>(
        &mut self,
        path: &T,
        src: &[u8],
        at_offset: usize,
    ) -> Result<(), RuntimeError> {
        self.safe.store_write(path, src, at_offset)
    }

    #[inline(always)]
    fn store_write_all<T: Path>(
        &mut self,
        path: &T,
        src: &[u8],
    ) -> Result<(), RuntimeError> {
        self.safe.store_write_all(path, src)
    }

    #[inline(always)]
    fn store_delete<T: Path>(&mut self, path: &T) -> Result<(), RuntimeError> {
        self.safe.store_delete(path)
    }

    #[inline(always)]
    fn store_delete_value<T: Path>(&mut self, path: &T) -> Result<(), RuntimeError> {
        self.safe.store_delete_value(path)
    }

    #[inline(always)]
    fn store_count_subkeys<T: Path>(&self, prefix: &T) -> Result<u64, RuntimeError> {
        self.safe.store_count_subkeys(prefix)
    }

    #[inline(always)]
    fn store_move(
        &mut self,
        from_path: &impl Path,
        to_path: &impl Path,
    ) -> Result<(), RuntimeError> {
        self.safe.store_move(from_path, to_path)
    }

    #[inline(always)]
    fn store_copy(
        &mut self,
        from_path: &impl Path,
        to_path: &impl Path,
    ) -> Result<(), RuntimeError> {
        self.safe.store_copy(from_path, to_path)
    }

    #[inline(always)]
    fn store_value_size(&self, path: &impl Path) -> Result<usize, RuntimeError> {
        self.safe.store_value_size(path)
    }

    #[inline(always)]
    fn store_get_hash(
        &self,
        path: &impl Path,
    ) -> Result<[u8; STORE_HASH_SIZE], RuntimeError> {
        self.safe.store_get_hash(path)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::runtime::MockKernelHost;
    use crate::safe_storage::safe_path;
    use tezos_smart_rollup_host::path::RefPath;
    use tezos_smart_rollup_keyspace::{Key, KeySpace, KeySpaceLoader};

    #[test]
    fn storage_v1_is_forwarded_through_safe_storage_to_tmp() {
        let mut host = MockKernelHost::default();
        let mut rk = RuntimeKeyspaces::new(SafeStorage {
            host: &mut host,
            world_states: vec![],
        });

        // A `StorageV1` write through `rk` is redirected to `/tmp` by the
        // wrapped `SafeStorage`, exactly like a write through `safe_host`.
        let path = RefPath::assert_from(b"/some/path");
        rk.store_write_all(&path, b"v").unwrap();
        assert_eq!(rk.store_read_all(&path).unwrap(), b"v");
        // The bytes land under `/tmp`, not at the real path.
        assert_eq!(
            rk.safe
                .host
                .store_read_all(&safe_path(&path).unwrap())
                .unwrap(),
            b"v"
        );
        assert!(rk.safe.host.store_has(&path).unwrap().is_none());
    }

    #[test]
    fn keyspaces_are_loaded_from_the_raw_host_not_tmp() {
        let mut host = MockKernelHost::default();
        let rk = RuntimeKeyspaces::new(SafeStorage {
            host: &mut host,
            world_states: vec![],
        });

        // The raw host inside the `SafeStorage` is what loads keyspaces (this is
        // what `new` will use for the world-state handle): the write lands on
        // the live durable tree, bypassing the `/tmp` redirection.
        let mut ks = rk
            .safe
            .host
            .load_or_create("/evm/world_state".parse().unwrap())
            .unwrap();
        ks.set(&Key::from_static(b"/k"), b"v").unwrap();
        drop(ks);
        assert_eq!(
            rk.safe
                .host
                .store_read_all(&RefPath::assert_from(b"/evm/world_state/k"))
                .unwrap(),
            b"v"
        );
    }
}
