use crate::{
    block::world_state,
    blueprint_storage::DEFAULT_MAX_BLUEPRINT_LOOKAHEAD_IN_SECONDS,
    delayed_inbox::DelayedInbox,
    storage::{
        self, dal_slots, enable_dal, evm_node_flag, is_enable_fa_bridge,
        max_blueprint_lookahead_in_seconds, read_admin, read_delayed_transaction_bridge,
        read_kernel_governance, read_kernel_security_governance,
        read_maximum_allowed_ticks, read_or_set_maximum_gas_per_transaction,
        read_sequencer_governance, sequencer,
    },
    tick_model::constants::{MAXIMUM_GAS_LIMIT, MAX_ALLOWED_TICKS},
};
use evm_execution::read_ticketer;
use primitive_types::U256;
use tezos_crypto_rs::hash::ContractKt1Hash;
use tezos_evm_logging::{log, Level::*};
use tezos_evm_runtime::{relative_runtime::RelativeRuntime, runtime::Runtime};
use tezos_smart_rollup_encoding::public_key::PublicKey;

#[derive(Debug, Clone, Default)]
pub struct DalConfiguration {
    pub slot_indices: Vec<u8>,
}

pub struct ChainConfiguration {
    pub chain_id: U256,
    pub delayed_inbox: DelayedInbox,
}

impl std::fmt::Debug for ChainConfiguration {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        let Self {
            chain_id,
            delayed_inbox: _,
        } = self;
        write!(
            f,
            "ChainConfiguration {{ chain_id: {:?}, delayed_inbox: ... }}",
            chain_id
        )
    }
}

#[derive(Debug)]
pub enum ConfigurationMode {
    Proxy,
    Sequencer {
        delayed_bridge: ContractKt1Hash,
        sequencer: PublicKey,
        dal: Option<DalConfiguration>,
        evm_node_flag: bool,
        max_blueprint_lookahead_in_seconds: i64,
    },
}

pub struct Limits {
    pub maximum_allowed_ticks: u64,
    pub maximum_gas_limit: u64,
}

impl Default for Limits {
    fn default() -> Self {
        Self {
            maximum_allowed_ticks: MAX_ALLOWED_TICKS,
            maximum_gas_limit: MAXIMUM_GAS_LIMIT,
        }
    }
}

pub struct Configuration {
    pub tezos_contracts: TezosContracts,
    pub chain_configurations: Vec<ChainConfiguration>,
    pub mode: ConfigurationMode,
    pub limits: Limits,
    pub enable_fa_bridge: bool,
    pub garbage_collect_blocks: bool,
}

impl Default for Configuration {
    fn default() -> Self {
        Self {
            chain_configurations: vec![],
            tezos_contracts: TezosContracts::default(),
            mode: ConfigurationMode::Proxy,
            limits: Limits::default(),
            enable_fa_bridge: false,
            garbage_collect_blocks: false,
        }
    }
}

impl std::fmt::Display for Configuration {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        write!(
            f,
            "Tezos Contracts: {}, Mode: {:?}, Enable FA Bridge: {}, Garbage collect blocks: {}",
            &self.tezos_contracts, &self.mode, &self.enable_fa_bridge, &self.garbage_collect_blocks
        )
    }
}

#[derive(Debug, PartialEq, Clone, Default)]
pub struct TezosContracts {
    pub ticketer: Option<ContractKt1Hash>,
    pub admin: Option<ContractKt1Hash>,
    pub sequencer_governance: Option<ContractKt1Hash>,
    pub kernel_governance: Option<ContractKt1Hash>,
    pub kernel_security_governance: Option<ContractKt1Hash>,
}

impl std::fmt::Display for TezosContracts {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        let TezosContracts {
            ticketer,
            admin,
            sequencer_governance,
            kernel_governance,
            kernel_security_governance,
        } = self;
        write!(
            f,
            "Ticketer is {:?}. Administrator is {:?}. Sequencer governance is {:?}. Kernel governance is {:?}. Kernel security governance is {:?}.",
            ticketer, admin, sequencer_governance, kernel_governance, kernel_security_governance
        )
    }
}
fn contains(contract: &Option<ContractKt1Hash>, expected: &ContractKt1Hash) -> bool {
    contract.as_ref().map_or(false, |kt1| kt1 == expected)
}

impl TezosContracts {
    pub fn is_admin(&self, contract: &ContractKt1Hash) -> bool {
        contains(&self.admin, contract)
    }
    pub fn is_sequencer_governance(&self, contract: &ContractKt1Hash) -> bool {
        contains(&self.sequencer_governance, contract)
    }
    pub fn is_ticketer(&self, contract: &ContractKt1Hash) -> bool {
        contains(&self.ticketer, contract)
    }
    pub fn is_kernel_governance(&self, contract: &ContractKt1Hash) -> bool {
        contains(&self.kernel_governance, contract)
    }

    pub fn is_kernel_security_governance(&self, contract: &ContractKt1Hash) -> bool {
        contains(&self.kernel_security_governance, contract)
    }
}

fn fetch_tezos_contracts(
    host: &mut impl Runtime<true>,
    chain_configs: &[ChainConfiguration],
) -> TezosContracts {
    // FIXME: handle multi-chain
    let first_chain_config = chain_configs.first().unwrap();
    let chain_id = first_chain_config.chain_id;
    // 1. Fetch the kernel's ticketer, returns `None` if it is badly
    //    encoded or absent.
    let host = RelativeRuntime {
        host,
        root: world_state(&chain_id).unwrap(),
    };
    let ticketer = read_ticketer(&host);
    let host = host.host;
    // 2. Fetch the kernel's administrator, returns `None` if it is badly
    //    encoded or absent.
    let admin = read_admin(host);
    // 3. Fetch the sequencer governance, returns `None` if it is badly
    //    encoded or absent.
    let sequencer_governance = read_sequencer_governance(host);
    // 4. Fetch the kernel_governance contract, returns `None` if it is badly
    //    encoded or absent.
    let kernel_governance = read_kernel_governance(host);
    // 5. Fetch the kernel_security_governance contract, returns `None` if it is badly
    //    encoded or absent.
    let kernel_security_governance = read_kernel_security_governance(host);

    TezosContracts {
        ticketer,
        admin,
        sequencer_governance,
        kernel_governance,
        kernel_security_governance,
    }
}

pub fn fetch_limits(host: &mut impl Runtime<true>) -> Limits {
    let maximum_allowed_ticks =
        read_maximum_allowed_ticks(host).unwrap_or(MAX_ALLOWED_TICKS);

    let maximum_gas_limit =
        read_or_set_maximum_gas_per_transaction(host).unwrap_or(MAXIMUM_GAS_LIMIT);

    Limits {
        maximum_allowed_ticks,
        maximum_gas_limit,
    }
}

fn fetch_dal_configuration<Host: Runtime<true>>(
    host: &mut Host,
) -> Option<DalConfiguration> {
    let enable_dal = enable_dal(host).unwrap_or(false);
    if enable_dal {
        let slot_indices: Vec<u8> = dal_slots(host).unwrap_or(None)?;
        Some(DalConfiguration { slot_indices })
    } else {
        None
    }
}

fn init_chain_configurations_with_delayed_inboxes<Host: Runtime<true>>(
    host: &mut Host,
) -> anyhow::Result<Vec<ChainConfiguration>> {
    let chain_configs = crate::storage::read_chain_configurations(host);
    chain_configs
        .into_iter()
        .map(
            |storage::ChainConfiguration {
                 chain_id,
             }|
             -> anyhow::Result<ChainConfiguration> {
                let delayed_inbox = DelayedInbox::new(host, &chain_id)?;
                Ok(ChainConfiguration {
                    chain_id,
                    delayed_inbox,
                })
            },
        )
        .collect()
}

pub fn fetch_configuration<Host: Runtime<true>>(host: &mut Host) -> Configuration {
    let limits = fetch_limits(host);
    let sequencer = sequencer(host).unwrap_or_default();
    let enable_fa_bridge = is_enable_fa_bridge(host).unwrap_or_default();
    let dal: Option<DalConfiguration> = fetch_dal_configuration(host);
    let evm_node_flag = evm_node_flag(host).unwrap_or(false);
    match init_chain_configurations_with_delayed_inboxes(host) {
        Ok(chain_configurations) => {
            let tezos_contracts = fetch_tezos_contracts(host, &chain_configurations);
            match sequencer {
                Some(sequencer) => {
                    let delayed_bridge = match read_delayed_transaction_bridge(host) {
                        Some(bridge) => bridge,
                        None => {
                            // The sequencer must declare a delayed transaction bridge. This
                            // default value is only to facilitate the testing.
                            let default_bridge = ContractKt1Hash::from_base58_check(
                                "KT18amZmM5W7qDWVt2pH6uj7sCEd3kbzLrHT",
                            )
                            .unwrap();
                            log!(host, Error, "Failed to read the delayed transaction bridge address, defaulting to {:?}", default_bridge);
                            default_bridge
                        }
                    };
                    // Default to 5 minutes.
                    let max_blueprint_lookahead_in_seconds =
                        max_blueprint_lookahead_in_seconds(host)
                            .unwrap_or(DEFAULT_MAX_BLUEPRINT_LOOKAHEAD_IN_SECONDS);
                    Configuration {
                        tezos_contracts,
                        chain_configurations,
                        mode: ConfigurationMode::Sequencer {
                            sequencer,
                            dal,
                            evm_node_flag,
                            max_blueprint_lookahead_in_seconds,
                            delayed_bridge,
                        },
                        limits,
                        enable_fa_bridge,
                        garbage_collect_blocks: !evm_node_flag,
                    }
                }
                None => Configuration {
                    tezos_contracts,
                    chain_configurations,
                    mode: ConfigurationMode::Proxy,
                    limits,
                    enable_fa_bridge,
                    garbage_collect_blocks: !evm_node_flag,
                },
            }
        }
        Err(err) => {
            log!(host, Fatal, "The kernel failed to create a delayed inbox, reverting configuration to proxy ({:?})", err);
            Configuration {
                tezos_contracts: TezosContracts::default(),
                chain_configurations: vec![],
                mode: ConfigurationMode::Proxy,
                limits,
                enable_fa_bridge,
                garbage_collect_blocks: false,
            }
        }
    }
}
