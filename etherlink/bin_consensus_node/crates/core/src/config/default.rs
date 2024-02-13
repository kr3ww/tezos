// SPDX-FileCopyrightText: 2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

use super::ConfigProvider;

#[derive(Debug, Clone, Default)]
pub struct DefaultConfigProvider {}

impl ConfigProvider for DefaultConfigProvider {
    fn get_config<T: serde::de::DeserializeOwned + Default>(
        &self,
        _section: &'static str,
    ) -> Result<T, super::ConfigProviderError> {
        Ok(T::default())
    }
}
