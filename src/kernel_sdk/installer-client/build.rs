// SPDX-FileCopyrightText: 2023,2025 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

use std::process::Command;

fn main() {
    println!("cargo:rerun-if-changed=./installer.wasm");

    let installer = Command::new("sh")
        .arg("-c")
        .arg("cd .. && make installer-template")
        .output()
        .expect("Failed to spawn installer build");

    if !installer.status.success() {
        panic!("Failed to build installer kernel {installer:?}");
    }
}
