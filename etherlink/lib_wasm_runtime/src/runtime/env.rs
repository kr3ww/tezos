use std::collections::VecDeque;

use wasmer::Memory;

use crate::types::{EvmTree, OCamlString, SmartRollupAddress};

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

pub struct Env {
    memory: Option<Memory>,
    inputs_buffer: InputsBuffer,
    tree: EvmTree,
    rollup_address: SmartRollupAddress,
    needs_kernel_reload: bool,
    preimages_dir: OCamlString,
}

// `Env` implementing `Send` is a requirement from Wasmer to wrap it in a `FunctionEnv`.
// This way, instances created by Wasmer are thread-safe out of the box.
//
// It turns out, we don’t need to be thread-safe because
//   - Wasmer executes WASM programs in the thread it is started
//   - We don’t have a multi-threaded kernel
//
// Sadly, there is not an alternative version of `FunctionEnv` that reflects this use case.
// Instead, we declare `Env` thread, and it is safe as long as no threads are thrown in the mix.
//
// Note: The only reason why `Env` is not thread safe is because `EvmTree` is a wrapper around an
// OCaml `Value`. But this `Value` has no reason to be garbaged collected because it always comes
// from an OCaml function calling our Rust WASM Runtime, and keeping a reference to this EVM tree
// until the WASM runtime returns.
unsafe impl Send for Env {}

impl Env {
    pub fn new(
        tree: &EvmTree,
        rollup_address: SmartRollupAddress,
        inputs_buffer: InputsBuffer,
        preimages_dir: OCamlString,
    ) -> Self {
        Env {
            memory: None,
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

    pub fn set_memory(&mut self, memory: &Memory) {
        self.memory = Some(memory.clone())
    }

    pub fn memory(&self) -> &Memory {
        self.memory.as_ref().unwrap()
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
}
