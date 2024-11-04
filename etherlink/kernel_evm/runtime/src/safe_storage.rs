// SPDX-FileCopyrightText: 2023 Nomadic Labs <contact@nomadic-labs.com>
// SPDX-FileCopyrightText: 2023 Functori <contact@functori.com>
// SPDX-FileCopyrightText: 2023 Trilitech <contact@trili.tech>
// SPDX-FileCopyrightText: 2023 Marigold <contact@marigold.dev>
//
// SPDX-License-Identifier: MIT

use crate::extensions::WithGas;
use crate::internal_runtime::{ExtendedRuntime, InternalRuntime};
use crate::runtime::{Runtime, TracePath, TraceRuntime};
use tezos_evm_logging::{log, Level::Debug, Verbosity};
use tezos_smart_rollup_core::PREIMAGE_HASH_SIZE;
use tezos_smart_rollup_host::dal_parameters::RollupDalParameters;
use tezos_smart_rollup_host::{
    input::Message,
    metadata::RollupMetadata,
    path::{concat, OwnedPath, Path, RefPath},
    runtime::{Runtime as SdkRuntime, RuntimeError, ValueType},
};

pub const TMP_PATH: RefPath<true> = RefPath::assert_from(b"/tmp");
pub const WORLD_STATE_PATH: RefPath<true> = RefPath::assert_from(b"/evm/world_state");
pub const TMP_WORLD_STATE_PATH: RefPath<true> =
    RefPath::assert_from(b"/tmp/evm/world_state");
pub const TRACE_PATH: RefPath<true> = RefPath::assert_from(b"/evm/trace");
pub const TMP_TRACE_PATH: RefPath<true> = RefPath::assert_from(b"/tmp/evm/trace");

pub fn safe_path(path: &impl Path<false>) -> Result<OwnedPath<true>, RuntimeError> {
    concat(&TMP_WORLD_STATE_PATH, path).map_err(|_| {
        RuntimeError::PathNotFound(format!("{} + {}", TMP_WORLD_STATE_PATH, path))
    })
}

pub fn safe_trace_path(path: &TracePath) -> Result<OwnedPath<true>, RuntimeError> {
    let TracePath(path) = path;
    concat(&TMP_TRACE_PATH, path)
        .map_err(|_| RuntimeError::PathNotFound(format!("{} + {}", TMP_TRACE_PATH, path)))
}

pub struct SafeStorage<Runtime> {
    pub root: OwnedPath<true>,
    pub host: Runtime,
}

impl<Host: Runtime<true>> InternalRuntime for SafeStorage<&mut Host> {
    fn __internal_store_get_hash<T: Path<true>>(
        &mut self,
        path: &T,
    ) -> Result<Vec<u8>, RuntimeError> {
        self.host.__internal_store_get_hash(path)
    }
}

impl<Host: Runtime<true>> ExtendedRuntime<false> for SafeStorage<&mut Host> {
    #[inline(always)]
    fn store_get_hash(
        &mut self,
        path: &impl Path<false>,
    ) -> Result<Vec<u8>, RuntimeError> {
        let path = safe_path(path)?;
        self.__internal_store_get_hash(&path)
    }
}

impl<Host: Runtime<true>> SdkRuntime<false> for SafeStorage<&mut Host> {
    #[inline(always)]
    fn write_output(&mut self, from: &[u8]) -> Result<(), RuntimeError> {
        self.host.write_output(from)
    }

    #[inline(always)]
    fn write_debug(&self, msg: &str) {
        self.host.write_debug(msg)
    }

    #[inline(always)]
    fn read_input(&mut self) -> Result<Option<Message>, RuntimeError> {
        self.host.read_input()
    }

    #[inline(always)]
    fn store_has<T: Path<false>>(
        &self,
        path: &T,
    ) -> Result<Option<ValueType>, RuntimeError> {
        let path = safe_path(path)?;
        self.host.store_has(&path)
    }

    #[inline(always)]
    fn store_read<T: Path<false>>(
        &self,
        path: &T,
        from_offset: usize,
        max_bytes: usize,
    ) -> Result<Vec<u8>, RuntimeError> {
        let path = safe_path(path)?;
        self.host.store_read(&path, from_offset, max_bytes)
    }

    #[inline(always)]
    fn store_read_slice<T: Path<false>>(
        &self,
        path: &T,
        from_offset: usize,
        buffer: &mut [u8],
    ) -> Result<usize, RuntimeError> {
        let path = safe_path(path)?;
        self.host.store_read_slice(&path, from_offset, buffer)
    }

    #[inline(always)]
    fn store_read_all(&self, path: &impl Path<false>) -> Result<Vec<u8>, RuntimeError> {
        let path = safe_path(path)?;
        self.host.store_read_all(&path)
    }

    #[inline(always)]
    fn store_write<T: Path<false>>(
        &mut self,
        path: &T,
        src: &[u8],
        at_offset: usize,
    ) -> Result<(), RuntimeError> {
        let path = safe_path(path)?;
        self.host.store_write(&path, src, at_offset)
    }

    #[inline(always)]
    fn store_write_all<T: Path<false>>(
        &mut self,
        path: &T,
        src: &[u8],
    ) -> Result<(), RuntimeError> {
        let path = safe_path(path)?;
        self.host.store_write_all(&path, src)
    }

    #[inline(always)]
    fn store_delete<T: Path<false>>(&mut self, path: &T) -> Result<(), RuntimeError> {
        let path = safe_path(path)?;
        self.host.store_delete(&path)
    }

    #[inline(always)]
    fn store_delete_value<T: Path<false>>(
        &mut self,
        path: &T,
    ) -> Result<(), RuntimeError> {
        let path = safe_path(path)?;
        self.host.store_delete_value(&path)
    }

    #[inline(always)]
    fn store_count_subkeys<T: Path<false>>(
        &self,
        prefix: &T,
    ) -> Result<u64, RuntimeError> {
        let prefix = safe_path(prefix)?;
        self.host.store_count_subkeys(&prefix)
    }

    #[inline(always)]
    fn store_move(
        &mut self,
        from_path: &impl Path<false>,
        to_path: &impl Path<false>,
    ) -> Result<(), RuntimeError> {
        let from_path = safe_path(from_path)?;
        let to_path = safe_path(to_path)?;
        self.host.store_move(&from_path, &to_path)
    }

    #[inline(always)]
    fn store_copy(
        &mut self,
        from_path: &impl Path<false>,
        to_path: &impl Path<false>,
    ) -> Result<(), RuntimeError> {
        let from_path = safe_path(from_path)?;
        let to_path = safe_path(to_path)?;
        self.host.store_copy(&from_path, &to_path)
    }

    #[inline(always)]
    fn reveal_preimage(
        &self,
        hash: &[u8; PREIMAGE_HASH_SIZE],
        destination: &mut [u8],
    ) -> Result<usize, RuntimeError> {
        self.host.reveal_preimage(hash, destination)
    }

    #[inline(always)]
    fn store_value_size(&self, path: &impl Path<false>) -> Result<usize, RuntimeError> {
        let path = safe_path(path)?;
        self.host.store_value_size(&path)
    }

    #[inline(always)]
    fn mark_for_reboot(&mut self) -> Result<(), RuntimeError> {
        self.host.mark_for_reboot()
    }

    #[inline(always)]
    fn reveal_metadata(&self) -> RollupMetadata {
        self.host.reveal_metadata()
    }

    #[inline(always)]
    fn reveal_dal_page(
        &self,
        published_level: i32,
        slot_index: u8,
        page_index: i16,
        destination: &mut [u8],
    ) -> Result<usize, RuntimeError> {
        self.host
            .reveal_dal_page(published_level, slot_index, page_index, destination)
    }

    #[inline(always)]
    fn reveal_dal_parameters(&self) -> RollupDalParameters {
        self.host.reveal_dal_parameters()
    }

    #[inline(always)]
    fn last_run_aborted(&self) -> Result<bool, RuntimeError> {
        self.host.last_run_aborted()
    }

    #[inline(always)]
    fn upgrade_failed(&self) -> Result<bool, RuntimeError> {
        self.host.upgrade_failed()
    }

    #[inline(always)]
    fn restart_forced(&self) -> Result<bool, RuntimeError> {
        self.host.restart_forced()
    }

    #[inline(always)]
    fn reboot_left(&self) -> Result<u32, RuntimeError> {
        self.host.reboot_left()
    }

    #[inline(always)]
    fn runtime_version(&self) -> Result<String, RuntimeError> {
        self.host.runtime_version()
    }
}

impl<Host: Runtime<true>> Verbosity for SafeStorage<&mut Host> {
    fn verbosity(&self) -> tezos_evm_logging::Level {
        self.host.verbosity()
    }
}

impl<'a, Host: Runtime<true>> SafeStorage<&'a mut Host> {
    pub fn start(&mut self) -> Result<(), RuntimeError> {
        log!(self, Debug, "Safe Storage: Start");
        match self.host.store_copy(&self.root, &TMP_WORLD_STATE_PATH) {
            // PathNotFound error means that self.root is empty, the
            // first write under TMP_WORLD_STATE_PATH will create it.
            Ok(()) | Err(RuntimeError::PathNotFound(_)) => Ok(()),
            err => err,
        }
    }

    pub fn promote(&mut self) -> Result<(), RuntimeError> {
        log!(self, Debug, "Safe Storage: Promote");
        self.host.store_move(&TMP_WORLD_STATE_PATH, &self.root)
    }

    // Only used in tracing mode, so that the trace doesn't polute the world
    // state but is still promoted at the end and accessible from the node.
    pub fn promote_trace(&mut self) -> Result<(), RuntimeError> {
        log!(self, Debug, "Safe Storage: Promote trace");
        if let Ok(Some(_)) = self.host.store_has(&TMP_TRACE_PATH) {
            self.host.store_move(&TMP_TRACE_PATH, &TRACE_PATH)?
        }
        Ok(())
    }

    pub fn revert(&mut self) -> Result<(), RuntimeError> {
        log!(self, Debug, "Safe Storage: Revert");
        self.host.store_delete(&TMP_PATH)
    }
}

impl<Host: Runtime<true>> WithGas for SafeStorage<&mut Host> {
    fn add_execution_gas(&mut self, gas: u64) {
        self.host.add_execution_gas(gas)
    }
}

impl<Host: Runtime<true>> TraceRuntime for SafeStorage<&mut Host> {
    fn store_write_all_trace(
        &mut self,
        path: &TracePath,
        src: &[u8],
    ) -> Result<(), RuntimeError> {
        let path = safe_trace_path(path)?;
        self.host.store_write_all(&path, src)
    }
}
