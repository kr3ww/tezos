// SPDX-FileCopyrightText: 2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

use super::{EcallOutcome, ExecutionEnvironment, ExecutionEnvironmentState};
use crate::{
    machine_state::{
        bus::main_memory::MainMemoryLayout,
        mode::{Mode, TrapMode},
        registers::{a0, a7},
        MachineState,
    },
    parser::instruction::Instr,
    state_backend::{AllocatedOf, Atom, Cell, Manager},
    traps::EnvironException,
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
    /// If an exit has been requested, return the exit code.
    #[allow(dead_code)]
    pub fn exit_code(&self) -> Option<u64> {
        self.exited().then(|| self.code.read())
    }

    /// Has an exit been requested?
    pub fn exited(&self) -> bool {
        self.exited.read() > 0
    }
}

impl<M> ExecutionEnvironmentState<M> for PosixState<M>
where
    M: Manager,
{
    type ExecutionEnvironment = Posix;

    fn bind(
        space: AllocatedOf<<Self::ExecutionEnvironment as ExecutionEnvironment>::Layout, M>,
    ) -> Self {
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
        machine: &mut MachineState<ML, M>,
        env_exception: EnvironException,
    ) -> EcallOutcome {
        if self.exited() {
            // Can't exit twice
            return EcallOutcome::Fatal;
        }

        let source_exception = env_exception.as_exception();
        let source_mode = match env_exception {
            EnvironException::EnvCallFromUMode => Mode::User,
            EnvironException::EnvCallFromSMode => Mode::Supervisor,
            EnvironException::EnvCallFromMMode => Mode::Machine,
        };
        let trap_mode = machine
            .hart
            .csregisters
            .get_trap_mode(&source_exception, source_mode);
        let trap_handler = machine
            .hart
            .csregisters
            .get_trap_handler(&source_exception, trap_mode);

        // We don't want to handle the environment exceptions if either we're:
        //   - trapping to M mode and a trap handler has been configured
        //   - trapping to S mode (because it's delegated)
        if !(trap_mode == TrapMode::Machine && trap_handler == 0) {
            let return_pc = machine.hart.pc.read().saturating_add(Instr::Ecall.width());
            let new_pc = machine.hart.take_trap(source_exception, return_pc);
            machine.hart.pc.write(new_pc);

            return EcallOutcome::Handled {
                continue_eval: true,
            };
        }

        let syscall_number = machine.hart.xregisters.read(a7);
        match syscall_number {
            // Exit
            93 => {
                let exited = self.exited.read();
                self.exited.write(exited.saturating_add(1));

                let code = machine.hart.xregisters.read(a0);
                self.code.write(code);

                EcallOutcome::Handled {
                    continue_eval: false,
                }
            }

            // Unimplemented
            _ => EcallOutcome::Fatal,
        }
    }
}
