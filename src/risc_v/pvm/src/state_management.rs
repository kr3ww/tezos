// SPDX-FileCopyrightText: 2023 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

use risc_v_interpreter::{
    machine_state::{self, bus::main_memory},
    state_backend::{memory_backend, Backend, Layout},
};
use std::{
    collections::hash_map::DefaultHasher,
    hash::{Hash, Hasher},
};

/// Layout for the main memory
type MemoryLayout = main_memory::M4G;

/// Layout for the machine state
type MachineStateLayout = machine_state::MachineStateLayout<MemoryLayout>;

/// Flat in-memory state
#[derive(Clone)]
pub struct FlatState {
    storage: memory_backend::InMemoryBackend<MachineStateLayout>,
}

impl FlatState {
    /// Create a brand new state.
    pub fn new() -> Self {
        let (storage, _locations) = memory_backend::InMemoryBackend::new();
        let mut myself = Self { storage };

        // [InMemoryBackend] zeroes-out the backing storage for us, but we still
        // have to reset the entire machine state.
        myself
            .bind_mut()
            .reset(machine_state::mode::Mode::Supervisor, 0);

        myself
    }

    /// Instantiate the machine state interface.
    fn bind_mut(
        &mut self,
    ) -> machine_state::MachineState<MemoryLayout, memory_backend::SliceManager<'_>> {
        let locations = MachineStateLayout::placed().into_location();
        let space = self.storage.allocate(locations);
        machine_state::MachineState::bind(space)
    }

    /// Install the boot sector and prepare the machine state to run it.
    pub fn setup_boot(&mut self, boot_sector: &[u8]) {
        let mut state = self.bind_mut();
        state.setup_boot(boot_sector);
    }

    /// Perform one step on the machine state.
    pub fn step(&mut self) {
        let mut state = self.bind_mut();
        state.step()
    }

    /// Perform multiple steps on the machine state.
    pub fn step_many(&mut self, steps: usize) {
        let mut state = self.bind_mut();
        state.step_many(steps);
    }

    /// Retrieve the machine state.
    pub fn status(&mut self) -> machine_state::Status {
        // XXX: https://gitlab.com/tezos/tezos/-/issues/6940
        // Backend is mutable while bound state is not.
        let state = self.bind_mut();
        state.status()
    }

    /// Hash the current state.
    pub fn hash(&self) -> u64 {
        let mut hasher = DefaultHasher::new();
        self.storage.borrow().hash(&mut hasher);
        hasher.finish()
    }
}

impl Default for FlatState {
    fn default() -> Self {
        Self::new()
    }
}
