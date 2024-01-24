// SPDX-FileCopyrightText: 2023 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

pub mod api;

/// cbindgen:ignore
mod state_management;

use risc_v_interpreter::add;

#[no_mangle]
pub extern "C" fn octez_risc_v_add(left: usize, right: usize) -> usize {
    add(left, right)
}
