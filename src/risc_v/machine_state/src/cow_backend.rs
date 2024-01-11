// SPDX-FileCopyrightText: 2023 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

use libc::c_int;
use std::{
    collections::hash_map::RandomState, convert::Into, error::Error, hash::BuildHasher,
    time::SystemTime,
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

    let tmp_fd = libc::fileno(libc::tmpfile());
    libc::ftruncate(tmp_fd, 4 * 1024 * 1024 * 1024);

    let mem = {
        let t = SystemTime::now();

        // let mut mem = memmap2::MmapMut::map_mut(Into::<c_int>::into(tmp_fd))?;
        let mut mem = memmap2::MmapMut::map_anon(4 * 1024 * 1024 * 1024)?;
        mem.lock()?;

        println!("0: {:?}", t.elapsed());
        let t = SystemTime::now();

        let ptr = mem.as_mut_ptr() as *mut u64;
        for i in 0..(mem.len() / 8) {
            ptr.add(i).write(rng.next());
        }

        println!("1: {:?}", t.elapsed());
        let t = SystemTime::now();

        mem.unlock()?;
        // mem.flush()?;

        println!("2: {:?}", t.elapsed());
        // let t = SystemTime::now();

        mem.as_ref().to_vec()
    };

    // let t = SystemTime::now();

    // let mem2 = memmap2::Mmap::map(Into::<c_int>::into(tmp_fd))?;

    // println!("3: {:?}", t.elapsed());
    // let t = SystemTime::now();

    // for (i, v) in mem2.as_ref().iter().enumerate() {
    //     assert_eq!(mem[i], *v);
    // }

    // println!("4: {:?}", t.elapsed());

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
