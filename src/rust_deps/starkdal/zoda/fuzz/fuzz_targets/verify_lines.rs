// SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>
//
// SPDX-License-Identifier: MIT

//! Coverage-guided fuzzing of the ZODA verify functions, which take untrusted
//! bytes (gossip lines, refutation page proofs). Property: on ANY input they
//! return a bool and never panic / read out of bounds (libFuzzer + ASan catch
//! both). Mirrors the in-crate `fuzz_verifiers_no_panic_on_malformed` test with
//! coverage feedback for deeper exploration.

#![no_main]

use libfuzzer_sys::fuzz_target;
use zoda::*;

fn cells_of(b: &[u8]) -> Vec<F> {
    let modulus = P as u32;
    b.chunks_exact(4)
        .map(|c| F::from_u32(u32::from_le_bytes([c[0], c[1], c[2], c[3]]) % modulus))
        .collect()
}

fn hashes_of(b: &[u8]) -> Vec<Hash> {
    b.chunks_exact(HASH_LEN)
        .map(|c| {
            let mut h = [0u8; HASH_LEN];
            h.copy_from_slice(c);
            h
        })
        .collect()
}

fuzz_target!(|data: &[u8]| {
    if data.len() < 40 {
        return;
    }
    let mut root = [0u8; HASH_LEN];
    root.copy_from_slice(&data[0..32]);
    let index = u32::from_le_bytes([data[32], data[33], data[34], data[35]]) as usize;
    let cpp = u32::from_le_bytes([data[36], data[37], data[38], data[39]]) as usize;
    let rest = &data[40..];
    let half = rest.len() / 2;
    let cells = cells_of(&rest[..half]);
    let path = hashes_of(&rest[half..]);

    let _ = verify_row_line(&root, index, &cells, &path);
    let _ = verify_col_line(&root, index, &cells, &path);
    let _ = verify_page(&root, index, index, cpp, &cells, &path, &path);
});
