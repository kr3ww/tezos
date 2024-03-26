// SPDX-FileCopyrightText: 2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

use crate::decryption::DecryptionError;

#[derive(Debug)]
pub struct ResourceMeter {
    pub allocated_ticks: u64,
    pub estimated_ticks_used: u64,
    pub gas_used: u64,
}

impl ResourceMeter {
    pub fn new(allocated_ticks: u64) -> Self {
        Self {
            allocated_ticks,
            estimated_ticks_used: 0,
            gas_used: 0,
        }
    }
}

impl ResourceMeter {
    pub fn try_allocate_ticks(&mut self, amount: u64) -> Result<(), DecryptionError> {
        if self.estimated_ticks_used + amount >= self.allocated_ticks {
            Err(DecryptionError::OutOfTicks)
        } else {
            self.estimated_ticks_used += amount;
            Ok(())
        }
    }

    pub fn consume_gas(&mut self, amount: u64) {
        self.gas_used += amount;
    }
}
