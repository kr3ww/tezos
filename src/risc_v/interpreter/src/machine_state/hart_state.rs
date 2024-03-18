use crate::{
    machine_state::{
        bus::Address,
        csregisters::{self, xstatus, CSRegister},
        mode::{self, Mode, TrapMode},
        registers,
    },
    state_backend::{self as backend, Atom, Cell},
    traps::TrapContext,
};

/// RISC-V hart state
pub struct HartState<M: backend::Manager> {
    /// Integer registers
    pub xregisters: registers::XRegisters<M>,

    /// Floating-point number registers
    pub fregisters: registers::FRegisters<M>,

    /// Control and state registers
    pub csregisters: csregisters::CSRegisters<M>,

    /// Current running mode of hart
    pub mode: mode::ModeCell<M>,

    /// Program counter
    pub pc: Cell<Address, M>,
}

/// Layout of [HartState]
pub type HartStateLayout = (
    registers::XRegistersLayout,
    registers::FRegistersLayout,
    csregisters::CSRegistersLayout,
    mode::ModeLayout,
    Atom<Address>, // Program counter layout
);

impl<M: backend::Manager> HartState<M> {
    /// Bind the hart state to the given allocated space.
    pub fn bind(space: backend::AllocatedOf<HartStateLayout, M>) -> Self {
        Self {
            xregisters: registers::XRegisters::bind(space.0),
            fregisters: registers::FRegisters::bind(space.1),
            csregisters: csregisters::CSRegisters::bind(space.2),
            mode: mode::ModeCell::bind(space.3),
            pc: Cell::bind(space.4),
        }
    }

    /// Reset the hart state.
    pub fn reset(&mut self, pc: Address) {
        self.xregisters.reset();
        self.fregisters.reset();
        self.csregisters.reset();
        self.mode.reset();
        self.pc.write(pc);
    }

    /// Given a trap source and a return address, take a trap on the machine.
    pub fn take_trap<TC: TrapContext>(&mut self, trap_source: TC, return_pc: u64) -> u64 {
        self.take_trap_from_mode(trap_source, self.mode.read(), return_pc)
    }

    /// Given a trap source, a return address and a mode to trap from, take a
    /// trap on the machine.
    pub fn take_trap_from_mode<TC: TrapContext>(
        &mut self,
        trap_source: TC,
        current_mode: Mode,
        return_pc: Address,
    ) -> Address {
        match self.csregisters.get_trap_mode(&trap_source, current_mode) {
            TrapMode::Supervisor => {
                // TODO: Investigate why rvemu for some instructions sets pc + 4
                // Set SEPC to current PC
                self.csregisters.write(CSRegister::sepc, return_pc);

                // Set SCAUSE
                self.csregisters
                    .write(CSRegister::scause, trap_source.xcause());

                // Set STVAL (Supervisor trap value)
                self.csregisters
                    .write(CSRegister::stval, trap_source.xtval());

                let mstatus = self.csregisters.read(CSRegister::mstatus);

                // Set SPIE to current SIE value in mstatus
                let sie_bit = xstatus::get_SIE(mstatus);
                let mstatus = xstatus::set_SPIE(mstatus, sie_bit);

                // Set SIE to 0 (Disable supervisor interrupt-enable bit)
                let mstatus = xstatus::set_SIE(mstatus, false);

                // Set SPP with current mode
                let mstatus = xstatus::set_SPP(
                    mstatus,
                    match current_mode {
                        Mode::User => xstatus::SPPValue::User,
                        Mode::Supervisor => xstatus::SPPValue::Supervisor,
                        _ => unreachable!("Trapping to S-mode from Machine mode should already be an Environment Exception"),
                    },
                );

                self.csregisters.write(CSRegister::mstatus, mstatus);
                self.mode.write(Mode::Supervisor);

                trap_source.trap_handler_address(self.csregisters.read(CSRegister::stvec))
            }

            TrapMode::Machine => {
                // Set MEPC to current pc
                self.csregisters.write(CSRegister::mepc, return_pc);

                // Set MCAUSE
                self.csregisters
                    .write(CSRegister::mcause, trap_source.xcause());

                // Set MTVAL (Machine trap value)
                self.csregisters
                    .write(CSRegister::mtval, trap_source.xtval());

                let mstatus = self.csregisters.read(CSRegister::mstatus);
                // Set MPIE to current MIE value in mstatus
                let mie_bit = xstatus::get_MIE(mstatus);
                let mstatus = xstatus::set_MPIE(mstatus, mie_bit);

                // Set MIE to 0 (Disable machine interrupt-enable bit)
                let mstatus = xstatus::set_MIE(mstatus, false);

                // Set MPP with current mode
                let mstatus = xstatus::set_MPP(
                    mstatus,
                    match current_mode {
                        Mode::User => xstatus::MPPValue::User,
                        Mode::Supervisor => xstatus::MPPValue::Supervisor,
                        Mode::Machine => xstatus::MPPValue::Machine,
                    },
                );

                self.csregisters.write(CSRegister::mstatus, mstatus);
                self.mode.write(Mode::Machine);

                trap_source.trap_handler_address(self.csregisters.read(CSRegister::mtvec))
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use crate::{
        backend_test,
        machine_state::hart_state::{HartState, HartStateLayout},
        state_backend::tests::test_determinism,
    };

    backend_test!(test_hart_state_reset, F, {
        proptest::proptest!(|(pc: u64)| {
            test_determinism::<F, HartStateLayout, _>(|space| {
                let mut hart = HartState::bind(space);
                hart.reset(pc);
            });
        });
    });
}
