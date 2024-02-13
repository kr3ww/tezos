// SPDX-FileCopyrightText: 2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

//! YAML based configuration provider.
//!
//! Supports compose-style features (TODO):
//!     - Environment variable interpolation with defaults
//!     - Merging multiple files (top level sections only)

use serde_yaml::{Mapping, Value};
use std::{fs::File, path::PathBuf};
use tracing::warn;

use dsn_core::config::{ConfigProvider, ConfigProviderError};

#[derive(Debug, thiserror::Error)]
pub enum YamlComposeError {
    #[error(transparent)]
    SerdeYaml(#[from] serde_yaml::Error),

    #[error("Failed to open config file")]
    OpenFile(#[from] std::io::Error),
}

impl From<YamlComposeError> for ConfigProviderError {
    fn from(value: YamlComposeError) -> Self {
        Self::Internal(Box::new(value))
    }
}

#[derive(Debug, Clone)]
pub struct YamlComposeProvider {
    root: Value,
}

impl Default for YamlComposeProvider {
    fn default() -> Self {
        Self {
            root: Value::Mapping(Mapping::new()),
        }
    }
}

impl ConfigProvider for YamlComposeProvider {
    fn get_config<T: serde::de::DeserializeOwned + Default>(
        &self,
        section: &'static str,
    ) -> Result<T, ConfigProviderError> {
        let value = self.root.get(section).cloned();

        match value {
            Some(value) => serde_yaml::from_value(value)
                .map_err(Into::<YamlComposeError>::into)
                .map_err(Into::into),
            None => Ok(T::default()),
        }
    }
}

impl YamlComposeProvider {
    pub fn load(files: Vec<PathBuf>) -> Result<Self, YamlComposeError> {
        if files.is_empty() {
            warn!("No configuration files provided, loading defaults");
            return Ok(Self::default());
        }

        if files.len() > 1 {
            unimplemented!();
        }

        let config_file = File::open(files.first().unwrap())?;
        let root: Value = serde_yaml::from_reader(config_file)?;

        Ok(Self { root })
    }
}
