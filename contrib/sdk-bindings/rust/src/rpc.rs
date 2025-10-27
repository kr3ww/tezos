// SPDX-FileCopyrightText: 2025 Functori <contact@functori.com>
//
// SPDX-License-Identifier: MIT

use crate::hash::{BlockHash, ChainId};
use crate::Error;
use std::sync::Arc;

/// Trait to implement how value are represented in RPC as argument
pub trait RpcArg {
    fn to_path(&self) -> String;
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

#[cfg(test)]
mod arg_tests {
    use super::*;

    fn test_arg<T: RpcArg>(arg: T, path: &str) {
        assert_eq!(&arg.to_path(), path);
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
}
