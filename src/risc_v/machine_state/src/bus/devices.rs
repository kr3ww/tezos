// SPDX-FileCopyrightText: 2023 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

use crate::backend;

/// Length of the devices address space
pub const DEVICES_ADDRESS_SPACE_LENGTH: u64 = 1024 * 1024 * 1024;

/// Layout for the devices state
pub type DevicesLayout = backend::Array<u8, 0>;

/// Devices state
pub struct Devices<M: backend::Manager> {
    _placeholder: M::Region<u8, 0>,
}

impl<M: backend::Manager> Devices<M> {
    /// Bind the devices state.
    pub fn new_in(space: backend::AllocatedOf<DevicesLayout, M>) -> Self {
        Self {
            _placeholder: space,
        }
    }
}
