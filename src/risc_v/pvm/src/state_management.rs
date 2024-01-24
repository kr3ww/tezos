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

///
type MemoryLayout = main_memory::M1G;

///
type MachineStateLayout = machine_state::MachineStateLayout<MemoryLayout>;

///
pub struct FlatState {
    storage: memory_backend::InMemoryBackend<MachineStateLayout>,
}

impl FlatState {
    ///
    pub fn new() -> Self {
        let (storage, _locations) = memory_backend::InMemoryBackend::new();
        let mut myself = Self { storage };

        // [InMemoryBackend] zeroes-out the backing storage for us, but we still
        // have to reset the entire machine state.
        myself.bind().reset(machine_state::mode::Mode::Supervisor);

        myself
    }

    ///
    pub fn bind(&mut self) -> machine_state::MachineState<MemoryLayout, SliceManager<'_>> {
        let locations = MachineStateLayout::placed().into_location();
        let space = self.storage.allocate(locations);
        machine_state::MachineState::bind(space)
    }
}

impl Default for FlatState {
    fn default() -> Self {
        Self::new()
    }
}
