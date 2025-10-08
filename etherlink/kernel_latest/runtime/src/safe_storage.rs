// SPDX-FileCopyrightText: 2023 Nomadic Labs <contact@nomadic-labs.com>
// SPDX-FileCopyrightText: 2023 Functori <contact@functori.com>
// SPDX-FileCopyrightText: 2023 Trilitech <contact@trili.tech>
// SPDX-FileCopyrightText: 2023 Marigold <contact@marigold.dev>
//
// SPDX-License-Identifier: MIT

use std::collections::HashMap;

use crate::extensions::WithGas;
use crate::internal_runtime::{ExtendedRuntime, InternalRuntime};
use crate::runtime::{IsEvmNode, Runtime};
use rlp::{Decodable, Encodable, Rlp};
use tezos_evm_logging::Verbosity;
use tezos_smart_rollup_core::PREIMAGE_HASH_SIZE;
use tezos_smart_rollup_host::dal_parameters::RollupDalParameters;
use tezos_smart_rollup_host::path::OwnedPath;
use tezos_smart_rollup_host::{
    input::Message,
    metadata::RollupMetadata,
    path::{Path, RefPath},
    runtime::{Runtime as SdkRuntime, RuntimeError, ValueType},
};

pub const TRACE_PATH: RefPath = RefPath::assert_from(b"/evm/trace");

pub const CHANGES_PATH: RefPath =
    RefPath::assert_from(b"/safe_storage/changes/in_progress");

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum ValueUpdate {
    Set(Vec<u8>),
    Deleted,
}

impl Encodable for ValueUpdate {
    fn rlp_append(&self, s: &mut rlp::RlpStream) {
        match self {
            ValueUpdate::Set(data) => {
                s.begin_list(2);
                s.append(&0u8); // Tag for Set
                s.append(data);
            }
            ValueUpdate::Deleted => {
                s.begin_list(1);
                s.append(&1u8); // Tag for Deleted
            }
        }
    }
}

impl Decodable for ValueUpdate {
    fn decode(rlp: &Rlp) -> Result<Self, rlp::DecoderError> {
        let list_size = rlp.item_count()?;
        if list_size == 0 {
            return Err(rlp::DecoderError::RlpExpectedToBeList);
        }
        let tag: u8 = rlp.val_at(0)?;
        match tag {
            0 => {
                if list_size != 2 {
                    return Err(rlp::DecoderError::RlpIncorrectListLen);
                }
                let data: Vec<u8> = rlp.val_at(1)?;
                Ok(ValueUpdate::Set(data))
            }
            1 => {
                if list_size != 1 {
                    return Err(rlp::DecoderError::RlpIncorrectListLen);
                }
                Ok(ValueUpdate::Deleted)
            }
            _ => Err(rlp::DecoderError::Custom("Unknown tag for ValueUpdate")),
        }
    }
}

pub struct SafeStorage<Runtime> {
    pub host: Runtime,
    uncommitted_changes: HashMap<Vec<u8>, ValueUpdate>,
}

impl<Host: Runtime> InternalRuntime for SafeStorage<&mut Host> {
    fn __internal_store_get_hash<T: Path>(
        &mut self,
        path: &T,
    ) -> Result<Vec<u8>, RuntimeError> {
        self.host.__internal_store_get_hash(path)
    }
}

impl<Host: Runtime> ExtendedRuntime for SafeStorage<&mut Host> {
    #[inline(always)]
    fn store_get_hash<P: Path>(&mut self, path: &P) -> Result<Vec<u8>, RuntimeError> {
        self.__internal_store_get_hash(path)
    }

    #[inline(always)]
    fn internal_store_read_all<T: Path>(
        &self,
        path: &T,
    ) -> Result<Vec<u8>, RuntimeError> {
        self.host.store_read_all(path)
    }
}

impl<Host: Runtime> SdkRuntime for SafeStorage<&mut Host> {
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
    fn store_has<T: Path>(&self, path: &T) -> Result<Option<ValueType>, RuntimeError> {
        match self.uncommitted_changes.get(path.as_bytes()) {
            Some(ValueUpdate::Set(_)) => Ok(Some(ValueType::Value)),
            Some(ValueUpdate::Deleted) => Ok(None),
            None => self.host.store_has(path),
        }
    }

    #[inline(always)]
    fn store_read<T: Path>(
        &self,
        path: &T,
        from_offset: usize,
        max_bytes: usize,
    ) -> Result<Vec<u8>, RuntimeError> {
        match self.uncommitted_changes.get(path.as_bytes()) {
            Some(ValueUpdate::Set(data)) => {
                let data_len = data.len();
                if from_offset >= data_len {
                    return Ok(vec![]);
                }
                let end = std::cmp::min(data_len, from_offset + max_bytes);
                Ok(data[from_offset..end].to_vec())
            }
            Some(ValueUpdate::Deleted) => Err(RuntimeError::PathNotFound),
            None => self.host.store_read(path, from_offset, max_bytes),
        }
    }

    #[inline(always)]
    fn store_read_slice<T: Path>(
        &self,
        path: &T,
        from_offset: usize,
        buffer: &mut [u8],
    ) -> Result<usize, RuntimeError> {
        match self.uncommitted_changes.get(path.as_bytes()) {
            Some(ValueUpdate::Set(data)) => {
                let data_len = data.len();
                if from_offset >= data_len {
                    return Ok(0);
                }
                let end = std::cmp::min(data_len, from_offset + buffer.len());
                let slice = &data[from_offset..end];
                buffer[..slice.len()].copy_from_slice(slice);
                Ok(slice.len())
            }
            Some(ValueUpdate::Deleted) => Err(RuntimeError::PathNotFound),
            None => self.host.store_read_slice(path, from_offset, buffer),
        }
    }

    #[inline(always)]
    fn store_read_all(&self, path: &impl Path) -> Result<Vec<u8>, RuntimeError> {
        match self.uncommitted_changes.get(path.as_bytes()) {
            Some(ValueUpdate::Set(data)) => Ok(data.clone()),
            Some(ValueUpdate::Deleted) => Err(RuntimeError::PathNotFound),
            None => self.host.store_read_all(path),
        }
    }

    #[inline(always)]
    fn store_write<T: Path>(
        &mut self,
        path: &T,
        src: &[u8],
        at_offset: usize,
    ) -> Result<(), RuntimeError> {
        let existing_value = match self.uncommitted_changes.get_mut(path.as_bytes()) {
            Some(ValueUpdate::Set(data)) => Some(data),
            Some(ValueUpdate::Deleted) | None => None,
        };
        if let Some(data) = existing_value {
            let required_len = at_offset + src.len();
            if data.len() < required_len {
                data.resize(required_len, 0);
            }
            data[at_offset..at_offset + src.len()].copy_from_slice(src);
        } else {
            let mut value = vec![0; at_offset + src.len()];
            value[at_offset..at_offset + src.len()].copy_from_slice(src);
            self.uncommitted_changes
                .insert(path.as_bytes().to_vec(), ValueUpdate::Set(value));
        }
        Ok(())
    }

    #[inline(always)]
    fn store_write_all<T: Path>(
        &mut self,
        path: &T,
        src: &[u8],
    ) -> Result<(), RuntimeError> {
        match self.uncommitted_changes.get_mut(path.as_bytes()) {
            Some(ValueUpdate::Set(data)) => {
                data.clear();
                data.extend_from_slice(src);
            }
            Some(ValueUpdate::Deleted) | None => {
                self.uncommitted_changes
                    .insert(path.as_bytes().to_vec(), ValueUpdate::Set(src.to_vec()));
            }
        }
        Ok(())
    }

    #[inline(always)]
    fn store_delete<T: Path>(&mut self, path: &T) -> Result<(), RuntimeError> {
        match self.uncommitted_changes.get(path.as_bytes()) {
            Some(ValueUpdate::Set(_)) => {
                self.uncommitted_changes
                    .insert(path.as_bytes().to_vec(), ValueUpdate::Deleted);
                Ok(())
            }
            Some(ValueUpdate::Deleted) => Ok(()),
            None => match self.host.store_has(path)? {
                Some(_) => {
                    self.uncommitted_changes
                        .insert(path.as_bytes().to_vec(), ValueUpdate::Deleted);
                    Ok(())
                }
                None => Err(RuntimeError::PathNotFound),
            },
        }
    }

    #[inline(always)]
    fn store_delete_value<T: Path>(&mut self, path: &T) -> Result<(), RuntimeError> {
        match self.uncommitted_changes.get(path.as_bytes()) {
            Some(ValueUpdate::Set(_)) => {
                self.uncommitted_changes
                    .insert(path.as_bytes().to_vec(), ValueUpdate::Deleted);
                Ok(())
            }
            Some(ValueUpdate::Deleted) => Ok(()),
            None => match self.host.store_has(path)? {
                Some(_) => {
                    self.uncommitted_changes
                        .insert(path.as_bytes().to_vec(), ValueUpdate::Deleted);
                    Ok(())
                }
                None => Err(RuntimeError::PathNotFound),
            },
        }
    }

    #[inline(always)]
    fn store_count_subkeys<T: Path>(&self, prefix: &T) -> Result<u64, RuntimeError> {
        self.host.store_count_subkeys(prefix)
    }

    #[inline(always)]
    fn store_move(
        &mut self,
        from_path: &impl Path,
        to_path: &impl Path,
    ) -> Result<(), RuntimeError> {
        self.host.store_move(from_path, to_path)
    }

    #[inline(always)]
    fn store_copy(
        &mut self,
        from_path: &impl Path,
        to_path: &impl Path,
    ) -> Result<(), RuntimeError> {
        self.host.store_copy(from_path, to_path)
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
    fn store_value_size(&self, path: &impl Path) -> Result<usize, RuntimeError> {
        match self.uncommitted_changes.get(path.as_bytes()) {
            Some(ValueUpdate::Set(data)) => Ok(data.len()),
            Some(ValueUpdate::Deleted) => Err(RuntimeError::PathNotFound),
            None => self.host.store_value_size(path),
        }
    }

    #[inline(always)]
    fn mark_for_reboot(&mut self) -> Result<(), RuntimeError> {
        let mut rlp = rlp::RlpStream::new();
        rlp.begin_list(self.uncommitted_changes.len());
        for (key, value) in &self.uncommitted_changes {
            rlp.begin_list(2);
            rlp.append(key);
            rlp.append(value);
        }
        let encoded = rlp.out().to_vec();
        self.host.store_write_all(&CHANGES_PATH, &encoded)?;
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

impl<Host: Runtime> Verbosity for SafeStorage<&mut Host> {
    fn verbosity(&self) -> tezos_evm_logging::Level {
        self.host.verbosity()
    }
}

impl<'host, Host: Runtime> SafeStorage<&'host mut Host> {
    pub fn new(host: &'host mut Host) -> Result<Self, RuntimeError> {
        let data = match host.store_read_all(&CHANGES_PATH) {
            Ok(data) => data,
            Err(RuntimeError::PathNotFound) => {
                return Ok(Self {
                    host,
                    uncommitted_changes: HashMap::new(),
                });
            }
            Err(e) => return Err(e),
        };
        let rlp = Rlp::new(&data);
        let list_size = rlp.item_count().map_err(|_| RuntimeError::DecodingError)?;
        let mut changes = HashMap::with_capacity(list_size);
        for i in 0..list_size {
            let entry = rlp.at(i).map_err(|_| RuntimeError::DecodingError)?;
            let key: Vec<u8> =
                entry.val_at(0).map_err(|_| RuntimeError::DecodingError)?;
            let value: ValueUpdate =
                entry.val_at(1).map_err(|_| RuntimeError::DecodingError)?;
            changes.insert(key, value);
        }
        Ok(Self {
            host,
            uncommitted_changes: changes,
        })
    }

    pub fn promote(&mut self) -> Result<(), RuntimeError> {
        for (path, data) in self.uncommitted_changes.drain() {
            // Safety: we control the bytes stored as keys in uncommitted_changes
            let path = unsafe { OwnedPath::from_bytes_unchecked(path) };
            match data {
                ValueUpdate::Deleted => match self.host.store_delete(&path) {
                    Ok(()) | Err(RuntimeError::PathNotFound) => (),
                    Err(e) => return Err(e),
                },
                ValueUpdate::Set(data) => self.host.store_write_all(&path, &data)?,
            }
        }
        match self.host.store_delete(&CHANGES_PATH) {
            Err(RuntimeError::PathNotFound) => Ok(()),
            other => other,
        }?;
        Ok(())
    }

    // Only used in tracing mode, so that the trace doesn't polute the world
    // state but is still promoted at the end and accessible from the node.
    // TODO: This function should be removed
    pub fn promote_trace(&mut self) -> Result<(), RuntimeError> {
        for (path, data) in self.uncommitted_changes.drain() {
            // Safety: we control the bytes stored as keys in uncommitted_changes
            let path = unsafe { OwnedPath::from_bytes_unchecked(path) };
            match data {
                ValueUpdate::Deleted => self.host.store_delete(&path)?,
                ValueUpdate::Set(data) => self.host.store_write_all(&path, &data)?,
            }
        }
        match self.host.store_delete(&CHANGES_PATH) {
            Err(RuntimeError::PathNotFound) => Ok(()),
            other => other,
        }?;
        Ok(())
    }

    pub fn revert(&mut self) -> Result<(), RuntimeError> {
        self.uncommitted_changes.clear();
        // TODO: Maybe can remove
        match self.host.store_delete(&CHANGES_PATH) {
            Err(RuntimeError::PathNotFound) => Ok(()),
            other => other,
        }?;
        Ok(())
    }
}

impl<Host: Runtime> WithGas for SafeStorage<&mut Host> {
    fn add_execution_gas(&mut self, gas: u64) {
        self.host.add_execution_gas(gas)
    }

    fn executed_gas(&self) -> u64 {
        self.host.executed_gas()
    }
}

impl<Host: Runtime> IsEvmNode for SafeStorage<&mut Host> {
    fn is_evm_node(&self) -> bool {
        self.host.is_evm_node()
    }
}
