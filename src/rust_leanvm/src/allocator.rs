//
// SPDX-License-Identifier: MIT
// SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>
//

//! The global allocator of this archive: jemalloc.
//!
//! A leanVM proof allocates gigabytes of short-lived buffers and frees them
//! before it returns, so its speed depends on the global allocator. glibc and
//! musl unmap a large block on free, and the next proof faults every page in
//! again. jemalloc whose dirty pages never decay keeps them mapped instead and
//! serves the next proof from them, which is what upstream's CLI installs
//! (`vendors/leanVM/crates/bench/src/allocator.rs`).
//!
//! Never decaying costs resident memory, the process holding its peak until
//! it exits. That suits a baker, which proves block after block, not a node,
//! which only verifies. So jemalloc starts with its default decay, and
//! [`retain_freed_pages`] switches to never decaying from `setup_prover`.
//!
//! jemalloc's symbols are prefixed (`_rjem_`): it serves Rust allocations
//! only, and OCaml and C code keep the system `malloc`.

use std::ffi::CStr;

use tikv_jemalloc_sys::mallctl;

#[global_allocator]
static GLOBAL: tikv_jemallocator::Jemalloc = tikv_jemallocator::Jemalloc;

/// Write `value` to the jemalloc control `name`. Returns whether it succeeded.
///
/// # Safety
///
/// `T` must be the type jemalloc documents for `name`.
unsafe fn mallctl_write<T>(name: &CStr, mut value: T) -> bool {
    // SAFETY: `name` is NUL-terminated, there is no old value to read, and
    // `value` is a live `T` of the size passed, `T` being the control's type
    // by the caller's contract.
    unsafe {
        mallctl(
            name.as_ptr(),
            std::ptr::null_mut(),
            std::ptr::null_mut(),
            (&raw mut value).cast(),
            size_of::<T>(),
        ) == 0
    }
}

/// Stop jemalloc from returning freed pages to the kernel, for the rest of the
/// process. Idempotent.
///
/// `arenas.dirty_decay_ms` covers the arenas created from now on, and each
/// arena already created is set on its own. An index with no arena behind it
/// fails, and is skipped. This only tunes speed, so a failure is never fatal.
pub fn retain_freed_pages() {
    const NEVER: isize = -1;
    // SAFETY: both decay controls are `ssize_t`.
    unsafe {
        mallctl_write(c"arenas.dirty_decay_ms", NEVER);
    }
    let mut narenas: u32 = 0;
    let mut len = size_of::<u32>();
    // SAFETY: `arenas.narenas` is a read-only `unsigned`, read into a `u32`
    // whose size is passed.
    let read = unsafe {
        mallctl(
            c"arenas.narenas".as_ptr(),
            (&raw mut narenas).cast(),
            &raw mut len,
            std::ptr::null_mut(),
            0,
        )
    };
    if read != 0 {
        return;
    }
    for i in 0..narenas {
        let Ok(name) = std::ffi::CString::new(format!("arena.{i}.dirty_decay_ms")) else {
            continue;
        };
        // SAFETY: as above.
        unsafe {
            mallctl_write(&name, NEVER);
        }
    }
}
