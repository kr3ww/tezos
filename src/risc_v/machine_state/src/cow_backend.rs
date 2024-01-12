// SPDX-FileCopyrightText: 2023 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

use std::{
    collections::hash_map::RandomState, error::Error, hash::BuildHasher, ops::Deref, os::fd::RawFd,
    ptr::null_mut, time::SystemTime,
};

use libc::c_int;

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

struct MutRegion {
    mapping: *mut u8,
    backing_fd: c_int,
}

impl MutRegion {
    fn new(size: usize) -> Self {
        unsafe {
            let backing_fd: RawFd = libc::fileno(libc::tmpfile());

            let mapping = libc::mmap(
                null_mut(),
                size,
                libc::PROT_WRITE | libc::PROT_READ,
                libc::MAP_SHARED,
                backing_fd,
                0,
            )
            .cast();
            assert_ne!(mapping, null_mut());

            Self {
                backing_fd,
                mapping,
            }
        }
    }
}

// impl Deref for MutRegion {
//     type Target = [u8];

//     fn deref(&self) -> &Self::Target {
//         self.mapping.as_ref()
//     }
// }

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
