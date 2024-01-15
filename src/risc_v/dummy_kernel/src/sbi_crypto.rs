// SPDX-FileCopyrightText: 2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

#![cfg(all(target_os = "hermit", target_arch = "riscv64"))]

// TODO: https://gitlab.com/tezos/tezos/-/issues/6809
// Move host crypto functionality into Kernel SDK!

use tezos_smart_rollup_constants::riscv::{
    SBI_FIRMWARE_TEZOS, SBI_TEZOS_BLAKE2B_HASH256, SBI_TEZOS_ED25519_SIGN, SBI_TEZOS_ED25519_VERIFY,
};

pub unsafe fn ed25519_verify(pk: &[u8], sig: &[u8], msg: &[u8]) -> bool {
    let result: u64;

    core::arch::asm!(
        "ecall",
        in("a6") SBI_TEZOS_ED25519_VERIFY,
        in("a7") SBI_FIRMWARE_TEZOS,
        in("a0") pk.as_ptr(),
        in("a1") pk.len() as u64,
        in("a2") sig.as_ptr(),
        in("a3") sig.len() as u64,
        in("a4") msg.as_ptr(),
        in("a5") msg.len() as u64,
        lateout("a0") result
    );

    result != 0
}

pub unsafe fn ed25519_sign(sk: &[u8], msg: &[u8]) -> Option<[u8; 64]> {
    let result: u64;
    let mut out = [0u8; 64];

    core::arch::asm!(
        "ecall",
        in("a6") SBI_TEZOS_ED25519_SIGN,
        in("a7") SBI_FIRMWARE_TEZOS,
        in("a0") sk.as_ptr(),
        in("a1") sk.len() as u64,
        in("a2") msg.as_ptr(),
        in("a3") msg.len() as u64,
        in("a4") (&mut out as *mut u8),
        in("a5") 64,
        lateout("a0") result
    );

    (result == 64).then_some(out)
}

pub unsafe fn blake2b_hash256(msg: &[u8]) -> Vec<u8> {
    let mut result = vec![0u8; 32];
    let out = result.as_mut_ptr();

    core::arch::asm!(
        "ecall",
        in("a6") SBI_TEZOS_BLAKE2B_HASH256,
        in("a7") SBI_FIRMWARE_TEZOS,
        in("a0") out,
        in("a1") msg.as_ptr(),
        in("a2") msg.len() as u64,
    );

    result
}
