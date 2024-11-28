// SPDX-FileCopyrightText: 2023-2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

mod commands;
mod installer;
mod output;
mod preimages;

use clap::Parser;
use commands::Cli;
use commands::Commands;
use installer::installer_wasm;
use std::path::Path;
use tezos_smart_rollup_installer::config::{create_installer_config, ConfigurationError};
use thiserror::Error;

fn main() -> Result<(), ClientError> {
    match Cli::parse().command {
        Commands::GetRevealInstaller {
            upgrade_to,
            output,
            preimages_dir,
            setup_file,
            split,
            display_root_hash,
        } => {
            let upgrade_to = Path::new(&upgrade_to);
            let output = Path::new(&output);
            let preimages_dir = Path::new(&preimages_dir);

            let kernel =
                std::fs::read(upgrade_to).map_err(preimages::Error::ContentFile)?;

            let root_hash = preimages::content_to_preimages(kernel, preimages_dir)?;
            let root_hash_hex = hex::encode(root_hash.as_ref());

            if split && output.is_dir() {
                let config =
                    create_installer_config(root_hash, setup_file, Some(preimages_dir))?;
                let (boot_sector, config) = installer::splitted(config);
                output::save_splitted(output, &boot_sector, &config)
                    .map_err(ClientError::SaveInstaller)?;
            } else {
                let config =
                    create_installer_config(root_hash, setup_file, Some(preimages_dir))?;
                let kernel = installer::with_config_program(config);
                output::save_kernel(output, &kernel)
                    .map_err(ClientError::SaveInstaller)?;
            }

            if display_root_hash {
                println!("ROOT_HASH: {}", root_hash_hex);
            };
        }
        Commands::ConcatWasmConfig { args, output } => {
            let mut configs = vec![];
            for config_hex in args.into_iter() {
                let config =
                    std::fs::read(config_hex).map_err(preimages::Error::ContentFile)?;
                let str = String::from_utf8(config)
                    .map_err(ConfigurationError::UnableToReadHexConfig)?;
                configs.insert(0, str);
            }
            let installer = installer_wasm();
            let output = Path::new(&output);
            output::save_multiple_wasm_config(output, &installer, configs)
                .map_err(ClientError::SaveInstaller)?;
        }
    }

    Ok(())
}

#[derive(Debug, Error)]
enum ClientError {
    #[error("Error preimaging kernel: {0}")]
    KernelPreimageError(#[from] preimages::Error),
    #[error("Error configuring kernel: {0}")]
    ConfigError(#[from] ConfigurationError),
    #[error("Unable to save installer kernel: {0}")]
    SaveInstaller(std::io::Error),
}
