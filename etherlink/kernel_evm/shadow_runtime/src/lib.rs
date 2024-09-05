// credits: most of this is adapted from various points in the mock runtime

use tezos_smart_rollup_host::{Error, runtime::{Runtime, RuntimeError}, path::Path, metadata::RollupMetadata};
use tezos_smart_rollup_host::input::Message;
use tezos_smart_rollup_host::runtime::ValueType;
use tezos_smart_rollup_host::dal_parameters::RollupDalParameters;
use tezos_smart_rollup_core::PREIMAGE_HASH_SIZE;
use tezos_smart_rollup_mock::state::store::Store;
use tezos_smart_rollup_core::MAX_FILE_CHUNK_SIZE;

pub struct ShadowRuntime<'a, U> where U: Runtime {
    runtime: &'a mut U,
    store: Store,
}

impl<'a, U> ShadowRuntime<'a, U> where U: Runtime {
    pub fn new(runtime: &'a mut U) -> Self {
        Self { runtime,  store: Store::default() }
    }
}

fn path_to_string<T: Path>(path: &T) -> String {
    unsafe {
        let s = core::slice::from_raw_parts(path.as_ptr(), path.size());
        String::from_utf8_unchecked(s.to_vec())
    }
}

impl<'a, U> Runtime for ShadowRuntime<'a, U> where U: Runtime {
    fn write_output(&mut self, from: &[u8]) -> Result<(), RuntimeError> {
        self.runtime.write_output(from)
    }

    fn write_debug(&self, msg: &str) {
        self.runtime.write_debug(msg)
    }

    fn read_input(&mut self) -> Result<Option<Message>, RuntimeError> {
        self.runtime.read_input()
    }

    fn store_has<T: Path>(&self, path: &T) -> Result<Option<ValueType>, RuntimeError> {
        if let Some(node) = self.store.node_from_path(&path_to_string(path)) {
            match (node.value.as_ref(), node.inner.as_ref().len()) {
                (None, 0) => Ok(None),
                (None, _) => Ok(Some(ValueType::Subtree)),
                (Some(_), 0) => Ok(Some(ValueType::Value)),
                (Some(_), _) => Ok(Some(ValueType::ValueWithSubtree)),
            }
        } else {
            Err(RuntimeError::PathNotFound)
        }
    }

    fn store_read<T: Path>(
        &self,
        path: &T,
        from_offset: usize,
        max_bytes: usize,
    ) -> Result<Vec<u8>, RuntimeError> {
        if let Some(value) = self.store.maybe_get_value(&path_to_string(path)) {
            Ok(value[from_offset .. (from_offset + max_bytes)].to_vec())
        } else {
            Err(RuntimeError::PathNotFound)
        }
    }

    fn store_read_slice<T: Path>(
        &self,
        path: &T,
        from_offset: usize,
        buffer: &mut [u8],
    ) -> Result<usize, RuntimeError> {
        if let Some(value) = self.store.maybe_get_value(&path_to_string(path)) {
            buffer.copy_from_slice(&value[from_offset ..]);
            Ok(value.as_ref().len().saturating_sub(from_offset))
        } else {
            Err(RuntimeError::PathNotFound)
        }
    }

    fn store_read_all(&self, path: &impl Path) -> Result<Vec<u8>, RuntimeError> {
        if let Some(value) = self.store.maybe_get_value(&path_to_string(path)) {
            Ok(value.to_vec())
        } else {
            Err(RuntimeError::PathNotFound)
        }
    }

    fn store_write<T: Path>(
        &mut self,
        path: &T,
        src: &[u8],
        at_offset: usize,
    ) -> Result<(), RuntimeError> {
        if src.len() > MAX_FILE_CHUNK_SIZE {
            return Err(RuntimeError::HostErr(Error::InputOutputTooLarge));
        }

        let path = path_to_string(path);

        let mut value = match self.store.maybe_get_value(&path) {
            Some(value) => value.as_ref().clone(),
            None => Vec::with_capacity(src.len()), // TODO - what about offset?
        };

        if at_offset > value.len() {
            return Err(RuntimeError::HostErr(Error::StoreInvalidAccess));
        } else if at_offset < value.len() && (at_offset + src.len()) <= value.len() {
            let _ = value
                .splice(at_offset .. (at_offset + src.len()), src.iter().copied())
                .collect::<Vec<_>>();
        } else {
            value.truncate(at_offset);
            value.extend_from_slice(src);
        };

        self.store.set_value(&path, value);

        Ok( () )
    }

    fn store_write_all<T: Path>(
        &mut self,
        path: &T,
        src: &[u8],
    ) -> Result<(), RuntimeError> {
        self.store.set_value(&path_to_string(path), src.to_vec());
        Ok( () )
    }

    fn store_delete<T: Path>(&mut self, path: &T) -> Result<(), RuntimeError> {
        self.store.node_delete(&path_to_string(path));
        Ok( () )
    }

    fn store_delete_value<T: Path>(&mut self, path: &T) -> Result<(), RuntimeError> {
        self.store.delete_value(&path_to_string(path));
        Ok( () )
    }

    fn store_count_subkeys<T: Path>(&self, prefix: &T) -> Result<u64, RuntimeError> {
        if let Some(node) = self.store.node_from_path(&path_to_string(prefix)) {
            Ok(node.inner.len() as u64)
        } else {
            Err(RuntimeError::PathNotFound) // Could be Err(RuntimeError::HostError(Error::StoreNotANode))
        }
    }

    fn store_move(
        &mut self,
        from_path: &impl Path,
        to_path: &impl Path,
    ) -> Result<(), RuntimeError> {
        let from = path_to_string(from_path);
        let to   = path_to_string(to_path);

        let from_node = self.store.node_from_path(&from).ok_or(RuntimeError::PathNotFound)?.clone();

        self.store.node_delete(&from);
        self.store.node_insert(&to, from_node);

        Ok( () )
    }

    fn store_copy(
        &mut self,
        from_path: &impl Path,
        to_path: &impl Path,
    ) -> Result<(), RuntimeError> {
        let from = path_to_string(from_path);
        let to   = path_to_string(to_path);

        let from_node = self.store.node_from_path(&from).ok_or(RuntimeError::PathNotFound)?.clone();

        self.store.node_insert(&to, from_node);

        Ok( () )
    }

    fn reveal_preimage(
        &self,
        _hash: &[u8; PREIMAGE_HASH_SIZE],
        _destination: &mut [u8],
    ) -> Result<usize, RuntimeError> {
        panic!("For the Etherlink on Risc-V we don't want to deal with pre-images")
    }

    fn reveal_dal_page(
        &self,
        _published_level: i32,
        _slot_index: u8,
        _page_index: i16,
        _destination: &mut [u8],
    ) -> Result<usize, RuntimeError> {
        panic!("For the Etherlink on Risc-V we don't want to deal with DAL")
    }

    fn reveal_dal_parameters(&self) -> RollupDalParameters {
        panic!("For the Etherlink on Risc-V we don't want to deal with DAL")
    }

    fn store_value_size(&self, path: &impl Path) -> Result<usize, RuntimeError> {
        if let Some(value) = self.store.maybe_get_value(&path_to_string(path)) {
            Ok(value.len())
        } else {
            Err(RuntimeError::PathNotFound)
        }
    }

    fn mark_for_reboot(&mut self) -> Result<(), RuntimeError> {
        panic!("No reboots for the Etherlink on Risc-V - we don't even want to mark it!")
    }

    fn reveal_metadata(&self) -> RollupMetadata {
        self.runtime.reveal_metadata()
    }

    fn last_run_aborted(&self) -> Result<bool, RuntimeError> {
        Ok(false) // STUB - we don't ever want to reboot or abort
    }

    fn upgrade_failed(&self) -> Result<bool, RuntimeError> {
        panic!("For the Etherlink on Risc-V we don't want upgrades at all")
    }

    fn restart_forced(&self) -> Result<bool, RuntimeError> {
        Ok(false) // STUB - we don't want restarts at all, but in case anybody asks...
    }

    fn reboot_left(&self) -> Result<u32, RuntimeError> {
        Ok(42) // STUB - just in case anybody asks...
    }

    fn runtime_version(&self) -> Result<String, RuntimeError> {
        Ok("Shadow runtime for Etherlink on Risc-V".to_string())
    }
}
