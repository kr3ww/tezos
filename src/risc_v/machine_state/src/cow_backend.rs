// SPDX-FileCopyrightText: 2023 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

use libc::c_int;
use std::{
    collections::hash_map::RandomState, error::Error, hash::BuildHasher, ops::Deref, os::fd::RawFd,
    ptr::null_mut, time::SystemTime,
};

pub struct CowArray {}

struct Rng {
    state: RandomState,
    acc: u64,
}

impl Rng {
    fn new(seed: u64) -> Self {
        Self {
            state: RandomState::new(),
            acc: seed,
        }
    }

    fn next(&mut self) -> u64 {
        let acc = self.state.hash_one(self.acc);
        self.acc = acc;
        acc
    }
}

unsafe fn foo() -> Result<(), Box<dyn Error>> {
    let mut rng = Rng::new(1337);

    // let region =

    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn test_foo() {
        unsafe { foo().expect("Works") }
    }
}
