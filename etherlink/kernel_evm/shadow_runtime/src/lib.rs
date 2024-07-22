use tezos_smart_rollup_host::{runtime::{Runtime, RuntimeError}, path::Path, metadata::RollupMetadata};
use tezos_smart_rollup_host::input::Message;
use tezos_smart_rollup_host::runtime::ValueType;
use tezos_smart_rollup_host::dal_parameters::RollupDalParameters;
use tezos_smart_rollup_core::PREIMAGE_HASH_SIZE;
use tezos_smart_rollup_mock::state::store::Store;

pub struct ShadowRuntime<'a, U> where U: Runtime {
    runtime: &'a mut U,
    store: Store,
}

impl<'a, U> ShadowRuntime<'a, U> where U: Runtime {
    fn new(runtime: &'a mut U) -> Self {
        Self { runtime,  store: Store::default() }
    }
}

fn path_to_str<T: Path>(path: &T) -> &str {
    todo!("Get those bytes inside the path and make it a str")
}

impl<'a, U> Runtime for ShadowRuntime<'a, U> where U: Runtime {
    fn write_output(&mut self, from: &[u8]) -> Result<(), RuntimeError> {
        self.runtime.write_output(from)
    }

    fn write_debug(&self, msg: &str) {
        self.runtime.write_debug(msg)
    }

    fn read_input(&mut self) -> Result<Option<Message>, RuntimeError> {

        todo!()
    }

    fn store_has<T: Path>(&self, path: &T) -> Result<Option<ValueType>, RuntimeError> {
        if let Some(node) = self.store.node_from_path(path_to_str(path)) {
            todo!("Check what kind of value the node has")
        } else {
            Ok(None)
        }
    }

    fn store_read<T: Path>(
        &self,
        path: &T,
        from_offset: usize,
        max_bytes: usize,
    ) -> Result<Vec<u8>, RuntimeError> {
        if let Some(node) = self.store.node_from_path(path_to_str(path)) {
            if let Some(value) = &node.value {
                todo!("This is it")
            } else {
                Err(todo!())
            }
        } else {
            Err(todo!())
        }
    }

    fn store_read_slice<T: Path>(
        &self,
        path: &T,
        from_offset: usize,
        buffer: &mut [u8],
    ) -> Result<usize, RuntimeError> {
        if let Some(node) = self.store.node_from_path(path_to_str(path)) {
            if let Some(value) = &node.value {
                todo!("This is it")
            } else {
                Err(todo!())
            }
        } else {
            Err(todo!())
        }
    }

    fn store_read_all(&self, path: &impl Path) -> Result<Vec<u8>, RuntimeError> {
        if let Some(value) = self.store.maybe_get_value(path_to_str(path)) {
            todo!()
        } else {
            Err(todo!())
        }
    }

    fn store_write<T: Path>(
        &mut self,
        path: &T,
        src: &[u8],
        at_offset: usize,
    ) -> Result<(), RuntimeError> {
        todo!()
    }

    fn store_write_all<T: Path>(
        &mut self,
        path: &T,
        src: &[u8],
    ) -> Result<(), RuntimeError> {
        todo!()
    }

    fn store_delete<T: Path>(&mut self, path: &T) -> Result<(), RuntimeError> {
        todo!()
    }

    fn store_delete_value<T: Path>(&mut self, path: &T) -> Result<(), RuntimeError> {
        self.store.delete_value(path_to_str(path));
        Ok( () )
    }

    fn store_count_subkeys<T: Path>(&self, prefix: &T) -> Result<u64, RuntimeError> {
        if let Some(node) = self.store.node_from_path(path_to_str(prefix)) {
            todo!("Check what kind of value the node has")
        } else {
            Err(todo!())
        }
    }

    fn store_move(
        &mut self,
        from_path: &impl Path,
        to_path: &impl Path,
    ) -> Result<(), RuntimeError> {
        todo!()
    }

    fn store_copy(
        &mut self,
        from_path: &impl Path,
        to_path: &impl Path,
    ) -> Result<(), RuntimeError> {
        todo!()
    }

    fn reveal_preimage(
        &self,
        hash: &[u8; PREIMAGE_HASH_SIZE],
        destination: &mut [u8],
    ) -> Result<usize, RuntimeError> {
        panic!("For the Etherlink on Risc-V we don't want to deal with pre-images")
    }

    fn reveal_dal_page(
        &self,
        published_level: i32,
        slot_index: u8,
        page_index: i16,
        destination: &mut [u8],
    ) -> Result<usize, RuntimeError> {
        panic!("For the Etherlink on Risc-V we don't want to deal with DAL")
    }

    fn reveal_dal_parameters(&self) -> RollupDalParameters {
        panic!("For the Etherlink on Risc-V we don't want to deal with DAL")
    }

    fn store_value_size(&self, path: &impl Path) -> Result<usize, RuntimeError> {
        todo!()
    }

    fn mark_for_reboot(&mut self) -> Result<(), RuntimeError> {
        panic!("No reboots for the Etherlink on Risc-V")
    }

    fn reveal_metadata(&self) -> RollupMetadata {
        todo!()
    }

    fn last_run_aborted(&self) -> Result<bool, RuntimeError> {
        todo!()
    }

    fn upgrade_failed(&self) -> Result<bool, RuntimeError> {
        panic!("For the Etherlink on Risc-V we don't want upgrades at all")
    }

    fn restart_forced(&self) -> Result<bool, RuntimeError> {
        panic!("For Etherlink on Risc-V we don't want restarts at all")
    }

    fn reboot_left(&self) -> Result<u32, RuntimeError> {
        panic!("For Etherlink on Risc-V we don't want reboots at all")
    }

    fn runtime_version(&self) -> Result<String, RuntimeError> {
        Ok("Shadow runtime for Etherlink on Risc-V".to_string())
    }
}
