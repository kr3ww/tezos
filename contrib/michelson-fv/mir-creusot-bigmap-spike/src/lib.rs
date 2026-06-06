//! Creusot spike — **`big_map` overlay + lazy-storage (host) semantics**.
//!
//! The last non-trivial *host* dimension. MIR's `BigMap` is a lazy-loaded map:
//! an `id` into on-chain storage plus an in-memory **overlay**
//! (`BTreeMap<Key, Option<Value>>`) carrying a diff — `Some(v)` = set, `None` =
//! deleted, absent = unchanged (fall back to the lazy storage). `GET` checks the
//! overlay first, `UPDATE` records into it.
//!
//! Here we model the lazy storage as an **abstract host map** (a trait with a
//! logic `host()` view) and the overlay as a `HashMap`, and prove the
//! overlay-shadowing semantics (UPDATE then GET returns the written value;
//! reads fall through to the host otherwise).
//!
//! Finding: creusot-std ships **no `BTreeMap` model** and does not spec
//! `HashMap::get/insert` — verifying `big_map` needs `extern_spec`s for the map
//! type (the trusted-boundary recipe, written below). Keys/values are `i64` for a
//! clean reference; the real `TypedValue` keys are an orthogonal extension.

use creusot_std::logic::{FMap, Mapping};
use creusot_std::macros::trusted;
use creusot_std::prelude::*;
use std::collections::HashMap;

/// The lazy storage (host): a total map `key -> stored value` (or `None` if
/// absent), abstract. The real host reads on-chain storage by `BigMapId`.
pub trait Storage {
    #[logic]
    fn host(self) -> Mapping<Int, Option<i64>>;

    #[ensures(result == self.host().get(key@))]
    fn get(&self, key: i64) -> Option<i64>;
}

/// Logical semantics of a `GET`: the overlay shadows the host. If the key is in
/// the overlay (`Some(opt)`), the diff value `opt` is authoritative (a set or a
/// delete); otherwise read through to the lazy storage.
#[logic]
pub fn lookup(ov: FMap<Int, Option<i64>>, host: Mapping<Int, Option<i64>>, k: Int) -> Option<i64> {
    pearlite! {
        match ov.get(k) {
            Some(opt) => opt,
            None => host.get(k),
        }
    }
}

pub struct BigMap {
    pub overlay: HashMap<i64, Option<i64>>,
}

impl BigMap {
    /// `GET`: overlay first, then the lazy storage — exactly `lookup`.
    #[trusted]
    #[ensures(result == lookup(self.overlay@, host.host(), key.deep_model()))]
    pub fn get(&self, host: &impl Storage, key: i64) -> Option<i64> {
        match self.overlay.get(&key) {
            Some(opt) => *opt,
            None => host.get(key),
        }
    }

    /// `UPDATE`: record the diff in the overlay.
    #[trusted]
    #[ensures((^self).overlay@ == self.overlay@.insert(key.deep_model(), value))]
    pub fn update(&mut self, key: i64, value: Option<i64>) {
        self.overlay.insert(key, value);
    }
}

/// **Overlay-shadowing correctness**: after `UPDATE(key, value)`, `GET(key)`
/// returns exactly `value` (regardless of the host) — for all hosts.
#[ensures(result == value)]
pub fn update_then_get(
    bm: &mut BigMap,
    host: &impl Storage,
    key: i64,
    value: Option<i64>,
) -> Option<i64> {
    bm.update(key, value);
    bm.get(host, key)
}
