// SPDX-FileCopyrightText: 2023 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

use std::error::Error;

///
pub struct CowBackend {}

unsafe fn foo() -> Result<(), Box<dyn Error>> {
    // let temp_fd = libc::fileno(libc::tmpfile());
    // let len = 1024 * 1024 * 1024;
    // let addr = libc::mmap(
    //     null_mut(),
    //     len,
    //     libc::PROT_READ | libc::PROT_WRITE,
    //     libc::MAP_PRIVATE | libc::MAP_NORESERVE,
    //     temp_fd,
    //     0,
    // );

    // eprintln!("{:p}", addr);

    let t = std::time::SystemTime::now();

    let mut data = vec![0u8; 4 * 1024 * 1024 * 1024];

    println!("1: {:?}", t.elapsed()?);
    let t = std::time::SystemTime::now();

    {
        let len_i32 = data.len() / 4;
        let mut buf = data.as_mut_ptr() as *mut i32;

        for _ in 0..len_i32 {
            *buf = libc::rand();
            buf = buf.add(1);
        }
    }

    println!("2: {:?}", t.elapsed()?);
    let t = std::time::SystemTime::now();

    let mut new_data = data.clone();

    println!("3: {:?}", t.elapsed()?);
    let t = std::time::SystemTime::now();

    {
        let len_i32 = new_data.len() / 4;
        let mut buf = new_data.as_mut_ptr() as *mut i32;

        for _ in 0..len_i32 {
            *buf = libc::rand();
            buf = buf.add(1);
        }
    }

    println!("4: {:?}", t.elapsed()?);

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
