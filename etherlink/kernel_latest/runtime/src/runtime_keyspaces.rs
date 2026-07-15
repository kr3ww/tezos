// SPDX-FileCopyrightText: 2026 Functori <contact@functori.com>
//
// SPDX-License-Identifier: MIT

//! [`RuntimeKeyspaces`]: the storage handle threaded through block execution
//! once the runtimes' [`SafeStorage`] is created.
//!
//! It wraps that `SafeStorage` and forwards [`StorageV1`] to it, so the roots
//! still on the `/tmp` working-copy scheme (`/evm/eth_accounts`, the Michelson
//! roots) keep their block-level rollback. It also holds the
//! [`/evm/world_state`](EVM_WORLD_STATE_NAME) keyspace handle, loaded **once**
//! in [`RuntimeKeyspaces::new`] from the *raw* host ([`SafeStorage::host`]) —
//! i.e. against the real durable tree, never through the `/tmp` redirection.
//! Block code addresses the EVM world state through
//! [`Self::evm_world_state`](RuntimeKeyspaces::evm_world_state). Anything else
//! that needs to load a keyspace (the `Snapshot` backups) does so through
//! `self.safe.host` directly.
//!
//! It does not itself implement [`KeySpaceLoader`]: loading only happens in
//! `new`. The orchestration layer that also needs [`WithGas`]/[`IsEvmNode`]
//! keeps reaching them through [`RuntimeKeyspaces::safe`] (the `SafeStorage`
//! already implements them), and `WasmHost`/reveal through `self.safe.host`.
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
use tezos_smart_rollup_keyspace::{KeySpaceLoader, KeySpaceLoaderError, Name};

/// Keyspace [`Name`] of the EVM world-state root.
///
/// Must stay byte-equal to
/// [`ETHERLINK_SAFE_STORAGE_ROOT_PATH`](crate::safe_storage::ETHERLINK_SAFE_STORAGE_ROOT_PATH)
/// (guarded by a test below), so KeySpace reads/writes land at the historical
/// durable path.
pub const EVM_WORLD_STATE_NAME: Name = Name::from_static("/evm/world_state");

/// The storage handle threaded through block execution. See the module
/// documentation.
pub struct RuntimeKeyspaces<'a, Host: StorageV1 + KeySpaceLoader> {
    /// The wrapped runtimes' `SafeStorage`. Reached directly for the
    /// capabilities `RuntimeKeyspaces` does not forward (`WithGas`,
    /// `IsEvmNode`) and for the raw host (`self.safe.host`, `WasmHost`/reveal).
    pub safe: SafeStorage<&'a mut Host>,
    /// The `/evm/world_state` keyspace, loaded once from the raw host in
    /// [`Self::new`] and held for the whole block. Block code addresses the EVM
    /// world state through this handle rather than the `/tmp` working copy.
    pub evm_world_state: Host::KeySpace,
}

impl<'a, Host: StorageV1 + KeySpaceLoader> RuntimeKeyspaces<'a, Host> {
    /// Wrap the runtimes' `SafeStorage` and load the `/evm/world_state`
    /// keyspace once, from the raw host (bypassing the `/tmp` redirection).
    ///
    /// Loading cannot fail in correct operation: `/evm/world_state` is loaded
    /// before any other handle to it is taken and does not overlap another
    /// live keyspace. An error is a programming error, not a runtime condition.
    pub fn new(safe: SafeStorage<&'a mut Host>) -> Result<Self, KeySpaceLoaderError> {
        let evm_world_state = safe.host.load_or_create(EVM_WORLD_STATE_NAME)?;
        Ok(Self {
            safe,
            evm_world_state,
        })
    }
}

impl<'a, Host: StorageV1 + KeySpaceLoader> StorageV1 for RuntimeKeyspaces<'a, Host> {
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
    use crate::safe_storage::{safe_path, ETHERLINK_SAFE_STORAGE_ROOT_PATH};
    use tezos_smart_rollup_host::path::RefPath;
    use tezos_smart_rollup_keyspace::{Key, KeySpace};

    fn runtime_keyspaces(
        host: &mut MockKernelHost,
    ) -> RuntimeKeyspaces<'_, MockKernelHost> {
        RuntimeKeyspaces::new(SafeStorage {
            host,
            world_states: vec![],
        })
        .unwrap()
    }

    #[test]
    fn name_matches_safe_storage_root_path() {
        // KeySpace resolves name + key by path concatenation, so the held
        // handle's writes must land at the historical absolute path.
        assert_eq!(
            EVM_WORLD_STATE_NAME.as_ref().as_bytes(),
            ETHERLINK_SAFE_STORAGE_ROOT_PATH.as_bytes()
        );
    }

    #[test]
    fn storage_v1_is_forwarded_through_safe_storage_to_tmp() {
        let mut host = MockKernelHost::default();
        let mut rk = runtime_keyspaces(&mut host);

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
    fn world_state_handle_targets_the_live_path_not_tmp() {
        let mut host = MockKernelHost::default();
        let mut rk = runtime_keyspaces(&mut host);

        // The held `/evm/world_state` handle writes to the live durable tree,
        // bypassing the `/tmp` redirection the `StorageV1` path would apply.
        rk.evm_world_state
            .set(&Key::from_static(b"/k"), b"v")
            .unwrap();
        assert_eq!(
            rk.safe
                .host
                .store_read_all(&RefPath::assert_from(b"/evm/world_state/k"))
                .unwrap(),
            b"v"
        );
        // Nothing lands under `/tmp` for it.
        assert!(rk
            .safe
            .host
            .store_has(&RefPath::assert_from(b"/tmp/evm/world_state/k"))
            .unwrap()
            .is_none());
    }
}
