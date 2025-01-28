// SPDX-FileCopyrightText: 2023 Nomadic Labs <contact@nomadic-labs.com>
//
// SPDX-License-Identifier: MIT

use crate::extensions::WithGas;
use crate::internal_runtime::{ExtendedRuntime, InternalRuntime};
use crate::runtime::{Runtime, TracePath, TraceRuntime};
use tezos_evm_logging::Level::Info;
use tezos_evm_logging::{log, Verbosity};
use tezos_smart_rollup_core::PREIMAGE_HASH_SIZE;
use tezos_smart_rollup_host::dal_parameters::RollupDalParameters;
use tezos_smart_rollup_host::{
    input::Message,
    metadata::RollupMetadata,
    path::{concat, OwnedPath, Path},
    runtime::{Runtime as SdkRuntime, RuntimeError, ValueType},
};
pub struct RelativeRuntime<Host> {
    pub root: OwnedPath<true>,
    pub host: Host,
}

impl<Host> RelativeRuntime<Host> {
    pub fn absolute_path(
        &self,
        path: &impl Path<false>,
    ) -> Result<OwnedPath<true>, RuntimeError> {
        concat(&self.root, path).map_err(|_| RuntimeError::PathNotFound)
    }
}

impl<Host: Runtime<true>> InternalRuntime for RelativeRuntime<&mut Host> {
    fn __internal_store_get_hash<P: Path<true>>(
        &mut self,
        path: &P,
    ) -> Result<Vec<u8>, RuntimeError> {
        self.host.__internal_store_get_hash(path)
    }
}

impl<Host: Runtime<true>> ExtendedRuntime<false> for RelativeRuntime<&mut Host> {
    #[inline(always)]
    fn store_get_hash(
        &mut self,
        path: &impl Path<false>,
    ) -> Result<Vec<u8>, RuntimeError> {
        let path = self.absolute_path(path)?;
        self.__internal_store_get_hash(&path)
    }
}

impl<Host: Runtime<true>> SdkRuntime<false> for RelativeRuntime<&mut Host> {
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
    fn store_has<P: Path<false>>(
        &self,
        path: &P,
    ) -> Result<Option<ValueType>, RuntimeError> {
        let path = self.absolute_path(path)?;
        self.host.store_has(&path)
    }

    #[inline(always)]
    fn store_read<P: Path<false>>(
        &self,
        path: &P,
        from_offset: usize,
        max_bytes: usize,
    ) -> Result<Vec<u8>, RuntimeError> {
        let path = self.absolute_path(path)?;
        self.host.store_read(&path, from_offset, max_bytes)
    }

    #[inline(always)]
    fn store_read_slice<P: Path<false>>(
        &self,
        path: &P,
        from_offset: usize,
        buffer: &mut [u8],
    ) -> Result<usize, RuntimeError> {
        let path = self.absolute_path(path)?;
        log!(
            self.host,
            Info,
            "STORE READ ALL RELATIVE RUNTIME: {:?}",
            path
        );
        self.host.store_read_slice(&path, from_offset, buffer)
    }

    #[inline(always)]
    fn store_read_all(&self, path: &impl Path<false>) -> Result<Vec<u8>, RuntimeError> {
        let path = self.absolute_path(path)?;
        self.host.store_read_all(&path)
    }

    #[inline(always)]
    fn store_write<P: Path<false>>(
        &mut self,
        path: &P,
        src: &[u8],
        at_offset: usize,
    ) -> Result<(), RuntimeError> {
        let path = self.absolute_path(path)?;
        self.host.store_write(&path, src, at_offset)
    }

    #[inline(always)]
    fn store_write_all<P: Path<false>>(
        &mut self,
        path: &P,
        src: &[u8],
    ) -> Result<(), RuntimeError> {
        let path = self.absolute_path(path)?;
        self.host.store_write_all(&path, src)
    }

    #[inline(always)]
    fn store_delete<P: Path<false>>(&mut self, path: &P) -> Result<(), RuntimeError> {
        let path = self.absolute_path(path)?;
        self.host.store_delete(&path)
    }

    #[inline(always)]
    fn store_delete_value<P: Path<false>>(
        &mut self,
        path: &P,
    ) -> Result<(), RuntimeError> {
        let path = self.absolute_path(path)?;
        self.host.store_delete_value(&path)
    }

    #[inline(always)]
    fn store_count_subkeys<P: Path<false>>(
        &self,
        prefix: &P,
    ) -> Result<u64, RuntimeError> {
        let prefix = self.absolute_path(prefix)?;
        self.host.store_count_subkeys(&prefix)
    }

    #[inline(always)]
    fn store_move(
        &mut self,
        from_path: &impl Path<false>,
        to_path: &impl Path<false>,
    ) -> Result<(), RuntimeError> {
        let from_path = self.absolute_path(from_path)?;
        let to_path = self.absolute_path(to_path)?;
        self.host.store_move(&from_path, &to_path)
    }

    #[inline(always)]
    fn store_copy(
        &mut self,
        from_path: &impl Path<false>,
        to_path: &impl Path<false>,
    ) -> Result<(), RuntimeError> {
        let from_path = self.absolute_path(from_path)?;
        let to_path = self.absolute_path(to_path)?;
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
        let path = self.absolute_path(path)?;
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

impl<Host: Runtime<true>> Verbosity for RelativeRuntime<&mut Host> {
    fn verbosity(&self) -> tezos_evm_logging::Level {
        self.host.verbosity()
    }
}

impl<Host: Runtime<true>> WithGas for RelativeRuntime<&mut Host> {
    fn add_execution_gas(&mut self, gas: u64) {
        self.host.add_execution_gas(gas)
    }
}

impl<Host: Runtime<true>> TraceRuntime for RelativeRuntime<&mut Host> {
    fn store_write_all_trace(
        &mut self,
        path: &TracePath,
        src: &[u8],
    ) -> Result<(), RuntimeError> {
        self.host.store_write_all_trace(path, src)
    }
}
