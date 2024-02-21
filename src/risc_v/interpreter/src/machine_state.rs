// SPDX-FileCopyrightText: 2023 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

#![deny(rustdoc::broken_intra_doc_links)]

pub mod bus;
pub mod csregisters;
pub mod hart_state;
pub mod mode;
pub mod registers;

#[cfg(test)]
extern crate proptest;

use self::{
    bus::{Addressable, OutOfBounds},
    hart_state::{HartState, HartStateLayout},
};
use crate::{
    parser::{instruction::Instr, parse},
    program::Program,
    state_backend as backend,
};
use bus::{main_memory, Address, Bus};

/// RISC-V Exceptions (also known as synchronous exceptions)
#[derive(PartialEq, Eq, thiserror::Error, strum::Display, Debug)]
pub enum Exception {
    InstructionAccessFault,
    IllegalInstruction,
    Breakpoint,
    LoadAccessFault,
    StoreAccessFault,
    EnvCallFromUMode,
    EnvCallFromSMode,
    EnvCallFromMMode,
}

/// RISC-V Interrupts (also known as asynchronous exceptions)
#[derive(PartialEq, Eq, thiserror::Error, strum::Display, Debug)]
pub enum Interrupt {
    SupervisorSoftware,
    MachineSoftware,
    SupervisorTimer,
    MachineTimer,
    SupervisorExternal,
    MachineExternal,
}

/// Layout for the machine state
pub type MachineStateLayout<ML> = (HartStateLayout, bus::BusLayout<ML>);

/// Machine state
pub struct MachineState<ML: main_memory::MainMemoryLayout, M: backend::Manager> {
    pub hart: HartState<M>,
    pub bus: Bus<ML, M>,
}

/// Enum used to store the result of a successfully executed instruction
enum InstrResult {
    /// Result of instructions which move pc (e.g. jal / branch)
    JumpAddr(Address),
    /// Width of instruction to advance pc with
    UpdatePC(u64),
}

/// Runs an R-type instruction over [`XRegisters`]
macro_rules! run_r_type_instr {
    ($state: ident, $instr: ident, $args: ident, $run_fn: ident) => {{
        $state
            .hart
            .xregisters
            .$run_fn($args.rs1, $args.rs2, $args.rd);
        Ok(UpdatePC($instr.width()))
    }};
}

/// Runs an I-type instruction over [`XRegisters`]
macro_rules! run_i_type_instr {
    ($state: ident, $instr: ident, $args: ident, $run_fn: ident) => {{
        $state
            .hart
            .xregisters
            .$run_fn($args.imm, $args.rs1, $args.rd);
        Ok(UpdatePC($instr.width()))
    }};
}

impl<ML: main_memory::MainMemoryLayout, M: backend::Manager> MachineState<ML, M> {
    /// Bind the machine state to the given allocated space.
    pub fn bind(space: backend::AllocatedOf<MachineStateLayout<ML>, M>) -> Self {
        Self {
            hart: HartState::bind(space.0),
            bus: Bus::bind(space.1),
        }
    }

    /// Reset the machine state.
    pub fn reset(&mut self) {
        self.hart.reset(bus::start_of_main_memory::<ML>());
        self.bus.reset();
    }

    /// Fetch instruction from the address given by program counter
    fn fetch_instr(&self, pc: Address) -> Result<Instr, OutOfBounds> {
        // An improvement might be to read 4 bytes at once
        // and provide the second half in the lambda,
        // but maybe those bytes are inaccessible / will trigger an exception
        let half_instr: u16 = self.bus.read(pc)?;
        parse(half_instr, || self.bus.read(pc + 2))
    }

    /// Advance [`MachineState`] by executing an [`Instr`]
    fn run_instr(&mut self, instr: Instr) -> Result<InstrResult, Exception> {
        use InstrResult::{JumpAddr, UpdatePC};

        match instr {
            // RV64I R-type instructions
            Instr::Add(args) => run_r_type_instr!(self, instr, args, run_add),
            Instr::Sub(args) => run_r_type_instr!(self, instr, args, run_sub),
            Instr::Xor(args) => run_r_type_instr!(self, instr, args, run_xor),
            Instr::Or(args) => run_r_type_instr!(self, instr, args, run_or),
            Instr::And(args) => run_r_type_instr!(self, instr, args, run_and),
            Instr::Sll(args) => run_r_type_instr!(self, instr, args, run_sll),
            Instr::Srl(args) => run_r_type_instr!(self, instr, args, run_srl),
            Instr::Sra(args) => run_r_type_instr!(self, instr, args, run_sra),
            Instr::Slt(args) => run_r_type_instr!(self, instr, args, run_slt),
            Instr::Sltu(args) => run_r_type_instr!(self, instr, args, run_sltu),
            Instr::Addw(args) => run_r_type_instr!(self, instr, args, run_addw),
            Instr::Subw(args) => run_r_type_instr!(self, instr, args, run_subw),
            Instr::Sllw(args) => run_r_type_instr!(self, instr, args, run_sllw),
            Instr::Srlw(args) => run_r_type_instr!(self, instr, args, run_srlw),
            Instr::Sraw(args) => run_r_type_instr!(self, instr, args, run_sraw),

            // RV64I I-type instructions
            Instr::Addi(args) => run_i_type_instr!(self, instr, args, run_addi),
            Instr::Addiw(args) => run_i_type_instr!(self, instr, args, run_addiw),
            Instr::Xori(args) => run_i_type_instr!(self, instr, args, run_xori),
            Instr::Ori(args) => run_i_type_instr!(self, instr, args, run_ori),
            Instr::Andi(args) => run_i_type_instr!(self, instr, args, run_andi),
            Instr::Slli(args) => run_i_type_instr!(self, instr, args, run_slli),
            Instr::Srli(args) => run_i_type_instr!(self, instr, args, run_srli),
            Instr::Srai(args) => run_i_type_instr!(self, instr, args, run_srai),
            Instr::Slliw(args) => run_i_type_instr!(self, instr, args, run_slliw),
            Instr::Srliw(args) => run_i_type_instr!(self, instr, args, run_srliw),
            Instr::Sraiw(args) => run_i_type_instr!(self, instr, args, run_sraiw),
            Instr::Slti(args) => run_i_type_instr!(self, instr, args, run_slti),
            Instr::Sltiu(args) => run_i_type_instr!(self, instr, args, run_sltiu),
            Instr::Lb(args) => self
                .run_lb(args.imm, args.rs1, args.rd)
                .map(|_| UpdatePC(instr.width())),
            Instr::Lh(args) => self
                .run_sb(args.imm, args.rs1, args.rd)
                .map(|_| UpdatePC(instr.width())),
            Instr::Lw(args) => self
                .run_lw(args.imm, args.rs1, args.rd)
                .map(|_| UpdatePC(instr.width())),
            Instr::Lbu(args) => self
                .run_lbu(args.imm, args.rs1, args.rd)
                .map(|_| UpdatePC(instr.width())),
            Instr::Lhu(args) => self
                .run_lhu(args.imm, args.rs1, args.rd)
                .map(|_| UpdatePC(instr.width())),
            Instr::Lwu(args) => self
                .run_lwu(args.imm, args.rs1, args.rd)
                .map(|_| UpdatePC(instr.width())),
            Instr::Ld(args) => self
                .run_ld(args.imm, args.rs1, args.rd)
                .map(|_| UpdatePC(instr.width())),
            Instr::Fence(args) => {
                self.run_fence(args.pred, args.succ);
                Ok(UpdatePC(instr.width()))
            }
            Instr::FenceTso(_args) => unimplemented!("Fence in TSO mode not implemented"),
            Instr::Ecall => Err(self.hart.run_ecall()),
            Instr::Ebreak => todo!(),

            // RV64I S-type instructions
            Instr::Sb(args) => self
                .run_sb(args.imm, args.rs1, args.rs2)
                .map(|_| UpdatePC(instr.width())),
            Instr::Sh(args) => self
                .run_sh(args.imm, args.rs1, args.rs2)
                .map(|_| UpdatePC(instr.width())),
            Instr::Sw(args) => self
                .run_sw(args.imm, args.rs1, args.rs2)
                .map(|_| UpdatePC(instr.width())),
            Instr::Sd(args) => self
                .run_sd(args.imm, args.rs1, args.rs2)
                .map(|_| UpdatePC(instr.width())),

            // RV64I B-type instructions
            Instr::Beq(args) => Ok(JumpAddr(self.hart.run_beq(args.imm, args.rs1, args.rs2))),
            Instr::Bne(args) => Ok(JumpAddr(self.hart.run_bne(args.imm, args.rs1, args.rs2))),
            Instr::Blt(args) => Ok(JumpAddr(self.hart.run_blt(args.imm, args.rs1, args.rs2))),
            Instr::Bge(args) => Ok(JumpAddr(self.hart.run_bge(args.imm, args.rs1, args.rs2))),
            Instr::Bltu(args) => Ok(JumpAddr(self.hart.run_bltu(args.imm, args.rs1, args.rs2))),
            Instr::Bgeu(args) => Ok(JumpAddr(self.hart.run_bgeu(args.imm, args.rs1, args.rs2))),

            // RV64I U-type instructions
            Instr::Lui(args) => {
                self.hart.xregisters.run_lui(args.imm, args.rd);
                Ok(UpdatePC(instr.width()))
            }
            Instr::Auipc(args) => {
                self.hart.run_auipc(args.imm, args.rd);
                Ok(UpdatePC(instr.width()))
            }

            // RV64I jump instructions
            Instr::Jal(args) => Ok(JumpAddr(self.hart.run_jal(args.imm, args.rd))),
            Instr::Jalr(args) => Ok(JumpAddr(self.hart.run_jalr(args.imm, args.rs1, args.rd))),

            // Zicsr instructions
            Instr::Csrrw(args) => self
                .hart
                .run_csrrw(args.csr, args.rs1, args.rd)
                .map(|_| JumpAddr(instr.width())),
            Instr::Csrrs(args) => self
                .hart
                .run_csrrs(args.csr, args.rs1, args.rd)
                .map(|_| JumpAddr(instr.width())),
            Instr::Csrrc(args) => self
                .hart
                .run_csrrc(args.csr, args.rs1, args.rd)
                .map(|_| JumpAddr(instr.width())),
            Instr::Csrrwi(args) => self
                .hart
                .run_csrrwi(args.csr, args.imm as u64, args.rd)
                .map(|_| JumpAddr(instr.width())),
            Instr::Csrrsi(args) => self
                .hart
                .run_csrrsi(args.csr, args.imm as u64, args.rd)
                .map(|_| JumpAddr(instr.width())),
            Instr::Csrrci(args) => self
                .hart
                .run_csrrci(args.csr, args.imm as u64, args.rd)
                .map(|_| JumpAddr(instr.width())),

            // Privileged instructions
            Instr::Mret => self.hart.run_mret().map(JumpAddr),
            Instr::Sret => self.hart.run_sret().map(JumpAddr),
            Instr::Mnret => unimplemented!("MNRET not implemented"),

            Instr::Unknown { instr: _ } => Err(Exception::IllegalInstruction),
            Instr::UnknownCompressed { instr: _ } => Err(Exception::IllegalInstruction),
        }
    }

    /// Return the current interrupt (with highest priority) to be handled
    /// or None if there isn't any available
    fn get_interrupt(&self) -> Option<Interrupt> {
        // TODO: https://gitlab.com/tezos/tezos/-/issues/7009
        None
    }

    /// Handle interrupts (also known as asynchronous exceptions)
    /// by taking a trap if an interrupt is available
    fn trap_interrupt(&self, _i: Interrupt) {
        // TODO: https://gitlab.com/tezos/tezos/-/issues/7009
    }

    /// Handle the [`Exception`] if one was risen during execution
    /// of an instruction (also known as synchronous exception) by taking a trap
    fn trap_exception(&mut self, _e: Exception) {
        // TODO: https://gitlab.com/tezos/tezos/-/issues/7010
        todo!("Trap handling for synchronous exception not implemented")
    }

    /// Handle a pending [`Interrupt`] if available and then
    /// fetch & run one [`Instr`] possibly handling a raised [`Exception`]
    pub fn step(&mut self) {
        // Trap for an interrupt if one is available to be handled
        if let Some(i) = self.get_interrupt() {
            self.trap_interrupt(i)
        }

        // Transform out of bounds instruction fetch to RISC-V exception
        let curr_pc = self.hart.pc.read();
        let result = self
            .fetch_instr(curr_pc)
            .map_err(|_: OutOfBounds| Exception::InstructionAccessFault);

        // Run instruction
        let result = result.and_then(|instr| self.run_instr(instr));

        // Handle side-effects: update pc or handle exception
        match result {
            // Start the trap procedure
            Err(exception) => self.trap_exception(exception),
            // The instruction updated the pc address
            Ok(InstrResult::JumpAddr(address)) => self.hart.pc.write(address),
            // The instruction did not update the pc address
            Ok(InstrResult::UpdatePC(width)) => self.hart.pc.write(curr_pc + width),
        }
    }

    /// Perform at most `max` instructions. Returns the actual number of
    /// instructions that have been performed.
    pub fn step_many<F: FnMut(&Self) -> bool>(
        &mut self,
        max: usize,
        mut should_continue: F,
    ) -> usize {
        let mut steps_done = 0;

        while steps_done < max && should_continue(self) {
            self.step();
            steps_done += 1;
        }

        steps_done
    }

    /// Install a program and set the program counter to its start.
    pub fn setup_boot(&mut self, program: &Program<ML>) -> Result<(), MachineError> {
        // Write program to main memory and point the PC at its start
        for (addr, data) in program.segments.iter() {
            self.bus.write_all(*addr, data)?;
        }
        self.hart.pc.write(program.entrypoint);

        // Set booting Hart ID (a0) to 0
        self.hart.xregisters.write(registers::a0, 0);

        // TODO: https://gitlab.com/tezos/tezos/-/issues/6941
        // Write device tree
        let dtb_addr = program
            .segments
            .iter()
            .map(|(base, data)| base + data.len() as Address)
            .max()
            .unwrap_or(bus::start_of_main_memory::<ML>());

        // Point DTB boot argument (a1) at the written device tree
        self.hart.xregisters.write(registers::a1, dtb_addr);

        // Start in supervisor mode
        self.hart.mode.write(mode::Mode::Supervisor);

        // Make sure to forward all exceptions and interrupts to supervisor mode
        self.hart
            .csregisters
            .write(csregisters::CSRegister::medeleg, !0);
        self.hart
            .csregisters
            .write(csregisters::CSRegister::mideleg, !0);

        Ok(())
    }
}

/// Errors that occur from interacting with the [MachineState]
#[derive(Debug, Clone, derive_more::From)]
pub enum MachineError {
    AddressError(OutOfBounds),
}

#[cfg(test)]
mod tests {
    use super::{
        backend::tests::{test_determinism, ManagerFor},
        bus,
        bus::main_memory::tests::T1K,
        MachineState, MachineStateLayout,
    };
    use crate::{
        backend_test, create_backend, create_state,
        machine_state::registers::{a1, a2, t0, t2},
    };
    use proptest::{prop_assert_eq, proptest};

    backend_test!(test_machine_state_reset, F, {
        test_determinism::<F, MachineStateLayout<T1K>, _>(|space| {
            let mut machine: MachineState<T1K, ManagerFor<'_, F, MachineStateLayout<T1K>>> =
                MachineState::bind(space);
            machine.reset();
        });
    });

    backend_test!(test_step, F, {
        proptest!(|(
            pc_addr_offset in 0..250_u64,
            jump_addr in 0..250_u64,
        )| {
            let mut backend = create_backend!(MachineStateLayout<T1K>, F);
            let mut state = create_state!(MachineState, MachineStateLayout<T1K>, F, backend, T1K);

            let init_pc_addr = bus::start_of_main_memory::<T1K>() + pc_addr_offset * 4;
            let jump_addr = bus::start_of_main_memory::<T1K>() + jump_addr * 4;

            // TEST: Instruction which performs a unit op (AUIPC with t0)
            const T2_ENC: u64 = 0b0_0111; // x7

            state.hart.pc.write(init_pc_addr);
            state.hart.xregisters.write(a1, T2_ENC << 7 | 0b0010111);
            state.hart.xregisters.write(a2, init_pc_addr);
            state.run_sw(0, a2, a1).expect("Storing instruction should succeed");
            state.step();
            prop_assert_eq!(state.hart.xregisters.read(t2), init_pc_addr);
            prop_assert_eq!(state.hart.pc.read(), init_pc_addr + 4);

            // TEST: Instruction which updates pc by returning an address
            // t3 = jump_addr, (JALR imm=0, rs1=t3, rd=t0)
            const T0_ENC: u64 = 0b00101; // x5
            const OP_JALR: u64 = 0b110_0111;
            const F3_0: u64 = 0b000;

            state.hart.pc.write(init_pc_addr);
            state.hart.xregisters.write(a1, T2_ENC << 15 | F3_0 << 12 | T0_ENC << 7 | OP_JALR);
            state.hart.xregisters.write(a2, init_pc_addr);
            state.run_sw(0, a2, a1).expect("Storing instruction should succeed");
            state.hart.xregisters.write(t2, jump_addr);
            state.step();
            prop_assert_eq!(state.hart.xregisters.read(t0), init_pc_addr + 4);
            prop_assert_eq!(state.hart.pc.read(), jump_addr);

            // XXX: Implement the following synchronous exception tests when
            //      `step_trap_exception` and `step_trap_interrupt` are implemented
            // TEST: Raise exception, take trap from M-mode to M-mode (test no delegation takes place, even if delegation is on for other codes)

            // TEST: Raise exception, take trap from M-mode to S-mode (test delegation should not lower privilege)

            // TEST: Raise exception, take trap from S-mode to S-mode (test delegation takes place)

            // TEST: Raise exception, take trap from S-mode to M-mode (test that for an exception code i, delegation does not take place, but it is active for others)
        });
    });
}
