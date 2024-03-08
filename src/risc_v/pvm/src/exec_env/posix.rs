// SPDX-FileCopyrightText: 2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

use super::{EcallOutcome, ExecutionEnvironment, ExecutionEnvironmentState};
use risc_v_interpreter::{
    machine_state::{bus::main_memory::MainMemoryLayout, MachineState},
    state_backend::{AllocatedOf, Atom, Cell, Manager},
};

/// Posix execution environment
pub enum Posix {}

impl ExecutionEnvironment for Posix {
    type Layout = (Atom<u8>, Atom<u64>);

    type State<M: Manager> = PosixState<M>;
}

/// Posix execution environment state
pub struct PosixState<M: Manager> {
    exited: Cell<u8, M>,
    code: Cell<u64, M>,
}

impl<M: Manager> PosixState<M> {
    /// Has an exit been requested? If so, return the exit code.
    pub fn exited(&self) -> Option<u64> {
        (self.exited.read() > 0).then(|| self.code.read())
    }
}

impl<M: Manager> ExecutionEnvironmentState<M> for PosixState<M> {
    type ExecutionEnvironment = Posix;

    fn bind(space: AllocatedOf<<Posix as ExecutionEnvironment>::Layout, M>) -> Self {
        Self {
            exited: space.0,
            code: space.1,
        }
    }

    fn reset(&mut self) {
        self.exited.write(0);
        self.code.write(0);
    }

    fn handle_call<ML: MainMemoryLayout>(
        &mut self,
        _machine: &mut MachineState<ML, M>,
    ) -> EcallOutcome {
        if self.exited().is_some() {
            return EcallOutcome::Fatal;
        }

        EcallOutcome::Handled {
            continue_eval: false,
        }
    }
}
