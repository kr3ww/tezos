// SPDX-FileCopyrightText: 2024 Nomadic Labs <contact@nomadic-labs.com>

use crate::{
    bindings::{self, BindingsError},
    constants::REBOOT_FLAG,
    types::{EvmTree, OCamlString, SmartRollupAddress},
};
use ocaml::Error;
use std::{collections::VecDeque, fs::File, io::Read, path::PathBuf};
use tezos_smart_rollup_core::MAX_FILE_CHUNK_SIZE;
use tezos_smart_rollup_host::{
    input::Message,
    metadata::RollupMetadata,
    path::{Path, RefPath},
    runtime::{Runtime, RuntimeError, ValueType},
    Error as HostError,
};

#[derive(Clone)]
pub struct InputsBuffer {
    inputs: VecDeque<Vec<u8>>,
    level: u32,
    next_message: u32,
}

pub struct Input {
    pub level: u32,
    pub index: u32,
    pub payload: Vec<u8>,
}

impl InputsBuffer {
    pub fn new(level: u32, inputs: Vec<OCamlString>) -> Self {
        InputsBuffer {
            inputs: inputs
                .into_iter()
                .map(|x| x.as_bytes().to_owned())
                .collect(),
            level,
            next_message: 0,
        }
    }

    pub fn next_input(&mut self) -> Option<Input> {
        self.inputs.pop_front().map(|payload| {
            let res = Input {
                level: self.level,
                index: self.next_message,
                payload,
            };
            self.next_message += 1;
            res
        })
    }
}

pub struct Host {
    inputs_buffer: InputsBuffer,
    tree: EvmTree,
    rollup_address: SmartRollupAddress,
    needs_kernel_reload: bool,
    preimages_dir: OCamlString,
}

impl Host {
    pub fn new(
        tree: &EvmTree,
        rollup_address: SmartRollupAddress,
        inputs_buffer: InputsBuffer,
        preimages_dir: OCamlString,
    ) -> Self {
        Host {
            inputs_buffer,
            tree: tree.clone(),
            rollup_address,
            needs_kernel_reload: false,
            preimages_dir,
        }
    }

    pub fn preimages_dir(&self) -> &str {
        self.preimages_dir.as_str()
    }

    pub fn request_kernel_reload(&mut self) {
        self.needs_kernel_reload = true;
    }

    pub fn needs_request_kernel(&self) -> bool {
        self.needs_kernel_reload
    }

    pub fn rollup_address(&self) -> &SmartRollupAddress {
        &self.rollup_address
    }

    pub fn tree(&self) -> &EvmTree {
        &self.tree
    }

    pub fn set_tree(&mut self, evm_tree: EvmTree) {
        self.tree = evm_tree;
    }

    pub fn write_debug(&self, msg: &[u8]) {
        print!("{}", String::from_utf8_lossy(msg))
    }

    pub fn next_input(&mut self) -> Option<Input> {
        self.inputs_buffer.next_input()
    }

    pub fn inputs_buffer(&self) -> &InputsBuffer {
        &self.inputs_buffer
    }

    pub fn reboot_requested(&mut self) -> Result<bool, Error> {
        let (reboot, evm_tree) = bindings::check_reboot_flag(&self.tree)?;
        self.tree = evm_tree;

        Ok(reboot)
    }

    pub fn create_reboot_flag(&mut self) -> Result<(), Error> {
        let (evm_tree, _) = bindings::store_write(&self.tree, REBOOT_FLAG, 0, &[])?;
        self.tree = evm_tree;

        Ok(())
    }
}
fn from_binding_error(e: BindingsError) -> RuntimeError {
    match e {
        BindingsError::HostFuncError(e) => RuntimeError::HostErr(HostError::from(e)),
        BindingsError::OCamlError(_) => {
            // Something went very wrong, we are probably in an unreachable state, which
            // deserves a panic. This will raise an exception on the OCaml side.
            unreachable!()
        }
    }
}

const REBOOT_FLAG_PATH: RefPath = RefPath::assert_from(REBOOT_FLAG.as_bytes());

impl Runtime for Host {
    fn write_output(&mut self, _from: &[u8]) -> Result<(), RuntimeError> {
        // The outbox is only useful in the context of the rollup node, in order to enable
        // withdrawal. On the EVM node side, we can just turn it into a no-op.
        Ok(())
    }

    fn write_debug(&self, msg: &str) {
        self.write_debug(msg.as_bytes())
    }

    fn read_input(&mut self) -> Result<Option<Message>, RuntimeError> {
        match self.next_input() {
            None => Ok(None),
            Some(Input {
                level,
                index,
                payload,
            }) => Ok(Some(Message::new(level, index, payload))),
        }
    }

    fn store_has<T: Path>(&self, path: &T) -> Result<Option<ValueType>, RuntimeError> {
        let res = bindings::store_has(self.tree(), path.as_bytes());

        match res.map_err(from_binding_error)? {
            0 => Ok(None),
            1 => Ok(Some(ValueType::Value)),
            2 => Ok(Some(ValueType::Subtree)),
            3 => Ok(Some(ValueType::ValueWithSubtree)),
            _ => {
                // `bindings::store_has` should never return a value that is not between 0 and 3.
                unreachable!()
            }
        }
    }

    fn store_read<T: Path>(
        &self,
        path: &T,
        from_offset: usize,
        max_bytes: usize,
    ) -> Result<Vec<u8>, RuntimeError> {
        let max_bytes = std::cmp::min(max_bytes, MAX_FILE_CHUNK_SIZE);

        let res = bindings::store_read(self.tree(), path.as_bytes(), from_offset, max_bytes)
            .map_err(from_binding_error)?;

        Ok(res.as_bytes().to_owned())
    }

    fn store_read_slice<T: Path>(
        &self,
        path: &T,
        from_offset: usize,
        buffer: &mut [u8],
    ) -> Result<usize, RuntimeError> {
        let max_bytes = std::cmp::min(buffer.len(), MAX_FILE_CHUNK_SIZE);
        let res = bindings::store_read(self.tree(), path.as_bytes(), from_offset, max_bytes)
            .map_err(from_binding_error)?;

        buffer.copy_from_slice(res.as_bytes());

        Ok(res.as_bytes().len())
    }

    fn store_read_all(&self, path: &impl Path) -> Result<Vec<u8>, RuntimeError> {
        let res = bindings::read_value(self.tree(), path.as_bytes()).map_err(from_binding_error)?;
        Ok(res.as_bytes().to_owned())
    }

    fn store_write<T: Path>(
        &mut self,
        path: &T,
        src: &[u8],
        at_offset: usize,
    ) -> Result<(), RuntimeError> {
        let (new_tree, _size) = bindings::store_write(self.tree(), path.as_bytes(), at_offset, src)
            .map_err(from_binding_error)?;
        self.set_tree(new_tree);

        Ok(())
    }

    fn store_write_all<T: Path>(&mut self, path: &T, src: &[u8]) -> Result<(), RuntimeError> {
        let new_tree = bindings::store_write_all(self.tree(), path.as_bytes(), src)
            .map_err(from_binding_error)?;
        self.set_tree(new_tree);

        Ok(())
    }

    fn store_delete<T: Path>(&mut self, path: &T) -> Result<(), RuntimeError> {
        let new_tree = bindings::store_delete(self.tree(), path.as_bytes(), false)
            .map_err(from_binding_error)?;
        self.set_tree(new_tree);

        Ok(())
    }

    fn store_delete_value<T: Path>(&mut self, path: &T) -> Result<(), RuntimeError> {
        let new_tree = bindings::store_delete(self.tree(), path.as_bytes(), true)
            .map_err(from_binding_error)?;
        self.set_tree(new_tree);

        Ok(())
    }

    fn store_count_subkeys<T: Path>(&self, prefix: &T) -> Result<u64, RuntimeError> {
        let res = bindings::store_list_size(self.tree(), prefix.as_bytes())
            .map_err(from_binding_error)?;

        Ok(res as u64)
    }

    fn store_move(
        &mut self,
        from_path: &impl Path,
        to_path: &impl Path,
    ) -> Result<(), RuntimeError> {
        let new_tree = bindings::store_move(self.tree(), from_path.as_bytes(), to_path.as_bytes())
            .map_err(from_binding_error)?;
        self.set_tree(new_tree);

        Ok(())
    }

    fn store_copy(
        &mut self,
        from_path: &impl Path,
        to_path: &impl Path,
    ) -> Result<(), RuntimeError> {
        let new_tree = bindings::store_copy(self.tree(), from_path.as_bytes(), to_path.as_bytes())
            .map_err(from_binding_error)?;
        self.set_tree(new_tree);

        Ok(())
    }

    fn reveal_preimage(
        &self,
        hash: &[u8; 33],
        destination: &mut [u8],
    ) -> Result<usize, RuntimeError> {
        let hash = hex::encode(hash);
        let mut path = PathBuf::from(self.preimages_dir());
        path.push(&hash);

        let mut file = File::open(path).unwrap();
        let metadata = file.metadata().unwrap();
        let to_read = std::cmp::min(metadata.len() as usize, destination.len());
        file.read_exact(&mut destination[..to_read])
            .expect("runtime error in reveal_preimage");

        Ok(to_read)
    }

    fn reveal_dal_page(
        &self,
        _published_level: i32,
        _slot_index: u8,
        _page_index: i16,
        _destination: &mut [u8],
    ) -> Result<usize, RuntimeError> {
        todo!()
    }

    fn reveal_dal_parameters(
        &self,
    ) -> tezos_smart_rollup_host::dal_parameters::RollupDalParameters {
        todo!()
    }

    fn store_value_size(&self, path: &impl Path) -> Result<usize, RuntimeError> {
        let res =
            bindings::store_value_size(self.tree(), path.as_bytes()).map_err(from_binding_error)?;

        Ok(res
            .try_into()
            .expect("inconsistent result from bindings::store_value_size"))
    }

    fn mark_for_reboot(&mut self) -> Result<(), RuntimeError> {
        self.store_write_all(&REBOOT_FLAG_PATH, b"")
    }

    fn reveal_metadata(&self) -> RollupMetadata {
        RollupMetadata {
            // Origination level is not used, so we give a default value
            origination_level: 0,
            raw_rollup_address: self.rollup_address().as_bytes().clone(),
        }
    }

    fn last_run_aborted(&self) -> Result<bool, RuntimeError> {
        // This function is never used, and the underlying logic is not implemented.
        unimplemented!()
    }

    fn upgrade_failed(&self) -> Result<bool, RuntimeError> {
        // This function is never used, and the underlying logic is not implemented.
        unimplemented!()
    }

    fn restart_forced(&self) -> Result<bool, RuntimeError> {
        // This function is never used, and the underlying logic is not implemented.
        unimplemented!()
    }

    fn reboot_left(&self) -> Result<u32, RuntimeError> {
        // We don’t implement the reboot counter logic, so the value in the tree will always be the
        // same.
        Ok(1001)
    }

    fn runtime_version(&self) -> Result<String, RuntimeError> {
        // This function is never used
        unimplemented!()
    }
}
