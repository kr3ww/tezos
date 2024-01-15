// SPDX-FileCopyrightText: 2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

#![cfg(all(target_os = "hermit", target_arch = "riscv64"))]

use tezos_smart_rollup_constants::riscv::{
    SBI_FIRMWARE_TEZOS, SBI_TEZOS_ED25519_SIGN, SBI_TEZOS_ED25519_VERIFY,
};

pub unsafe fn ed25519_verify(
    pk: *const u8,
    pk_len: u64,
    sig: *const u8,
    sig_len: u64,
    msg: *const u8,
    msg_len: u64,
) -> bool {
    let result: u64;

    core::arch::asm!(
        "ecall",
        in("a6") SBI_TEZOS_ED25519_VERIFY,
        in("a7") SBI_FIRMWARE_TEZOS,
        in("a0") pk,
        in("a1") pk_len,
        in("a2") sig,
        in("a3") sig_len,
        in("a4") msg,
        in("a5") msg_len,
        lateout("a0") result
    );

    result != 0
}

pub unsafe fn ed25519_sign(
    sk: *const u8,
    sk_len: u64,
    msg: *const u8,
    msg_len: u64,
) -> Option<[u8; 64]> {
    let result: u64;
    let mut out = [0u8; 64];

    core::arch::asm!(
        "ecall",
        in("a6") SBI_TEZOS_ED25519_SIGN,
        in("a7") SBI_FIRMWARE_TEZOS,
        in("a0") sk,
        in("a1") sk_len,
        in("a2") msg,
        in("a3") msg_len,
        in("a4") (&mut out as *mut u8),
        in("a5") 64,
        lateout("a0") result
    );

    (result == 64).then_some(out)
}
