// SPDX-FileCopyrightText: 2023 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

//! Implementation of RV_64_A extension for RISC-V

use crate::{
    machine_state::{
        bus::{main_memory, Addressable, OutOfBounds},
        registers::XRegister,
        MachineState,
    },
    state_backend,
    traps::Exception,
};

impl<ML, M> MachineState<ML, M>
where
    ML: main_memory::MainMemoryLayout,
    M: state_backend::Manager,
{
    ///
    pub fn run_lrw(
        &mut self,
        rd: XRegister,
        rs1: XRegister,
        _rs2: XRegister,
        _rl: bool,
        _aq: bool,
    ) -> Result<(), Exception> {
        self.run_lw(0, rs1, rd)
    }

    ///
    pub fn run_lrd(
        &mut self,
        rd: XRegister,
        rs1: XRegister,
        _rs2: XRegister,
        _rl: bool,
        _aq: bool,
    ) -> Result<(), Exception> {
        self.run_ld(0, rs1, rd)
    }

    ///
    pub fn run_scw(
        &mut self,
        rd: XRegister,
        rs1: XRegister,
        rs2: XRegister,
        _rl: bool,
        _aq: bool,
    ) -> Result<(), Exception> {
        self.run_sw(0, rs1, rs2)?;
        self.hart.xregisters.write(rd, 0);
        Ok(())
    }

    ///
    pub fn run_scd(
        &mut self,
        rd: XRegister,
        rs1: XRegister,
        rs2: XRegister,
        _rl: bool,
        _aq: bool,
    ) -> Result<(), Exception> {
        self.run_sd(0, rs1, rs2)?;
        self.hart.xregisters.write(rd, 0);
        Ok(())
    }

    ///
    pub fn run_amoandw(
        &mut self,
        rd: XRegister,
        rs1: XRegister,
        rs2: XRegister,
        _rl: bool,
        _aq: bool,
    ) -> Result<(), Exception> {
        let addr = self.hart.xregisters.read(rs1);

        let lhs: i32 = self
            .bus
            .read(addr)
            .map_err(|OutOfBounds| Exception::LoadAccessFault(addr))?;

        let rhs = self.hart.xregisters.read(rs2) as i32;
        let result = lhs & rhs;

        self.hart.xregisters.write(rd, lhs as u64);
        self.bus
            .write(addr, result)
            .map_err(|OutOfBounds| Exception::StoreAccessFault(addr))?;

        Ok(())
    }

    ///
    pub fn run_amoandd(
        &mut self,
        rd: XRegister,
        rs1: XRegister,
        rs2: XRegister,
        _rl: bool,
        _aq: bool,
    ) -> Result<(), Exception> {
        let addr = self.hart.xregisters.read(rs1);

        let lhs: u64 = self
            .bus
            .read(addr)
            .map_err(|OutOfBounds| Exception::LoadAccessFault(addr))?;
        let rhs = self.hart.xregisters.read(rs2);
        let result = lhs & rhs;

        self.hart.xregisters.write(rd, lhs);
        self.bus
            .write(addr, result)
            .map_err(|OutOfBounds| Exception::StoreAccessFault(addr))?;

        Ok(())
    }
}
