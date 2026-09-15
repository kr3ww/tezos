// SPDX-FileCopyrightText: 2023 Nomadic Labs <contact@nomadic-labs.com>
// SPDX-FileCopyrightText: 2023 Functori <contact@functori.com>
// SPDX-FileCopyrightText: 2023 Trilitech <contact@trili.tech>
// SPDX-FileCopyrightText: 2023 Marigold <contact@marigold.dev>
//
// SPDX-License-Identifier: MIT

use crate::extensions::WithGas;
use tezos_smart_rollup_host::input::Message;
use tezos_smart_rollup_host::storage::StorageV1;
use tezos_smart_rollup_host::wasm::WasmHost;
use tezos_smart_rollup_host::{
    path::{concat, OwnedPath, Path, RefPath},
    runtime::{RuntimeError, ValueType},
};
use tezos_smart_rollup_keyspace::{KeySpaceLoader, KeySpaceLoaderError, Name, NameError};

pub const TMP_PATH: RefPath = RefPath::assert_from(b"/tmp");

/// [`TMP_PATH`], spelled for the name builder. `safe_name_is_safe_path` holds
/// the two together.
const TMP_NAME_PREFIX: &str = "/tmp";
pub const TRACE_PATH: RefPath = RefPath::assert_from(b"/base/trace");
pub const HTTP_TRACE_PATH: RefPath = RefPath::assert_from(b"/base/__http_trace");
pub const ETHERLINK_SAFE_STORAGE_ROOT_PATH: RefPath =
    RefPath::assert_from(b"/evm/world_state");

pub fn safe_path<T: Path>(path: &T) -> Result<OwnedPath, RuntimeError> {
    concat(&TMP_PATH, path).map_err(|_| RuntimeError::PathNotFound)
}

/// `name`, moved one mirror deep.
fn safe_name(name: &Name) -> Result<Name, NameError> {
    Name::try_from(format!("{TMP_NAME_PREFIX}{name}"))
}

/// Where a keyspace loaded from this host ends up.
///
/// A keyspace does not reach durable storage through the host it was loaded
/// from: it takes a storage handle of its own and prefixes every key with its
/// own name, so [`safe_path`] never sees its accesses. The name is the only
/// place left to say where it lives, which makes it the caller's business
/// rather than the loader's: ask for the name here, then load under it.
///
/// A bare host answers with the name it was given. Each mirror wrapping it
/// answers one `/tmp` deeper, so a keyspace opened through a mirror sits
/// inside it, at the depth the wrapped paths already sit at, and the nesting
/// composes without anyone counting the layers.
///
/// Each of those layers spends `/tmp` out of the name budget, which is what
/// can fail: a name close to the budget is refused here rather than silently
/// landing outside the mirror.
pub trait KeySpaceHome {
    /// The name to load `name` under, for this host.
    fn keyspace_home(&self, name: Name) -> Result<Name, NameError>;
}

/// One mirror deeper than the host underneath.
impl<Host: KeySpaceHome> KeySpaceHome for SafeStorage<&mut Host> {
    fn keyspace_home(&self, name: Name) -> Result<Name, NameError> {
        safe_name(&self.host.keyspace_home(name)?)
    }
}

pub struct SafeStorage<Runtime> {
    pub host: Runtime,
    /// Invariant: paths must not overlap (no path is a prefix of another)
    pub world_states: Vec<OwnedPath>,
}

impl<Host: StorageV1> StorageV1 for SafeStorage<&mut Host> {
    #[inline(always)]
    fn store_has<T: Path>(&self, path: &T) -> Result<Option<ValueType>, RuntimeError> {
        let path = safe_path(path)?;
        self.host.store_has(&path)
    }

    #[inline(always)]
    fn store_read<T: Path>(
        &self,
        path: &T,
        from_offset: usize,
        max_bytes: usize,
    ) -> Result<Vec<u8>, RuntimeError> {
        let path = safe_path(path)?;
        self.host.store_read(&path, from_offset, max_bytes)
    }

    #[inline(always)]
    fn store_read_slice<T: Path>(
        &self,
        path: &T,
        from_offset: usize,
        buffer: &mut [u8],
    ) -> Result<usize, RuntimeError> {
        let path = safe_path(path)?;
        self.host.store_read_slice(&path, from_offset, buffer)
    }

    #[inline(always)]
    fn store_read_all(&self, path: &impl Path) -> Result<Vec<u8>, RuntimeError> {
        let path = safe_path(path)?;
        self.host.store_read_all(&path)
    }

    #[inline(always)]
    fn store_write<T: Path>(
        &mut self,
        path: &T,
        src: &[u8],
        at_offset: usize,
    ) -> Result<(), RuntimeError> {
        let path = safe_path(path)?;
        self.host.store_write(&path, src, at_offset)
    }

    #[inline(always)]
    fn store_write_all<T: Path>(
        &mut self,
        path: &T,
        src: &[u8],
    ) -> Result<(), RuntimeError> {
        let path = safe_path(path)?;
        self.host.store_write_all(&path, src)
    }

    #[inline(always)]
    fn store_delete<T: Path>(&mut self, path: &T) -> Result<(), RuntimeError> {
        let path = safe_path(path)?;
        self.host.store_delete(&path)
    }

    #[inline(always)]
    fn store_delete_value<T: Path>(&mut self, path: &T) -> Result<(), RuntimeError> {
        let path = safe_path(path)?;
        self.host.store_delete_value(&path)
    }

    #[inline(always)]
    fn store_count_subkeys<T: Path>(&self, prefix: &T) -> Result<u64, RuntimeError> {
        let prefix = safe_path(prefix)?;
        self.host.store_count_subkeys(&prefix)
    }

    #[inline(always)]
    fn store_move(
        &mut self,
        from_path: &impl Path,
        to_path: &impl Path,
    ) -> Result<(), RuntimeError> {
        let from_path = safe_path(from_path)?;
        let to_path = safe_path(to_path)?;
        self.host.store_move(&from_path, &to_path)
    }

    #[inline(always)]
    fn store_copy(
        &mut self,
        from_path: &impl Path,
        to_path: &impl Path,
    ) -> Result<(), RuntimeError> {
        let from_path = safe_path(from_path)?;
        let to_path = safe_path(to_path)?;
        self.host.store_copy(&from_path, &to_path)
    }

    #[inline(always)]
    fn store_value_size(&self, path: &impl Path) -> Result<usize, RuntimeError> {
        let path = safe_path(path)?;
        self.host.store_value_size(&path)
    }

    #[inline(always)]
    fn store_get_hash(
        &self,
        path: &impl Path,
    ) -> Result<[u8; tezos_smart_rollup_core::STORE_HASH_SIZE], RuntimeError> {
        let path = safe_path(path)?;
        self.host.store_get_hash(&path)
    }
}

impl<Host: StorageV1> SafeStorage<&mut Host> {
    pub fn start(&mut self) -> Result<(), RuntimeError> {
        // Clean up any leftover data in /tmp from a previous run.
        // This is safe because start() is only called when no
        // BlockInProgress exists in storage.
        let _ = self.host.store_delete(&TMP_PATH);

        for world_state in self.world_states.iter() {
            let tmp_path = safe_path(world_state)?;
            self.host.store_copy(world_state, &tmp_path)?;
        }
        Ok(())
    }

    pub fn promote(&mut self) -> Result<(), RuntimeError> {
        for world_state in self.world_states.iter() {
            let tmp_path = safe_path(world_state)?;
            self.host.store_move(&tmp_path, world_state)?;
        }
        Ok(())
    }

    // Only used in tracing mode, so that the trace doesn't polute the world
    // state but is still promoted at the end and accessible from the node.
    pub fn promote_trace(&mut self) -> Result<(), RuntimeError> {
        let tmp_path = safe_path(&TRACE_PATH)?;
        if let Ok(Some(_)) = self.host.store_has(&tmp_path) {
            self.host.store_move(&tmp_path, &TRACE_PATH)?
        }
        Ok(())
    }

    // Per-tx HTTP trace replay output is captured under
    // `/base/__http_trace` but written through the `SafeStorage`-wrapped
    // host, so the writes land in `/tmp/base/__http_trace`. We promote
    // them out of `/tmp/` at block end without making `/base/__http_trace`
    // a SafeStorage root (which would copy/move the subtree on every
    // block instead of only trace replays).
    pub fn promote_http_trace(&mut self) -> Result<(), RuntimeError> {
        let tmp_path = safe_path(&HTTP_TRACE_PATH)?;
        if let Ok(Some(_)) = self.host.store_has(&tmp_path) {
            self.host.store_move(&tmp_path, &HTTP_TRACE_PATH)?
        }
        Ok(())
    }

    pub fn revert(&mut self) -> Result<(), RuntimeError> {
        self.host.store_delete(&TMP_PATH)
    }
}

/// Loads under the name it is given, wherever that is: a caller wanting the
/// keyspace inside the mirror asks [`KeySpaceHome::keyspace_home`] for the
/// name first.
///
/// A keyspace loaded inside the mirror has its keys land beside the paths this
/// wrapper redirects, so one [`Self::promote`] keeps both and one
/// [`Self::revert`] drops both, and it owes its root a place in
/// [`Self::world_states`]: [`Self::start`] is what fills the mirror, and a
/// keyspace whose root it did not copy reads empty.
///
/// A name and its mirrored name are distinct names, so a handle on the live
/// keyspace and a handle on its mirrored copy can be held at once, and a
/// mirror nested in a mirror names a third. That is what lets an inner
/// transaction open the keyspaces its enclosing one already holds.
impl<Host: KeySpaceLoader> KeySpaceLoader for SafeStorage<&mut Host> {
    type KeySpace = Host::KeySpace;

    fn load_or_create(
        &mut self,
        name: Name,
    ) -> Result<Self::KeySpace, KeySpaceLoaderError> {
        self.host.load_or_create(name)
    }
}

/// Forwards to the underlying host: none of these touch durable-storage
/// paths, so there is no `/tmp` mirroring concern here.
impl<Host: WasmHost> WasmHost for SafeStorage<&mut Host> {
    fn write_output(&mut self, from: &[u8]) -> Result<(), RuntimeError> {
        self.host.write_output(from)
    }

    fn read_input(&mut self) -> Result<Option<Message>, RuntimeError> {
        self.host.read_input()
    }

    fn mark_for_reboot(&mut self) -> Result<(), RuntimeError> {
        self.host.mark_for_reboot()
    }

    fn clear_reboot_mark(&mut self) -> Result<(), RuntimeError> {
        self.host.clear_reboot_mark()
    }

    fn last_run_aborted(&self) -> Result<bool, RuntimeError> {
        self.host.last_run_aborted()
    }

    fn upgrade_failed(&self) -> Result<bool, RuntimeError> {
        self.host.upgrade_failed()
    }

    fn restart_forced(&self) -> Result<bool, RuntimeError> {
        self.host.restart_forced()
    }

    fn reboot_left(&self) -> Result<u32, RuntimeError> {
        self.host.reboot_left()
    }

    fn runtime_version(&self) -> Result<String, RuntimeError> {
        self.host.runtime_version()
    }
}

impl<Host: WithGas> WithGas for SafeStorage<&mut Host> {
    fn add_execution_gas(&mut self, gas: u64) {
        self.host.add_execution_gas(gas)
    }

    fn executed_gas(&self) -> u64 {
        self.host.executed_gas()
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::runtime::MockKernelHost;
    use tezos_smart_rollup_host::storage::StorageV1;

    fn trace_call_trace_path() -> OwnedPath {
        // /tmp/evm/trace/call_trace — where traces land through SafeStorage
        safe_path(&concat(&TRACE_PATH, &RefPath::assert_from(b"/call_trace")).unwrap())
            .unwrap()
    }

    fn trace_length_path() -> OwnedPath {
        concat(&trace_call_trace_path(), &RefPath::assert_from(b"/length")).unwrap()
    }

    fn trace_entry_path(index: u32) -> OwnedPath {
        let suffix: Vec<u8> = format!("/{index}").into();
        concat(&trace_call_trace_path(), &RefPath::assert_from(&suffix)).unwrap()
    }

    /// Simulate writing trace entries into /tmp/evm/trace/call_trace/,
    /// as the kernel's IndexableStorage would during block-level tracing.
    fn write_fake_traces(host: &mut MockKernelHost, count: u32) {
        let length_path = trace_length_path();
        host.store_write_all(&length_path, &(count as u64).to_le_bytes())
            .unwrap();
        for i in 0..count {
            let path = trace_entry_path(i);
            host.store_write_all(&path, &[0xAA, 0xBB]).unwrap();
        }
    }

    #[test]
    fn start_clears_stale_trace_data() {
        let mut host = MockKernelHost::default();

        // Set up some initial world state
        let world_state_data = RefPath::assert_from(b"/evm/world_state/accounts");
        host.store_write_all(&world_state_data, b"some_account_data")
            .unwrap();

        let mut safe = SafeStorage {
            host: &mut host,
            world_states: vec![OwnedPath::from(ETHERLINK_SAFE_STORAGE_ROOT_PATH)],
        };

        // First start: copy world state to /tmp
        safe.start().unwrap();

        // Simulate traces written during block production (through SafeStorage)
        write_fake_traces(safe.host, 2);

        // Verify the stale traces exist in /tmp
        assert!(safe.host.store_has(&trace_length_path()).unwrap().is_some());
        assert!(safe.host.store_has(&trace_entry_path(0)).unwrap().is_some());
        assert!(safe.host.store_has(&trace_entry_path(1)).unwrap().is_some());

        // Simulate: kernel was interrupted, no BIP saved.
        // On restart, start() is called again.
        safe.start().unwrap();

        // The fix: stale trace entries must be gone
        assert_eq!(
            safe.host.store_has(&trace_length_path()).unwrap(),
            None,
            "Stale trace length should be cleaned up by start()"
        );
        assert_eq!(
            safe.host.store_has(&trace_entry_path(0)).unwrap(),
            None,
            "Stale trace entry 0 should be cleaned up by start()"
        );
        assert_eq!(
            safe.host.store_has(&trace_entry_path(1)).unwrap(),
            None,
            "Stale trace entry 1 should be cleaned up by start()"
        );

        // World state should still be correctly copied
        let tmp_accounts = safe_path(&world_state_data).unwrap();
        assert_eq!(
            safe.host.store_read_all(&tmp_accounts).unwrap(),
            b"some_account_data"
        );
    }

    fn http_trace_entry_path(tx_hash_hex: &str) -> OwnedPath {
        let suffix: Vec<u8> = format!("/traces/{tx_hash_hex}").into();
        concat(&HTTP_TRACE_PATH, &RefPath::assert_from(&suffix)).unwrap()
    }

    fn http_trace_tmp_entry_path(tx_hash_hex: &str) -> OwnedPath {
        safe_path(&http_trace_entry_path(tx_hash_hex)).unwrap()
    }

    #[test]
    fn promote_http_trace_moves_tmp_to_real_path() {
        let mut host = MockKernelHost::default();
        let mut safe = SafeStorage {
            host: &mut host,
            world_states: vec![OwnedPath::from(ETHERLINK_SAFE_STORAGE_ROOT_PATH)],
        };

        // Write through the SafeStorage wrap, so the data lands in /tmp.
        let tx_hash = "deadbeef";
        let traces_payload = b"rlp-encoded-traces";
        let path = http_trace_entry_path(tx_hash);
        safe.store_write_all(&path, traces_payload).unwrap();

        // Confirm the write is shadowed in /tmp and not yet at the real path.
        assert_eq!(
            safe.host
                .store_read_all(&http_trace_tmp_entry_path(tx_hash))
                .unwrap(),
            traces_payload
        );
        assert!(safe.host.store_has(&path).unwrap().is_none());

        // Promote the trace subtree out of /tmp.
        safe.promote_http_trace().unwrap();

        // The data must now live at the real path, and /tmp must be empty
        // for that subtree.
        assert_eq!(safe.host.store_read_all(&path).unwrap(), traces_payload);
        assert!(safe
            .host
            .store_has(&http_trace_tmp_entry_path(tx_hash))
            .unwrap()
            .is_none());
    }

    #[test]
    fn promote_http_trace_is_noop_when_tmp_empty() {
        let mut host = MockKernelHost::default();
        let mut safe = SafeStorage {
            host: &mut host,
            world_states: vec![OwnedPath::from(ETHERLINK_SAFE_STORAGE_ROOT_PATH)],
        };

        // No writes done — promote must be a no-op.
        safe.promote_http_trace().unwrap();
        assert!(safe.host.store_has(&HTTP_TRACE_PATH).unwrap().is_none());
    }

    #[test]
    fn start_clears_stale_http_trace_data() {
        let mut host = MockKernelHost::default();

        // Pre-populate world_state so start()'s store_copy of the safe root
        // succeeds (mirrors `start_clears_stale_trace_data`).
        let world_state_data = RefPath::assert_from(b"/evm/world_state/accounts");
        host.store_write_all(&world_state_data, b"account_data")
            .unwrap();

        let mut safe = SafeStorage {
            host: &mut host,
            world_states: vec![OwnedPath::from(ETHERLINK_SAFE_STORAGE_ROOT_PATH)],
        };

        // Simulate an interrupted block that left a /tmp/base/__http_trace entry.
        safe.start().unwrap();
        let tx_hash = "cafebabe";
        let path = http_trace_entry_path(tx_hash);
        safe.store_write_all(&path, b"orphan-traces").unwrap();
        assert!(safe
            .host
            .store_has(&http_trace_tmp_entry_path(tx_hash))
            .unwrap()
            .is_some());

        // A new start() must wipe /tmp, so the stale traces are gone.
        safe.start().unwrap();
        assert!(safe
            .host
            .store_has(&http_trace_tmp_entry_path(tx_hash))
            .unwrap()
            .is_none());
    }

    #[test]
    fn start_preserves_world_state_when_tmp_is_clean() {
        let mut host = MockKernelHost::default();

        let world_state_data = RefPath::assert_from(b"/evm/world_state/accounts");
        host.store_write_all(&world_state_data, b"account_data")
            .unwrap();

        let mut safe = SafeStorage {
            host: &mut host,
            world_states: vec![OwnedPath::from(ETHERLINK_SAFE_STORAGE_ROOT_PATH)],
        };

        // First start on a clean host (no stale /tmp)
        safe.start().unwrap();

        let tmp_accounts = safe_path(&world_state_data).unwrap();
        assert_eq!(
            safe.host.store_read_all(&tmp_accounts).unwrap(),
            b"account_data"
        );
    }

    /// A keyspace loaded through the mirror lives in it, so the block-level
    /// transaction covers it without a second mechanism beside it.
    mod keyspace_in_the_mirror {
        use super::*;
        use tezos_smart_rollup_keyspace::{Key, KeySpace, KeySpaceLoader, Name};

        /// Load `KS_NAME` where `host` puts it, the way every caller does.
        fn load<H: KeySpaceLoader + KeySpaceHome>(host: &mut H) -> H::KeySpace {
            let name = host.keyspace_home(KS_NAME).unwrap();
            host.load_or_create(name).unwrap()
        }

        const KS_NAME: Name = Name::from_static("/ks");
        const KS_ROOT: RefPath = RefPath::assert_from(b"/ks");
        const KEY: Key = Key::from_static(b"/k");

        /// Where the keyspace puts `KEY` when it is loaded at `name`.
        fn key_path(name: &str) -> OwnedPath {
            let path: Vec<u8> = format!("{name}/k").into();
            OwnedPath::try_from(path).unwrap()
        }

        fn mirror(host: &mut MockKernelHost) -> SafeStorage<&mut MockKernelHost> {
            SafeStorage {
                host,
                world_states: vec![OwnedPath::from(KS_ROOT)],
            }
        }

        /// The name prefix and the path prefix must name the same place, or a
        /// keyspace would sit beside the mirror instead of inside it.
        #[test]
        fn safe_name_is_safe_path() {
            assert_eq!(
                safe_name(&KS_NAME).unwrap().as_ref().as_bytes(),
                safe_path(&KS_ROOT).unwrap().as_bytes()
            );
        }

        #[test]
        fn writes_land_under_tmp_and_not_at_the_live_root() {
            let mut host = MockKernelHost::default();
            let mut safe = mirror(&mut host);

            let mut ks = load(&mut safe);
            ks.set(&KEY, b"written").unwrap();

            assert_eq!(
                safe.host.store_read_all(&key_path("/tmp/ks")).unwrap(),
                b"written",
                "the keyspace writes inside the mirror"
            );
            assert!(
                safe.host.store_has(&key_path("/ks")).unwrap().is_none(),
                "and nothing reaches the live root"
            );
        }

        #[test]
        fn start_shows_the_keyspace_what_the_live_root_holds() {
            let mut host = MockKernelHost::default();
            load(&mut host).set(&KEY, b"before").unwrap();

            let mut safe = mirror(&mut host);
            safe.start().unwrap();

            let ks = load(&mut safe);
            assert_eq!(ks.get(&KEY), Some(b"before".to_vec()));
        }

        #[test]
        fn promote_keeps_the_keyspace_writes() {
            let mut host = MockKernelHost::default();
            load(&mut host).set(&KEY, b"before").unwrap();

            let mut safe = mirror(&mut host);
            safe.start().unwrap();
            let mut ks = load(&mut safe);
            ks.set(&KEY, b"after").unwrap();
            drop(ks);
            safe.promote().unwrap();

            assert_eq!(load(&mut host).get(&KEY), Some(b"after".to_vec()));
        }

        #[test]
        fn revert_drops_the_keyspace_writes() {
            let mut host = MockKernelHost::default();
            load(&mut host).set(&KEY, b"before").unwrap();

            let mut safe = mirror(&mut host);
            safe.start().unwrap();
            let mut ks = load(&mut safe);
            ks.set(&KEY, b"after").unwrap();
            drop(ks);
            safe.revert().unwrap();

            assert_eq!(
                load(&mut host).get(&KEY),
                Some(b"before".to_vec()),
                "the live root is what it was before the transaction"
            );
            assert!(host.store_has(&TMP_PATH).unwrap().is_none());
        }

        /// The live handle and the mirrored one are two names, so an enclosing
        /// transaction can keep its keyspaces while an inner one opens its own.
        #[test]
        fn the_live_keyspace_and_its_mirrored_copy_are_held_at_once() {
            let mut host = MockKernelHost::default();
            let live = load(&mut host);

            let mut safe = mirror(&mut host);
            let mirrored = load(&mut safe);

            assert_eq!(live.name().as_ref(), "/ks");
            assert_eq!(mirrored.name().as_ref(), "/tmp/ks");
        }

        /// A mirror over a mirror loads one level deeper, the same level its
        /// wrapped paths sit at, so an inner transaction promotes into the
        /// outer one rather than onto the live root.
        #[test]
        fn a_nested_mirror_loads_one_level_deeper() {
            let mut host = MockKernelHost::default();
            let mut outer = mirror(&mut host);
            let mut inner = SafeStorage {
                host: &mut outer,
                world_states: vec![OwnedPath::from(KS_ROOT)],
            };

            let mut ks = load(&mut inner);
            assert_eq!(ks.name().as_ref(), "/tmp/tmp/ks");
            ks.set(&KEY, b"inner").unwrap();
            drop(ks);

            // Promoting the inner transaction lands in the outer mirror, not
            // on the live root.
            inner.promote().unwrap();
            assert_eq!(host.store_read_all(&key_path("/tmp/ks")).unwrap(), b"inner");
            assert!(host.store_has(&key_path("/ks")).unwrap().is_none());
        }
    }
}
