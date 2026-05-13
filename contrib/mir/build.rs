// SPDX-FileCopyrightText: [2023] Serokell <hi@serokell.io>
//
// SPDX-License-Identifier: MIT

fn main() {
    lalrpop::Configuration::new()
        .generate_in_source_tree()
        .process()
        .unwrap();

    // Forward the WASM stack size from the build environment to the
    // compiled source so `contrib/mir/src/stack_budget.rs` reads the
    // same value the linker uses for -zstack-size.
    if std::env::var("CARGO_CFG_TARGET_ARCH").as_deref() == Ok("wasm32") {
        let size = std::env::var("WASM_STACK_SIZE_BYTES")
            .expect("WASM_STACK_SIZE_BYTES must be set when building for wasm32");
        println!("cargo:rustc-env=WASM_STACK_SIZE_BYTES={size}");
        println!("cargo:rerun-if-env-changed=WASM_STACK_SIZE_BYTES");
    }
}
