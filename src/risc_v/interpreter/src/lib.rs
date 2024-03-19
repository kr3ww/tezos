// SPDX-FileCopyrightText: 2024 Nomadic Labs <contact@nomadic-labs.com>
// SPDX-FileCopyrightText: 2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

pub mod devicetree;
pub mod exec_env;
mod interpreter;
pub mod machine_state;
pub mod parser;
pub mod program;
pub mod state_backend;
pub mod traps;

use crate::{
    machine_state::{
        bus::main_memory::M1G, mode, registers::XRegister, MachineError, MachineState,
        MachineStateLayout, StepManyResult,
    },
    program::Program,
    state_backend::{
        memory_backend::{InMemoryBackend, SliceManager},
        Backend, Layout,
    },
    traps::EnvironException,
};
use derive_more::{Error, From};
use exec_env::{
    posix::{Posix, PosixState},
    ExecutionEnvironment, ExecutionEnvironmentState,
};
use std::collections::BTreeMap;
use InterpreterResult::*;

type StateLayout = (
    <Posix as ExecutionEnvironment>::Layout,
    MachineStateLayout<M1G>,
);

pub struct Interpreter<'a> {
    posix_state: PosixState<SliceManager<'a>>,
    machine_state: MachineState<M1G, SliceManager<'a>>,
    steps: usize,
}

#[derive(Debug)]
pub enum InterpreterResult {
    /// Execution has not finished. Returns the number of steps executed.
    Running(usize),
    /// Program exited. Returns exit code and number of steps executed.
    Exit { code: usize, steps: usize },
    /// Execution finished because an unhandled environment exception has been thrown.
    /// Returns exception and number of steps executed.
    Exception(EnvironException, usize),
}

#[derive(Debug, From, Error, derive_more::Display)]
pub enum InterpreterError {
    KernelLoadingError(kernel_loader::Error),
    MachineError(MachineError),
}

impl<'a> Interpreter<'a> {
    /// In order to create an [Interpreter], a memory backend must first be generated.
    /// Currently, the size of the main memory to be allocated is fixed at 1GB.
    pub fn create_backend() -> InMemoryBackend<StateLayout> {
        InMemoryBackend::<StateLayout>::new().0
    }

    // fn init(backend: &'a mut InMemoryBackend<StateLayout>) -> MachineState<M1G, SliceManager<'a>> {
    //     let alloc = backend.allocate(StateLayout::placed().into_location());
    //     MachineState::<M1G, SliceManager<'a>>::bind(alloc.1)
    // }

    /// Initialise an interpreter with a given [program], starting execution in [mode].
    /// An initial ramdisk can also optionally be passed.
    pub fn new(
        backend: &'a mut InMemoryBackend<StateLayout>,
        program: &[u8],
        initrd: Option<&[u8]>,
        mode: mode::Mode,
    ) -> Result<Self, InterpreterError> {
        let alloc = backend.allocate(StateLayout::placed().into_location());

        let mut posix_state = PosixState::bind(alloc.0);
        posix_state.set_exit_mode(mode);

        let mut machine_state = MachineState::<M1G, SliceManager<'a>>::bind(alloc.1);
        let elf_program = Program::<M1G>::from_elf(program)?;
        machine_state.setup_boot(&elf_program, initrd, mode)?;

        Ok(Self {
            posix_state,
            machine_state,
            steps: 0,
        })
    }

    fn handle_step_result(&mut self, result: StepManyResult, max: usize) -> InterpreterResult {
        self.steps += result.steps;

        match result.exception {
            Some(exc) => match self.posix_state.handle_call(&mut self.machine_state, exc) {
                exec_env::EcallOutcome::Fatal => Exception(exc, self.steps),
                exec_env::EcallOutcome::Handled { continue_eval } => {
                    self.steps = self.steps.saturating_add(1);
                    let steps_left = max.saturating_sub(result.steps);
                    if let Some(code) = self.posix_state.exit_code() {
                        Exit {
                            code: code as usize,
                            steps: self.steps,
                        }
                    } else if continue_eval && steps_left > 0 {
                        self.run(steps_left)
                    } else {
                        Running(self.steps)
                    }
                }
            },

            None => Running(self.steps),
        }
    }

    pub fn run(&mut self, max: usize) -> InterpreterResult {
        let result = self.machine_state.step_many(max, |_| true);
        eprintln!("> {result:?}");
        self.handle_step_result(result, max)
    }

    pub fn step_many<F>(&mut self, max: usize, should_continue: F) -> InterpreterResult
    where
        F: FnMut(&MachineState<M1G, SliceManager<'a>>) -> bool,
    {
        let result = self.machine_state.step_many(max, should_continue);
        eprintln!("> {result:?}");
        self.handle_step_result(result, max)
    }

    pub fn read_register(&self, reg: XRegister) -> u64 {
        self.machine_state.hart.xregisters.read(reg)
    }

    pub fn read_pc(&self) -> u64 {
        self.machine_state.hart.pc.read()
    }
}

/// Debugger-specific functions
impl<'a> Interpreter<'a> {
    /// Initialise an interpreter with a given [program], starting execution in [mode].
    /// An initial ramdisk can also optionally be passed. Returns both the interpreter
    /// and the fully parsed program.
    pub fn new_with_parsed_program(
        backend: &'a mut InMemoryBackend<StateLayout>,
        program: &[u8],
        initrd: Option<&[u8]>,
        mode: mode::Mode,
    ) -> Result<(Self, BTreeMap<u64, String>), InterpreterError> {
        let me = Self::new(backend, program, initrd, mode)?;
        let elf_program = Program::<M1G>::from_elf(program)?;
        Ok((me, elf_program.parsed()))
    }
}

// TODO: remove after updating OCaml bindings
pub fn add(left: usize, right: usize) -> usize {
    left + right
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn it_works() {
        let result = add(2, 2);
        assert_eq!(result, 4);
    }
}
