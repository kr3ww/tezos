// SPDX-FileCopyrightText: 2025 Functori <contact@functori.com>
//
// SPDX-License-Identifier: MIT

use crate::hash::{BlockHash, ChainId, Contract};
use crate::Error;
use std::sync::Arc;

/// Trait to implement how value are represented in RPC as argument
pub trait RpcArg {
    fn to_path(&self) -> String;
}

impl RpcArg for u8 {
    fn to_path(&self) -> String {
        self.to_string()
    }
}

#[derive(Debug, uniffi::Enum)]
/// Chain RPC argument
// Follows [Lib_shell_services.Block_services.chain_arg](https://gitlab.com/tezos/tezos/-/blob/master/src/lib_shell_services/block_services.ml?ref_type=heads#L175) implementation
pub enum ChainArg {
    Main,
    Test,
    Hash { chain_id: Arc<ChainId> },
}

impl RpcArg for ChainArg {
    fn to_path(&self) -> String {
        match self {
            Self::Main => "main".to_owned(),
            Self::Test => "test".to_owned(),
            Self::Hash { chain_id } => chain_id.to_b58check(),
        }
    }
}

#[derive(Debug, uniffi::Enum)]
/// Block RPC argument
// Follows [Lib_shell_services.Block_services.blocks_arg](https://gitlab.com/tezos/tezos/-/blob/master/src/lib_shell_services/block_services.ml?ref_type=heads#L308) implementation
pub enum BlockArg {
    Genesis {
        offset: u32,
    },
    Head {
        offset: u32,
    },
    Caboose {
        offset: i32,
    },
    Checkpoint {
        offset: i32,
    },
    Savepoint {
        offset: i32,
    },
    Hash {
        block_hash: Arc<BlockHash>,
        offset: i32,
    },
    Level {
        level: u32,
        offset: i32,
    },
}

impl RpcArg for BlockArg {
    fn to_path(&self) -> String {
        use std::cmp::Ordering;
        match self {
            Self::Genesis { offset } => {
                if offset == &0 {
                    "genesis".to_owned()
                } else {
                    format!("genesis+{}", offset)
                }
            }
            Self::Head { offset } => {
                if offset == &0 {
                    "head".to_owned()
                } else {
                    format!("head-{}", offset)
                }
            }
            Self::Caboose { offset } => match offset.cmp(&0) {
                Ordering::Less => format!("caboose-{}", -offset),
                Ordering::Equal => "caboose".to_owned(),
                Ordering::Greater => format!("caboose+{offset}"),
            },
            Self::Checkpoint { offset } => match offset.cmp(&0) {
                Ordering::Less => format!("checkpoint-{}", -offset),
                Ordering::Equal => "checkpoint".to_owned(),
                Ordering::Greater => format!("checkpoint+{offset}"),
            },
            Self::Savepoint { offset } => match offset.cmp(&0) {
                Ordering::Less => format!("savepoint-{}", -offset),
                Ordering::Equal => "savepoint".to_owned(),
                Ordering::Greater => format!("savepoint+{offset}"),
            },
            Self::Hash { block_hash, offset } => match offset.cmp(&0) {
                Ordering::Less => format!("{block_hash}-{}", -offset),
                Ordering::Equal => block_hash.to_b58check(),
                Ordering::Greater => format!("{block_hash}+{offset}"),
            },
            Self::Level { level, offset } => match offset.cmp(&0) {
                Ordering::Less => format!("{level}-{}", -offset),
                Ordering::Equal => level.to_string(),
                Ordering::Greater => format!("{level}+{offset}"),
            },
        }
    }
}

// Follows [Proto_alpha.Lib_protocol.Contract_repr.rpc_arg](https://gitlab.com/tezos/tezos/-/blob/master/src/proto_alpha/lib_protocol/contract_repr.ml#L197) implementation
impl RpcArg for Contract {
    fn to_path(&self) -> String {
        self.to_b58check()
    }
}

#[cfg(test)]
mod arg_tests {
    use super::*;

    fn test_arg<T: RpcArg>(arg: T, path: &str) {
        assert_eq!(&arg.to_path(), path);
    }

    #[test]
    fn test_u8_arg() {
        test_arg(u8::MIN, "0");
        test_arg(u8::MAX, "255");
        test_arg(37, "37");
    }

    #[test]
    fn test_chain_arg() {
        test_arg(ChainArg::Main, "main");
        test_arg(ChainArg::Test, "test");
        test_arg(
            ChainArg::Hash {
                chain_id: Arc::new(ChainId::from_b58check("NetXdQprcVkpaWU").unwrap()),
            },
            "NetXdQprcVkpaWU",
        );
    }

    #[test]
    fn test_block_arg() {
        test_arg(BlockArg::Genesis { offset: 0 }, "genesis");
        test_arg(BlockArg::Genesis { offset: 1 }, "genesis+1");
        test_arg(BlockArg::Head { offset: 0 }, "head");
        test_arg(BlockArg::Head { offset: 1 }, "head-1");
        let block_arg = BlockArg::Caboose { offset: 0 };
        test_arg(block_arg, "caboose");
        let block_arg = BlockArg::Caboose { offset: 1 };
        test_arg(block_arg, "caboose+1");
        let block_arg = BlockArg::Caboose { offset: -1 };
        test_arg(block_arg, "caboose-1");
        let block_arg = BlockArg::Checkpoint { offset: 0 };
        test_arg(block_arg, "checkpoint");
        let block_arg = BlockArg::Checkpoint { offset: 1 };
        test_arg(block_arg, "checkpoint+1");
        let block_arg = BlockArg::Checkpoint { offset: -1 };
        test_arg(block_arg, "checkpoint-1");
        let block_arg = BlockArg::Savepoint { offset: 0 };
        test_arg(block_arg, "savepoint");
        let block_arg = BlockArg::Savepoint { offset: 1 };
        test_arg(block_arg, "savepoint+1");
        let block_arg = BlockArg::Savepoint { offset: -1 };
        test_arg(block_arg, "savepoint-1");
        let block_hash = Arc::new(
            BlockHash::from_b58check("BLockGenesisGenesisGenesisGenesisGenesisf79b5d1CoW2")
                .unwrap(),
        );
        let block_arg = BlockArg::Hash {
            block_hash: block_hash.clone(),
            offset: 0,
        };
        test_arg(
            block_arg,
            "BLockGenesisGenesisGenesisGenesisGenesisf79b5d1CoW2",
        );
        let block_arg = BlockArg::Hash {
            block_hash: block_hash.clone(),
            offset: 1,
        };
        test_arg(
            block_arg,
            "BLockGenesisGenesisGenesisGenesisGenesisf79b5d1CoW2+1",
        );
        let block_arg = BlockArg::Hash {
            block_hash: block_hash.clone(),
            offset: -1,
        };
        test_arg(
            block_arg,
            "BLockGenesisGenesisGenesisGenesisGenesisf79b5d1CoW2-1",
        );
        let block_arg = BlockArg::Level {
            level: 100,
            offset: 0,
        };
        test_arg(block_arg, "100");
        let block_arg = BlockArg::Level {
            level: 100,
            offset: 1,
        };
        test_arg(block_arg, "100+1");
        let block_arg = BlockArg::Level {
            level: 100,
            offset: -1,
        };
        test_arg(block_arg, "100-1");
    }

    #[test]
    fn test_contract_arg() {
        let contract = Contract::from_b58check("tz1SUWNMC3hUdBRzzrbTbiuGPH1KFVifTQw7").unwrap();
        test_arg(contract, "tz1SUWNMC3hUdBRzzrbTbiuGPH1KFVifTQw7");
        let contract = Contract::from_b58check("KT1S5cQmS4wXjG7JubRUCWzH3DaU7S2XfeFT").unwrap();
        test_arg(contract, "KT1S5cQmS4wXjG7JubRUCWzH3DaU7S2XfeFT");
    }
}

/// URL path builder that helps to build path of a URL
// Follows [OCaml Resto.Path](https://gitlab.com/tezos/tezos/-/blob/master/resto/src/resto.mli#L177) patterns
struct UrlPathBuilder<'a> {
    path_segment: url::PathSegmentsMut<'a>,
}

impl UrlPathBuilder<'_> {
    /// Add a path segment defined by [path].
    pub fn add_suffix(&mut self, path: &str) -> &mut Self {
        self.path_segment.push(&path);
        self
    }

    /// Add a path segment representing the [arg] argument.
    pub fn add_arg<Arg: RpcArg>(&mut self, arg: &Arg) -> &mut Self {
        self.path_segment.push(&arg.to_path());
        self
    }
}

/// URL query builder that helps to build query of a URL
// Follows [OCaml Resto.Query](https://gitlab.com/tezos/tezos/-/blob/master/resto/src/resto.mli#L368) patterns
struct UrlQueryBuilder<'a> {
    serializer: url::form_urlencoded::Serializer<'a, url::UrlQuery<'a>>,
}

impl UrlQueryBuilder<'_> {
    /// Add a field to the query parameters with key [name] and value [value].
    pub fn field<Arg: RpcArg>(&mut self, name: &str, value: Arg) -> &mut Self {
        self.serializer.append_pair(name, &value.to_path());
        self
    }

    /// Add a field to the query parameters with key [name] and value [value] if [value] is Some.
    pub fn field_opt<Arg: RpcArg>(&mut self, name: &str, value: Option<Arg>) -> &mut Self {
        if let Some(value) = value {
            self.field(name, value);
        }
        self
    }

    /// Add a flag to the query parameters with key [name] if [value] is true.
    pub fn flag(&mut self, name: &str, value: bool) -> &mut Self {
        if value {
            self.serializer.append_key_only(name);
        }
        self
    }

    /// Finalize the query parameters. It remove the trailing `?` if no parameters have been added.
    pub fn seal(&mut self) {
        let url = self.serializer.finish();

        if url.query().is_some_and(|query| query.is_empty()) {
            url.set_query(None)
        }
    }
}

#[derive(Debug, Clone)]
/// URL builder that helps to build a URL.
struct UrlBuilder {
    // Invariant: `url` is a [base
    // url](https://docs.rs/url/latest/url/index.html#url-parsing-and-data-structures).
    url: url::Url,
}

impl UrlBuilder {
    /// Create a URL builder from `base_url`. `base_url` should be a base URL.
    pub fn from_base_url(base_url: &str) -> Result<Self, url::ParseError> {
        Ok(Self {
            // The `join` function will guarantee that `url` is
            // not cannot-be-a-base. (See
            // https://docs.rs/url/latest/url/struct.Url.html#errors-2)
            url: url::Url::parse(base_url)?.join("")?,
        })
    }

    /// Create a query builder for the URL.
    pub fn query_builder(&mut self) -> UrlQueryBuilder<'_> {
        UrlQueryBuilder {
            serializer: self.url.query_pairs_mut(),
        }
    }

    /// Create a path builder for the URL.
    pub fn path_builder(&mut self) -> UrlPathBuilder<'_> {
        UrlPathBuilder {
            path_segment: self
                .url
                .path_segments_mut()
                .expect("Getting path segments from a base url"),
        }
    }

    /// Build the URL.
    pub fn build(&mut self) -> String {
        self.url.to_string()
    }
}

#[derive(Debug, uniffi::Object)]
/// RPC handler that handle URL building for Tezos RPC.
pub struct RpcHandler {
    url_builder: UrlBuilder,
}

#[uniffi::export]
impl RpcHandler {
    #[uniffi::constructor]
    /// Create a Rpc handler for Tezos Rpc.
    /// `base_url` will be use for each URL building and should be a base URL.
    pub fn new(base_url: &str) -> Result<Self, Error> {
        Ok(Self {
            url_builder: UrlBuilder::from_base_url(base_url)?,
        })
    }

    /// Build the URL: `/chains/<chain_id>/blocks/<block_id>/context/contracts/<contract_id>/balance`
    pub fn build_contract_balance_url(
        &self,
        chain: &ChainArg,
        block: &BlockArg,
        contract: &Contract,
    ) -> String {
        let mut url_builder = self.url_builder.clone();

        url_builder
            .path_builder()
            .add_suffix("chains")
            .add_arg(chain)
            .add_suffix("blocks")
            .add_arg(block)
            .add_suffix("context")
            .add_suffix("contracts")
            .add_arg(contract)
            .add_suffix("balance");

        url_builder.build()
    }

    /// Build the URL: `/chains/<chain_id>/blocks/<block_id>/context/contracts/<contract_id>/staked_balance`
    pub fn build_contract_staked_balance_url(
        &self,
        chain: &ChainArg,
        block: &BlockArg,
        contract: &Contract,
    ) -> String {
        let mut url_builder = self.url_builder.clone();

        url_builder
            .path_builder()
            .add_suffix("chains")
            .add_arg(chain)
            .add_suffix("blocks")
            .add_arg(block)
            .add_suffix("context")
            .add_suffix("contracts")
            .add_arg(contract)
            .add_suffix("staked_balance");

        url_builder.build()
    }

    /// Build the URL: `/chains/<chain_id>/blocks/<block_id>/context/contracts/<contract_id>/unstaked_frozen_balance`
    pub fn build_contract_unstaked_frozen_balance_url(
        &self,
        chain: &ChainArg,
        block: &BlockArg,
        contract: &Contract,
    ) -> String {
        let mut url_builder = self.url_builder.clone();

        url_builder
            .path_builder()
            .add_suffix("chains")
            .add_arg(chain)
            .add_suffix("blocks")
            .add_arg(block)
            .add_suffix("context")
            .add_suffix("contracts")
            .add_arg(contract)
            .add_suffix("unstaked_frozen_balance");

        url_builder.build()
    }

    /// Build the URL: `/chains/<chain_id>/blocks/<block_id>/context/contracts/<contract_id>/unstaked_finalizable_balance`
    pub fn build_contract_unstaked_finalizable_balance_url(
        &self,
        chain: &ChainArg,
        block: &BlockArg,
        contract: &Contract,
    ) -> String {
        let mut url_builder = self.url_builder.clone();

        url_builder
            .path_builder()
            .add_suffix("chains")
            .add_arg(chain)
            .add_suffix("blocks")
            .add_arg(block)
            .add_suffix("context")
            .add_suffix("contracts")
            .add_arg(contract)
            .add_suffix("unstaked_finalizable_balance");

        url_builder.build()
    }

    /// Build the URL: `/chains/<chain_id>/blocks/<block_id>/context/contracts/<contract_id>/delegate`
    pub fn build_contract_delegate_url(
        &self,
        chain: &ChainArg,
        block: &BlockArg,
        contract: &Contract,
    ) -> String {
        let mut url_builder = self.url_builder.clone();

        url_builder
            .path_builder()
            .add_suffix("chains")
            .add_arg(chain)
            .add_suffix("blocks")
            .add_arg(block)
            .add_suffix("context")
            .add_suffix("contracts")
            .add_arg(contract)
            .add_suffix("delegate");

        url_builder.build()
    }

    #[uniffi::method(default(version = None, successor_level = false))]
    /// Build the URL: `/chains/<chain_id>/blocks/<block_id>/helpers/scripts/simulate_operation?version=<version>&successor_level`
    pub fn build_simulate_operation_url(
        &self,
        chain: &ChainArg,
        block: &BlockArg,
        version: Option<u8>,
        successor_level: bool,
    ) -> String {
        let mut url_builder = self.url_builder.clone();

        url_builder
            .path_builder()
            .add_suffix("chains")
            .add_arg(chain)
            .add_suffix("blocks")
            .add_arg(block)
            .add_suffix("helpers")
            .add_suffix("scripts")
            .add_suffix("simulate_operation");

        url_builder
            .query_builder()
            .field_opt("version", version)
            .flag("successor_level", successor_level)
            .seal();

        url_builder.build()
    }

    #[uniffi::method(default(r#async = false, chain = None))]
    /// Build the URL: `/injection/operation?async&chain=<chain>`
    pub fn build_inject_operation_url(&self, r#async: bool, chain: Option<ChainArg>) -> String {
        let mut url_builder = self.url_builder.clone();

        url_builder
            .path_builder()
            .add_suffix("injection")
            .add_suffix("operation");

        url_builder
            .query_builder()
            .flag("async", r#async)
            .field_opt("chain", chain)
            .seal();

        url_builder.build()
    }

    /// Build the URL: `/chains/<chain_id>/blocks/<block_id>/protocols`
    pub fn build_block_protocols_url(&self, chain: &ChainArg, block: &BlockArg) -> String {
        let mut url_builder = self.url_builder.clone();

        url_builder
            .path_builder()
            .add_suffix("chains")
            .add_arg(chain)
            .add_suffix("blocks")
            .add_arg(block)
            .add_suffix("protocols");

        url_builder.build()
    }

    /// Build the URL: `/chains/<chain_id>/chain_id`
    pub fn build_chain_id_url(&self, chain: &ChainArg) -> String {
        let mut url_builder = self.url_builder.clone();

        url_builder
            .path_builder()
            .add_suffix("chains")
            .add_arg(chain)
            .add_suffix("chain_id");

        url_builder.build()
    }

    /// Build the URL: `/chains/<chain_id>/is_bootstrapped`
    pub fn build_chain_is_bootstrapped_url(&self, chain: &ChainArg) -> String {
        let mut url_builder = self.url_builder.clone();

        url_builder
            .path_builder()
            .add_suffix("chains")
            .add_arg(chain)
            .add_suffix("is_bootstrapped");

        url_builder.build()
    }

    /// Build the URL: `/chains/<chain_id>/blocks/<block_id>/context/constants`
    pub fn build_protocol_constants_url(&self, chain: &ChainArg, block: &BlockArg) -> String {
        let mut url_builder = self.url_builder.clone();

        url_builder
            .path_builder()
            .add_suffix("chains")
            .add_arg(chain)
            .add_suffix("blocks")
            .add_arg(block)
            .add_suffix("context")
            .add_suffix("constants");

        url_builder.build()
    }
}

#[cfg(test)]
mod url_tests {
    use super::*;

    #[test]
    fn test_contract_balance_url() {
        let rpc_handler = RpcHandler::new("http://dummy").unwrap();
        let chain = ChainArg::Main;
        let block = BlockArg::Head { offset: 0 };
        let contract = Contract::from_b58check("tz3PgFHdYvEGEbUo1pUJmuNH8fgc8cwARKfC").unwrap();
        let url = rpc_handler.build_contract_balance_url(&chain, &block, &contract);
        assert_eq!(&url, "http://dummy/chains/main/blocks/head/context/contracts/tz3PgFHdYvEGEbUo1pUJmuNH8fgc8cwARKfC/balance");
    }

    #[test]
    fn test_contract_staked_balance_url() {
        let rpc_handler = RpcHandler::new("http://dummy").unwrap();
        let chain = ChainArg::Main;
        let block = BlockArg::Head { offset: 0 };
        let contract = Contract::from_b58check("tz3PgFHdYvEGEbUo1pUJmuNH8fgc8cwARKfC").unwrap();
        let url = rpc_handler.build_contract_staked_balance_url(&chain, &block, &contract);
        assert_eq!(&url, "http://dummy/chains/main/blocks/head/context/contracts/tz3PgFHdYvEGEbUo1pUJmuNH8fgc8cwARKfC/staked_balance");
    }

    #[test]
    fn test_contract_unstaked_frozen_balance_url() {
        let rpc_handler = RpcHandler::new("http://dummy").unwrap();
        let chain = ChainArg::Main;
        let block = BlockArg::Head { offset: 0 };
        let contract = Contract::from_b58check("tz3PgFHdYvEGEbUo1pUJmuNH8fgc8cwARKfC").unwrap();
        let url = rpc_handler.build_contract_unstaked_frozen_balance_url(&chain, &block, &contract);
        assert_eq!(&url, "http://dummy/chains/main/blocks/head/context/contracts/tz3PgFHdYvEGEbUo1pUJmuNH8fgc8cwARKfC/unstaked_frozen_balance");
    }

    #[test]
    fn test_contract_unstaked_finalizable_balance_url() {
        let rpc_handler = RpcHandler::new("http://dummy").unwrap();
        let chain = ChainArg::Main;
        let block = BlockArg::Head { offset: 0 };
        let contract = Contract::from_b58check("tz3PgFHdYvEGEbUo1pUJmuNH8fgc8cwARKfC").unwrap();
        let url =
            rpc_handler.build_contract_unstaked_finalizable_balance_url(&chain, &block, &contract);
        assert_eq!(&url, "http://dummy/chains/main/blocks/head/context/contracts/tz3PgFHdYvEGEbUo1pUJmuNH8fgc8cwARKfC/unstaked_finalizable_balance");
    }

    #[test]
    fn test_contract_delegate_url() {
        let rpc_handler = RpcHandler::new("http://dummy").unwrap();
        let chain = ChainArg::Main;
        let block = BlockArg::Head { offset: 0 };
        let contract = Contract::from_b58check("tz3PgFHdYvEGEbUo1pUJmuNH8fgc8cwARKfC").unwrap();
        let url = rpc_handler.build_contract_delegate_url(&chain, &block, &contract);
        assert_eq!(&url, "http://dummy/chains/main/blocks/head/context/contracts/tz3PgFHdYvEGEbUo1pUJmuNH8fgc8cwARKfC/delegate");
    }

    #[test]
    fn test_simulate_operation_url() {
        let rpc_handler = RpcHandler::new("http://dummy").unwrap();
        let chain = ChainArg::Main;
        let block = BlockArg::Head { offset: 0 };
        let url = rpc_handler.build_simulate_operation_url(&chain, &block, None, false);
        assert_eq!(
            &url,
            "http://dummy/chains/main/blocks/head/helpers/scripts/simulate_operation"
        );
        let version = 1;
        let successor_level = true;
        let url = rpc_handler.build_simulate_operation_url(
            &chain,
            &block,
            Some(version),
            successor_level,
        );
        assert_eq!(
                &url,
                "http://dummy/chains/main/blocks/head/helpers/scripts/simulate_operation?version=1&successor_level"
            );
    }

    #[test]
    fn test_inject_operation_url() {
        let rpc_handler = RpcHandler::new("http://dummy").unwrap();
        let url = rpc_handler.build_inject_operation_url(false, None);
        assert_eq!(&url, "http://dummy/injection/operation");
        let r#async = true;
        let chain = ChainArg::Test;
        let url = rpc_handler.build_inject_operation_url(r#async, Some(chain));
        assert_eq!(&url, "http://dummy/injection/operation?async&chain=test");
    }

    #[test]
    fn test_block_protocols_url() {
        let rpc_handler = RpcHandler::new("http://dummy").unwrap();
        let chain = ChainArg::Main;
        let block = BlockArg::Head { offset: 0 };
        let url = rpc_handler.build_block_protocols_url(&chain, &block);
        assert_eq!(&url, "http://dummy/chains/main/blocks/head/protocols");
    }

    #[test]
    fn test_chain_id_url() {
        let rpc_handler = RpcHandler::new("http://dummy").unwrap();
        let chain = ChainArg::Main;
        let url = rpc_handler.build_chain_id_url(&chain);
        assert_eq!(&url, "http://dummy/chains/main/chain_id");
    }

    #[test]
    fn test_chain_is_bootstrapped_url() {
        let rpc_handler = RpcHandler::new("http://dummy").unwrap();
        let chain = ChainArg::Main;
        let url = rpc_handler.build_chain_is_bootstrapped_url(&chain);
        assert_eq!(&url, "http://dummy/chains/main/is_bootstrapped");
    }

    #[test]
    fn test_protocol_constants_url() {
        let rpc_handler = RpcHandler::new("http://dummy").unwrap();
        let chain = ChainArg::Main;
        let block = BlockArg::Head { offset: 0 };
        let url = rpc_handler.build_protocol_constants_url(&chain, &block);
        assert_eq!(
            &url,
            "http://dummy/chains/main/blocks/head/context/constants"
        );
    }
}
