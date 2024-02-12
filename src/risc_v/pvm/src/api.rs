// SPDX-FileCopyrightText: 2023 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

use crate::state_management::FlatState;

pub struct State {
    inner: FlatState,
}

#[no_mangle]
pub extern "C" fn octez_risc_v_pvm_state_new() -> Box<State> {
    Box::new(State {
        inner: FlatState::new(),
    })
}
