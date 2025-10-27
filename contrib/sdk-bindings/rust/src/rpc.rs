// SPDX-FileCopyrightText: 2025 Functori <contact@functori.com>
//
// SPDX-License-Identifier: MIT

use crate::Error;

/// Trait to implement how value are represented in RPC as argument
pub trait RpcArg {
    fn to_path(&self) -> String;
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
