// SPDX-FileCopyrightText: 2026 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

//! Test kernel that exercises every error path reachable through the
//! `StorageV1` trait. Each scenario emits exactly one canonical line to
//! the kernel debug log via `write_debug`, allowing native MockHost runs
//! and WASM PVM runs to be diffed against the same expected file.

#![cfg_attr(all(pvm_kind = "wasm", not(feature = "std")), no_std)]
#![deny(unsafe_code)]

extern crate alloc;

mod log;
mod scenarios;

#[cfg(feature = "entrypoint")]
use tezos_smart_rollup::entrypoint;
use tezos_smart_rollup::core_unsafe::SmartRollupCore;
use tezos_smart_rollup::host::StorageV1;
use tezos_smart_rollup::storage::path::RefPath;

/// Marker that records "scenarios already emitted on a prior level". The
/// WASM PVM invokes the kernel once per inbox level; we only want one
/// copy of the output in the debug log, so we set this on first run and
/// short-circuit subsequent invocations.
const DONE_FLAG: RefPath<'static> = RefPath::assert_from(b"/internal/done");

/// Drive every `StorageV1` scenario once, regardless of what level we
/// happen to be on, by short-circuiting after the first run.
pub fn run<R: SmartRollupCore>(host: &mut R) {
    if let Ok(Some(_)) = StorageV1::store_has(host, &DONE_FLAG) {
        return;
    }
    scenarios::run_all(host);
    let _ = StorageV1::store_write_all(host, &DONE_FLAG, &[1]);
}

#[cfg_attr(feature = "entrypoint", entrypoint::main)]
pub fn kernel<Host>(host: &mut Host)
where
    Host: SmartRollupCore,
{
    run(host);
}

