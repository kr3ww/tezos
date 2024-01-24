// SPDX-FileCopyrightText: 2023 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

use risc_v_interpreter::machine_state::{
    self,
    backend::Backend,
    backend::Layout,
    bus::main_memory,
    memory_backend::{self, SliceManager},
};

/// Layout for the main memory
type MemoryLayout = main_memory::M4G;

/// Layout for the machine state
type MachineStateLayout = machine_state::MachineStateLayout<MemoryLayout>;

/// Flat in-memory state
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
            .reset(machine_state::mode::Mode::Supervisor);

        myself
    }

    /// Instantiate the machine state interface.
    pub fn bind_mut(&mut self) -> machine_state::MachineState<MemoryLayout, SliceManager<'_>> {
        let locations = MachineStateLayout::placed().into_location();
        let space = self.storage.allocate(locations);
        machine_state::MachineState::bind(space)
    }

    /// Instantiate the machine state interface.
    pub fn bind(&self) -> machine_state::MachineState<MemoryLayout, SliceManager<'_>> {
        let locations = MachineStateLayout::placed().into_location();
        let space = self.storage.allocate(locations);
        machine_state::MachineState::bind(space)
    }

    /// Perform one step on the machine state.
    pub fn step(&mut self) {
        self.bind_mut().step()
    }

    /// Perform `steps` on the machine state.
    pub fn step_many(&mut self, steps: usize) {
        let mut state = self.bind_mut();
        state.step_many(steps);
    }

    /// Retrieve the machine state.
    pub fn status(&self) -> machine_state::Status {
        self.bind_mut().status()
    }
}

impl Default for FlatState {
    fn default() -> Self {
        Self::new()
    }
}
