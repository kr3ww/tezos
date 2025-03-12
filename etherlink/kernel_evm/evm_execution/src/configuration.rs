// SPDX-FileCopyrightText: 2025 Functori <contact@functori.com>
//
// SPDX-License-Identifier: MIT

use evm::Config;
use tezos_evm_runtime::runtime::Runtime;

use crate::read_evm_configuration;

#[derive(Default)]
pub enum EVMConf {
    #[default]
    Shanghai,
    Cancun,
}

impl EVMConf {
    pub fn from_u32(x: u32) -> Self {
        match x {
            0 => EVMConf::Shanghai,
            1 => EVMConf::Cancun,
            // If there is anything else, we don't fail we just return the default
            // config which is Shanghai to avoid unexpected behaviors.
            _ => EVMConf::default(),
        }
    }

    pub fn to_config(&self) -> Config {
        let config = match self {
            EVMConf::Shanghai => Config::shanghai(),
            EVMConf::Cancun => todo!("TODO: replace by Config::cancun() when available."),
        };

        // The current implementation doesn't support EVM's call stack limit of 1024.
        // We need to set a lower limit until we have switched to a head-based
        // recursive calls.
        //
        // TODO: When this limitation is removed, some evm evaluation tests needs
        // to be reactivated. As well as tests `call_too_deep_not_revert` and
        // `multiple_call_all_the_way_to_1024` in the evm execution crate.
        Config {
            call_stack_limit: 256,
            ..config
        }
    }

    #[cfg(any(test, feature = "execution-test-utils"))]
    // Only to be used for test, to easily update all the unit tests with the
    // same configuration.
    // Code in production should read the feature flag to get the configuration.
    pub fn current_config() -> Config {
        Self::to_config(&EVMConf::Shanghai)
    }
}

pub fn fetch_evm_configuration<Host: Runtime>(host: &mut Host) -> Config {
    let evm_conf = read_evm_configuration(host);
    EVMConf::to_config(&evm_conf)
}
