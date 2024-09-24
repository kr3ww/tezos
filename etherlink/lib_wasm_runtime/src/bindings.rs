use crate::types::{ContextHash, EvmTree, OCamlBytes};
use std::{
    error::Error,
    fmt::{Display, Formatter},
};

#[derive(Debug)]
pub enum BindingsError {
    HostFuncError(i32),
    OCamlError(ocaml::Error),
}

impl Display for BindingsError {
    fn fmt(&self, f: &mut Formatter) -> std::fmt::Result {
        match self {
            Self::HostFuncError(err) => write!(f, "host func error: {}", err),
            Self::OCamlError(err) => write!(f, "ocaml error: {:?}", err),
        }
    }
}

impl Error for BindingsError {}

#[allow(non_snake_case)]
mod ocaml_imports {
    use crate::types::{ContextHash, EvmTree, OCamlBytes};

    ocaml::import! {
        pub fn layer2_store__read_durable_value(evm_tree: EvmTree, key: &str) -> Result<OCamlBytes, isize>;
        pub fn layer2_store__mem_tree(evm_tree: EvmTree, key: &str) -> Result<bool, isize>;
        pub fn layer2_store__check_reboot_flag(evm_tree: EvmTree) -> (bool, EvmTree);

        pub fn layer2_store__store_get_hash(evm_tree: EvmTree, key: &str) -> Result<ContextHash, isize>;
        pub fn layer2_store__store_delete(evm_tree: EvmTree, key: &str, is_value: bool) -> Result<EvmTree, isize>;
        pub fn layer2_store__store_has(evm_tree: EvmTree, key: &str) -> Result<isize, isize>;
        pub fn layer2_store__store_copy(evm_tree: EvmTree, from: &str, to: &str) -> Result<EvmTree, isize>;
        pub fn layer2_store__store_move(evm_tree: EvmTree, from: &str, to: &str) -> Result<EvmTree, isize>;
        pub fn layer2_store__store_list_size(evm_tree: EvmTree, key: &str) -> Result<isize, isize>;
        pub fn layer2_store__store_value_size(evm_tree: EvmTree, key: &str) -> Result<isize, isize>;
        pub fn layer2_store__store_read(evm_tree: EvmTree, key: &str, offset: usize, num_bytes: usize) -> Result<OCamlBytes, isize>;
        pub fn layer2_store__store_write(evm_tree: EvmTree, key: &str, offset: usize, bytes: &[u8]) -> Result<(EvmTree, isize), isize>;
    }
}

fn gc() -> ocaml::Runtime {
    ocaml::Runtime::init()
}

pub fn store_get_hash(evm_tree: &EvmTree, key: &str) -> Result<ContextHash, BindingsError> {
    let res = unsafe {
        ocaml_imports::layer2_store__store_get_hash(&gc(), evm_tree.clone(), key)
            .map_err(BindingsError::OCamlError)?
    };

    res.map_err(|i| BindingsError::HostFuncError(i as i32))
}

pub fn read_value(evm_tree: &EvmTree, key: &str) -> Result<OCamlBytes, BindingsError> {
    let code = unsafe {
        ocaml_imports::layer2_store__read_durable_value(&gc(), evm_tree.clone(), key)
            .map_err(BindingsError::OCamlError)?
    };

    code.map_err(|i| BindingsError::HostFuncError(i as i32))
}

pub fn mem_tree(evm_tree: &EvmTree, key: &str) -> Result<bool, BindingsError> {
    let mem = unsafe {
        ocaml_imports::layer2_store__mem_tree(&gc(), evm_tree.clone(), key)
            .map_err(BindingsError::OCamlError)?
    };

    mem.map_err(|i| BindingsError::HostFuncError(i as i32))
}

pub fn store_has(evm_tree: &EvmTree, key: &str) -> Result<isize, BindingsError> {
    let mem = unsafe {
        ocaml_imports::layer2_store__store_has(&gc(), evm_tree.clone(), key)
            .map_err(BindingsError::OCamlError)?
    };

    mem.map_err(|i| BindingsError::HostFuncError(i as i32))
}

pub fn store_delete(
    evm_tree: &EvmTree,
    key: &str,
    is_value: bool,
) -> Result<EvmTree, BindingsError> {
    let mem = unsafe {
        ocaml_imports::layer2_store__store_delete(&gc(), evm_tree.clone(), key, is_value)
            .map_err(BindingsError::OCamlError)?
    };

    mem.map_err(|i| BindingsError::HostFuncError(i as i32))
}

pub fn store_copy(evm_tree: &EvmTree, from: &str, to: &str) -> Result<EvmTree, BindingsError> {
    let res = unsafe {
        ocaml_imports::layer2_store__store_copy(&gc(), evm_tree.clone(), from, to)
            .map_err(BindingsError::OCamlError)?
    };

    res.map_err(|i| BindingsError::HostFuncError(i as i32))
}

pub fn store_move(evm_tree: &EvmTree, from: &str, to: &str) -> Result<EvmTree, BindingsError> {
    let res = unsafe {
        ocaml_imports::layer2_store__store_copy(&gc(), evm_tree.clone(), from, to)
            .map_err(BindingsError::OCamlError)?
    };

    res.map_err(|i| BindingsError::HostFuncError(i as i32))
}

pub fn store_list_size(evm_tree: &EvmTree, key: &str) -> Result<isize, BindingsError> {
    let res = unsafe {
        ocaml_imports::layer2_store__store_list_size(&gc(), evm_tree.clone(), key)
            .map_err(BindingsError::OCamlError)?
    };

    res.map_err(|i| BindingsError::HostFuncError(i as i32))
}

pub fn store_value_size(evm_tree: &EvmTree, key: &str) -> Result<isize, BindingsError> {
    let res = unsafe {
        ocaml_imports::layer2_store__store_value_size(&gc(), evm_tree.clone(), key)
            .map_err(BindingsError::OCamlError)?
    };

    res.map_err(|i| BindingsError::HostFuncError(i as i32))
}

pub fn store_read(
    evm_tree: &EvmTree,
    key: &str,
    offset: usize,
    num_bytes: usize,
) -> Result<OCamlBytes, BindingsError> {
    let res = unsafe {
        ocaml_imports::layer2_store__store_read(&gc(), evm_tree.clone(), key, offset, num_bytes)
            .map_err(BindingsError::OCamlError)?
    };

    res.map_err(|i| BindingsError::HostFuncError(i as i32))
}

pub fn store_write(
    evm_tree: &EvmTree,
    key: &str,
    offset: usize,
    bytes: &[u8],
) -> Result<(EvmTree, isize), BindingsError> {
    let res = unsafe {
        ocaml_imports::layer2_store__store_write(&gc(), evm_tree.clone(), key, offset, bytes)
            .map_err(BindingsError::OCamlError)?
    };

    res.map_err(|i| BindingsError::HostFuncError(i as i32))
}

pub fn check_reboot_flag(evm_tree: &EvmTree) -> Result<(bool, EvmTree), BindingsError> {
    unsafe {
        ocaml_imports::layer2_store__check_reboot_flag(&gc(), evm_tree.clone())
            .map_err(BindingsError::OCamlError)
    }
}
