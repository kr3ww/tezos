// SPDX-FileCopyrightText: 2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

//! DSN config interface.

pub mod default;

use serde::de::DeserializeOwned;

#[derive(Debug, thiserror::Error)]
pub enum ConfigProviderError {
    /// Implement `From<YourErrorType>` for `ConfigProviderError` for convenience.
    #[error("Internal config error: {0}")]
    Internal(#[source] Box<dyn std::error::Error + Send + Sync + 'static>),
}

pub trait ConfigProvider {
    fn get_config<T: DeserializeOwned + Default>(
        &self,
        section: &'static str,
    ) -> Result<T, ConfigProviderError>;
}
