// SPDX-FileCopyrightText: 2023 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

use risc_v_interpreter::machine_state;

use crate::state_management::FlatState;
use std::{panic::catch_unwind, slice::from_raw_parts};

pub struct State {
    inner: FlatState,
}

impl State {
    /// Get a handle to a new (and potentially cloned) state so that we can
    /// mutate it.
    fn next_mut(&self) -> Box<Self> {
        // For now we just clone to keep it simple. In the future we may make
        // use of the fact that a rollup node doesn't always need the "old"
        // state hence we may actually move it instead.
        Box::new(Self {
            inner: self.inner.clone(),
        })
    }
}

#[no_mangle]
pub extern "C" fn octez_risc_v_pvm_state_new() -> Option<Box<State>> {
    catch_unwind(|| {
        Box::new(State {
            inner: FlatState::new(),
        })
    })
    .ok()
}

#[no_mangle]
pub extern "C" fn octez_risc_v_pvm_state_finalise(_state: Box<State>) {}

/// # Safety
/// It's not safe.
#[no_mangle]
pub unsafe extern "C" fn octez_risc_v_pvm_state_setup_boot(
    state: &State,
    boot_sector: *const u8,
    boot_sector_len: usize,
) -> Option<Box<State>> {
    catch_unwind(|| {
        let mut state = state.next_mut();

        let boot_sector = from_raw_parts(boot_sector, boot_sector_len);
        state.inner.setup_boot(boot_sector);

        state
    })
    .ok()
}

#[no_mangle]
pub extern "C" fn octez_risc_v_pvm_state_hash(state: &State) -> u64 {
    state.inner.hash()
}

#[repr(C)]
pub enum Status {
    Eval,
}

#[no_mangle]
pub extern "C" fn octez_risc_v_pvm_state_status(state: &mut State) -> Status {
    match state.inner.status() {
        machine_state::Status::Eval => Status::Eval,
    }
}
