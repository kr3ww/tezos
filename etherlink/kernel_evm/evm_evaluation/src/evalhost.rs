// SPDX-FileCopyrightText: 2023 Functori <contact@functori.com>
//
// SPDX-License-Identifier: MIT

use std::{cell::RefCell, io::Write};

use tezos_evm_logging::Verbosity;
use tezos_evm_runtime::{
    extensions::WithGas,
    internal_runtime::{ExtendedRuntime, InternalRuntime},
    runtime::{MockKernelHost, TracePath, TraceRuntime},
};
use tezos_smart_rollup_host::{
    dal_parameters::RollupDalParameters,
    input::Message,
    metadata::RollupMetadata,
    path::{concat, OwnedPath, Path, RefPath},
    runtime::{Runtime as SdkRuntime, RuntimeError, ValueType},
};

use tezos_smart_rollup_core::PREIMAGE_HASH_SIZE;

pub struct EvalHost<'a> {
    pub host: &'a mut MockKernelHost,
    pub buffer: RefCell<Vec<u8>>,
}

impl<'a> EvalHost<'a> {
    /// Create a new instance of the `MockHost`, additionally provide the buffer
    /// where the logs will be outputed.
    pub fn default_with_buffer(
        buffer: RefCell<Vec<u8>>,
        host: &'a mut MockKernelHost,
    ) -> Self {
        Self { host, buffer }
    }
}

const WORLD_STATE_PATH: RefPath<true> = RefPath::assert_from(b"/evm/world_state");
const TRACE_PATH: RefPath<true> = RefPath::assert_from(b"/evm/trace");

fn world_state_path(p: &impl Path<false>) -> Result<OwnedPath<true>, RuntimeError> {
    concat(&WORLD_STATE_PATH, p)
        .map_err(|_| RuntimeError::PathNotFound(format!("{} + {}", WORLD_STATE_PATH, p)))
}

fn trace_path(p: &TracePath) -> Result<OwnedPath<true>, RuntimeError> {
    let TracePath(p) = p;
    concat(&TRACE_PATH, p)
        .map_err(|_| RuntimeError::PathNotFound(format!("{} + {}", TRACE_PATH, p)))
}

impl<'a> SdkRuntime<false> for EvalHost<'a> {
    #[inline(always)]
    fn write_output(&mut self, from: &[u8]) -> Result<(), RuntimeError> {
        self.host.host.write_output(from)
    }

    #[inline(always)]
    fn write_debug(&self, data: &str) {
        let mut unboxed_buffer = self.buffer.borrow_mut();
        if let Err(e) = write!(*unboxed_buffer, "{}", data) {
            eprint!("Error due to: {}", e)
        }
    }

    #[inline(always)]
    fn read_input(&mut self) -> Result<Option<Message>, RuntimeError> {
        self.host.host.read_input()
    }

    #[inline(always)]
    fn store_has<T: Path<false>>(
        &self,
        path: &T,
    ) -> Result<Option<ValueType>, RuntimeError> {
        let path = world_state_path(path)?;
        self.host.store_has(&path)
    }

    #[inline(always)]
    fn store_read<T: Path<false>>(
        &self,
        path: &T,
        from_offset: usize,
        max_bytes: usize,
    ) -> Result<Vec<u8>, RuntimeError> {
        let path = world_state_path(path)?;
        self.host.store_read(&path, from_offset, max_bytes)
    }

    #[inline(always)]
    fn store_read_slice<T: Path<false>>(
        &self,
        path: &T,
        from_offset: usize,
        buffer: &mut [u8],
    ) -> Result<usize, RuntimeError> {
        let path = world_state_path(path)?;
        self.host.store_read_slice(&path, from_offset, buffer)
    }

    #[inline(always)]
    fn store_read_all(&self, path: &impl Path<false>) -> Result<Vec<u8>, RuntimeError> {
        let path = world_state_path(path)?;
        self.host.store_read_all(&path)
    }

    #[inline(always)]
    fn store_write<T: Path<false>>(
        &mut self,
        path: &T,
        src: &[u8],
        at_offset: usize,
    ) -> Result<(), RuntimeError> {
        let path = world_state_path(path)?;
        self.host.store_write(&path, src, at_offset)
    }

    #[inline(always)]
    fn store_write_all<T: Path<false>>(
        &mut self,
        path: &T,
        src: &[u8],
    ) -> Result<(), RuntimeError> {
        let path = world_state_path(path)?;
        self.host.store_write_all(&path, src)
    }

    #[inline(always)]
    fn store_delete<T: Path<false>>(&mut self, path: &T) -> Result<(), RuntimeError> {
        let path = world_state_path(path)?;
        self.host.store_delete(&path)
    }

    #[inline(always)]
    fn store_delete_value<T: Path<false>>(
        &mut self,
        path: &T,
    ) -> Result<(), RuntimeError> {
        let path = world_state_path(path)?;
        self.host.store_delete_value(&path)
    }

    #[inline(always)]
    fn store_count_subkeys<T: Path<false>>(
        &self,
        prefix: &T,
    ) -> Result<u64, RuntimeError> {
        let prefix = world_state_path(prefix)?;
        self.host.store_count_subkeys(&prefix)
    }

    #[inline(always)]
    fn store_move(
        &mut self,
        from_path: &impl Path<false>,
        to_path: &impl Path<false>,
    ) -> Result<(), RuntimeError> {
        let from_path = world_state_path(from_path)?;
        let to_path = world_state_path(to_path)?;
        self.host.store_move(&from_path, &to_path)
    }

    #[inline(always)]
    fn store_copy(
        &mut self,
        from_path: &impl Path<false>,
        to_path: &impl Path<false>,
    ) -> Result<(), RuntimeError> {
        let from_path = world_state_path(from_path)?;
        let to_path = world_state_path(to_path)?;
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
        let path = world_state_path(path)?;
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

impl<'a> InternalRuntime for EvalHost<'a> {
    fn __internal_store_get_hash<T: tezos_smart_rollup_host::path::Path<true>>(
        &mut self,
        path: &T,
    ) -> Result<Vec<u8>, tezos_smart_rollup_host::runtime::RuntimeError> {
        self.host.__internal_store_get_hash(path)
    }
}

impl<'a> ExtendedRuntime<false> for EvalHost<'a> {
    fn store_get_hash(
        &mut self,
        path: &impl Path<false>,
    ) -> Result<Vec<u8>, tezos_smart_rollup_host::runtime::RuntimeError> {
        let path = world_state_path(path)?;
        self.host.store_get_hash(&path)
    }
}

impl<'a> Verbosity for EvalHost<'a> {
    fn verbosity(&self) -> tezos_evm_logging::Level {
        self.host.verbosity()
    }
}

impl<'a> WithGas for EvalHost<'a> {
    // This is a blank implementation on purpose, as this is not useful for the
    // evaluation
    fn add_execution_gas(&mut self, _gas: u64) {}
}

impl<'a> TraceRuntime for EvalHost<'a> {
    fn store_write_all_trace(
        &mut self,
        path: &TracePath,
        src: &[u8],
    ) -> Result<(), RuntimeError> {
        let path = trace_path(path)?;
        self.host.store_write_all(&path, src)
    }
}
