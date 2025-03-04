// SPDX-FileCopyrightText: 2025 Functori <contact@functori.com>
//
// SPDX-License-Identifier: MIT

use primitive_types::U256;
use tezos_ethereum::tx_common::EthereumTransactionCommon;

use crate::{
    delayed_inbox::DelayedInbox, fees::MINIMUM_BASE_FEE_PER_GAS,
    tick_model::constants::MAXIMUM_GAS_LIMIT, transaction::TransactionL2,
};

#[derive(Clone, Copy, Debug)]
pub enum ChainFamily {
    Evm,
    Michelson,
}

#[derive(Default)]
pub struct EvmChainConfig {
    chain_id: U256,
    limits: EvmLimits,
}

pub struct MichelsonChainConfig {
    chain_id: U256,
}

pub enum ChainConfig {
    Evm(
        EvmChainConfig,
        Option<Box<DelayedInbox<EthereumTransactionCommon>>>,
    ),
    Michelson(MichelsonChainConfig),
}

pub trait ChainConfigTrait {
    type Limits: std::fmt::Debug;

    type Tx: TransactionL2;

    fn create_config(chain_id: U256, limits: Self::Limits) -> Self;

    fn get_chain_id(&self) -> U256;

    fn get_limits(&self) -> Self::Limits;

    fn fmt(
        &self,
        f: &mut std::fmt::Formatter<'_>,
        chain_family: ChainFamily,
    ) -> std::fmt::Result {
        write!(
            f,
            "Chain id: {}, Chain family: {}, Limits: {:?}",
            self.get_chain_id(),
            chain_family,
            self.get_limits()
        )
    }
}

impl ChainConfigTrait for EvmChainConfig {
    type Tx = EthereumTransactionCommon;

    type Limits = EvmLimits;

    fn create_config(chain_id: U256, limits: Self::Limits) -> Self {
        Self { chain_id, limits }
    }

    fn get_chain_id(&self) -> U256 {
        self.chain_id
    }

    fn get_limits(&self) -> Self::Limits {
        self.limits
    }
}

impl ChainConfigTrait for MichelsonChainConfig {
    type Tx = EthereumTransactionCommon;
    type Limits = ();

    fn create_config(chain_id: U256, _limits: Self::Limits) -> Self {
        Self { chain_id }
    }

    fn get_chain_id(&self) -> U256 {
        self.chain_id
    }

    fn get_limits(&self) -> Self::Limits {}
}

impl ChainConfig {
    pub fn get_chain_family(&self) -> ChainFamily {
        match self {
            ChainConfig::Evm(_, _) => ChainFamily::Evm,
            ChainConfig::Michelson(_) => ChainFamily::Michelson,
        }
    }

    pub fn get_chain_id(&self) -> U256 {
        match self {
            ChainConfig::Evm(evm_chain_config, _) => evm_chain_config.get_chain_id(),
            ChainConfig::Michelson(michelson_chain_config) => {
                michelson_chain_config.get_chain_id()
            }
        }
    }
}

impl std::fmt::Display for ChainFamily {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            Self::Evm => write!(f, "EVM"),
            Self::Michelson => write!(f, "Michelson"),
        }
    }
}

#[derive(Clone, Copy, Debug)]
pub struct EvmLimits {
    pub maximum_gas_limit: u64,
    pub minimum_base_fee_per_gas: U256,
}

impl Default for EvmLimits {
    fn default() -> Self {
        Self {
            maximum_gas_limit: MAXIMUM_GAS_LIMIT,
            minimum_base_fee_per_gas: MINIMUM_BASE_FEE_PER_GAS.into(),
        }
    }
}

impl Default for ChainConfig {
    fn default() -> Self {
        ChainConfig::Evm(EvmChainConfig::default(), None)
    }
}

impl std::fmt::Display for ChainConfig {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        let chain_family = self.get_chain_family();
        match self {
            ChainConfig::Evm(evm_chain_config, _) => {
                evm_chain_config.fmt(f, chain_family)
            }
            ChainConfig::Michelson(michelson_chain_config) => {
                michelson_chain_config.fmt(f, chain_family)
            }
        }
    }
}
