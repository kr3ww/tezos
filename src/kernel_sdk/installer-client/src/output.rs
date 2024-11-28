// SPDX-FileCopyrightText: 2023 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

use std::ffi::OsStr;
use std::fs::write;
use std::path::Path;

/// Write kernel to `kernel_path`.
///
/// Attempts to encode kernel as either hex or wasm, depending on extension.
pub fn save_kernel(kernel_path: &Path, kernel: &[u8]) -> std::io::Result<()> {
    if kernel_path.extension() == Some(OsStr::new("wasm")) {
        return write(kernel_path, kernel);
    }

    if kernel_path.extension() != Some(OsStr::new("hex")) {
        eprintln!("Expected either 'hex' or 'wasm' for extension. Defaulting to hex.");
    }

    let kernel = hex::encode(kernel);
    write(kernel_path, kernel)
}

pub fn save_splitted(
    path: &Path,
    boot_sector: &[u8],
    config: &[u8],
) -> std::io::Result<()> {
    let installer = hex::encode(boot_sector);
    write(path.join("installer.hex"), installer)?;
    let config = hex::encode(config);
    write(path.join("config.hex"), config)
}

pub fn save_multiple_wasm_config(
    path: &Path,
    installer: &[u8],
    configs: Vec<String>,
) -> std::io::Result<()> {
    let installer = hex::encode(installer);
    let mut configs = configs;
    configs.insert(0, installer);
    let result = configs.join("/");
    write(path, result)
}
