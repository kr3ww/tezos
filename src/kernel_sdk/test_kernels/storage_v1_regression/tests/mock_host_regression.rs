// SPDX-FileCopyrightText: 2026 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

//! Native-side regression: drive the storage_v1_regression kernel against
//! `MockHost` and capture the debug log into a goldenfile.
//!
//! The expected output is the **same** file the Tezt regression
//! (`tezt/tests/kernel_sdk_regressions.ml`) writes when it captures the
//! WASM PVM's kernel debug stream. Because both sides go through the
//! same kernel, the file should be byte-identical regardless of which
//! side is regenerated first.

use goldenfile::Mint;
use tezos_smart_rollup_mock::MockHost;

/// Path to `tezt/tests/expected/kernel_sdk_regressions.ml` relative to
/// this crate's `CARGO_MANIFEST_DIR`. The Rust crate sits at
/// `src/kernel_sdk/test_kernels/storage_v1_regression/`, four levels
/// down from the repo root.
const SHARED_EXPECTED_DIR: &str = concat!(
    env!("CARGO_MANIFEST_DIR"),
    "/../../../../tezt/tests/expected/kernel_sdk_regressions.ml"
);

#[test]
fn storage_v1() {
    let mut mint = Mint::new(SHARED_EXPECTED_DIR);
    let log_file = mint.new_goldenfile("storage_v1.out").unwrap();
    let mut mock = MockHost::default();
    mock.set_debug_handler(log_file);
    storage_v1_regression::run(&mut mock);
    // Mint's Drop diffs the captured log against the checked-in
    // expected file (or rewrites it under UPDATE_GOLDENFILES=1).
}
