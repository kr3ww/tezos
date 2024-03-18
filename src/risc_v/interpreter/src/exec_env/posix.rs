// SPDX-FileCopyrightText: 2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

use super::{EcallOutcome, ExecutionEnvironment, ExecutionEnvironmentState};
use crate::{
    machine_state::{
        bus::main_memory::MainMemoryLayout,
        mode::{Mode, ModeCell, ModeLayout, TrapMode},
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
    type Layout = (Atom<u8>, Atom<u64>, ModeLayout);

    type State<M: Manager> = PosixState<M>;
}

/// Posix execution environment state
pub struct PosixState<M: Manager> {
    exited: Cell<u8, M>,
    code: Cell<u64, M>,
    mode: ModeCell<M>,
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

    /// Configures the mode at which we emulate the POSIX supervisor.
    pub fn set_emulate_mode(&mut self, mode: Mode) {
        self.mode.write(mode);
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
            mode: ModeCell::bind(space.2),
        }
    }

    fn reset(&mut self) {
        self.exited.write(0);
        self.code.write(0);
        self.mode.write(Mode::Machine);
    }

    fn handle_call<ML: MainMemoryLayout>(
        &mut self,
        machine: &mut MachineState<ML, M>,
        env_exception: EnvironException,
    ) -> EcallOutcome {
        eprintln!("> handle_ecall: {env_exception:?}");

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

        eprintln!("> {source_exception:?} {source_mode:?} {trap_mode:?} {trap_handler:x}");

        let posix_mode = self.mode.read();

        // Check if we need to contain this trap instead.
        let contain = match (source_mode, trap_mode, trap_handler) {
            // If we're emulating at a certain level, all traps into that level
            // must not be contained
            (_, target_mode, _) if target_mode.as_mode() >= posix_mode => false,

            // Skipping a privilege level
            (Mode::User, TrapMode::Machine, _) => false,

            // Calling out from the machine level
            (Mode::Machine, _, _) => false,

            // When no handler exists in M
            (_, TrapMode::Machine, 0) => false,

            (_, _, _) => true,
        };

        if contain {
            eprintln!("> containing trap");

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
