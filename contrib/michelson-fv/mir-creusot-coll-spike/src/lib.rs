//! Creusot spike — **map / set collection instructions** (`EMPTY_MAP`/`GET`/
//! `MEM`/`UPDATE`/`SIZE`, and the `set` variants `EMPTY_SET`/`MEM`/`UPDATE`).
//!
//! Michelson `map`/`set` are persistent finite maps. The runtime container
//! (`BTreeMap`) has no creusot-std model, so it is a **trusted boundary** (same as
//! `big_map`): each operation is `#[trusted]` with an `#[ensures]` stated against
//! the `FMap` logic model. On top of that boundary, the instruction *laws*
//! (`GET`/`MEM` after `UPDATE`, `EMPTY` empty, `SIZE`) are proven **non-trusted**.
//!
//! `set` is the `map` with `Unit` values, so `MEM`/`UPDATE`/`SIZE` are shared.
//! Keys/values are `i64` for a clean reference; real `TypedValue` keys are an
//! orthogonal extension (`DeepModel`, as in `big_map`).

use creusot_std::logic::FMap;
use creusot_std::macros::trusted;
use creusot_std::prelude::*;
use std::collections::HashMap;

/// A Michelson `map` value. Model: an `FMap<Int, i64>`.
pub struct Map(HashMap<i64, i64>);

impl Map {
    /// Logic model of the container.
    #[logic(opaque)]
    pub fn model(self) -> FMap<Int, i64> {
        dead
    }

    /// `EMPTY_MAP`: the empty map.
    #[trusted]
    #[ensures(result.model() == FMap::empty())]
    pub fn empty() -> Map {
        Map(HashMap::new())
    }

    /// `MEM`: is `key` bound?
    #[trusted]
    #[ensures(result == self.model().contains(key@))]
    pub fn mem(&self, key: i64) -> bool {
        self.0.contains_key(&key)
    }

    /// `GET`: lookup `key`.
    #[trusted]
    #[ensures(result == self.model().get(key@))]
    pub fn get(&self, key: i64) -> Option<i64> {
        self.0.get(&key).copied()
    }

    /// `SIZE`: number of bindings.
    #[trusted]
    #[ensures(result@ == self.model().len())]
    pub fn size(&self) -> usize {
        self.0.len()
    }

    /// `UPDATE(key, Some v)`: bind; `UPDATE(key, None)`: unbind.
    #[trusted]
    #[ensures(match value {
        Some(v) => (^self).model() == self.model().insert(key@, v),
        None => (^self).model() == self.model().remove(key@),
    })]
    pub fn update(&mut self, key: i64, value: Option<i64>) {
        match value {
            Some(v) => { self.0.insert(key, v); }
            None => { self.0.remove(&key); }
        }
    }
}

// --- instruction laws, proven on top of the trusted boundary ---------------

/// `UPDATE(k, Some v)` then `GET(k)` returns `Some(v)`.
#[ensures(result == Some(value))]
pub fn get_after_set(m: &mut Map, key: i64, value: i64) -> Option<i64> {
    m.update(key, Some(value));
    m.get(key)
}

/// `UPDATE(k, Some v)` then `MEM(k)` is `true`.
#[ensures(result == true)]
pub fn mem_after_set(m: &mut Map, key: i64, value: i64) -> bool {
    m.update(key, Some(value));
    m.mem(key)
}

/// `UPDATE(k, None)` then `GET(k)` returns `None`.
#[ensures(result == None)]
pub fn get_after_remove(m: &mut Map, key: i64) -> Option<i64> {
    m.update(key, None);
    m.get(key)
}

/// `UPDATE(k, None)` then `MEM(k)` is `false`.
#[ensures(result == false)]
pub fn mem_after_remove(m: &mut Map, key: i64) -> bool {
    m.update(key, None);
    m.mem(key)
}

/// `GET` on a fresh `EMPTY_MAP` is always `None`; its `SIZE` is `0`.
#[ensures(result == None)]
pub fn get_empty(key: i64) -> Option<i64> {
    let m = Map::empty();
    proof_assert!(m.model().len() == 0);
    m.get(key)
}

/// Updating an unbound key with `Some` grows `SIZE` by exactly one.
#[requires(!m.model().contains(key@))]
#[ensures((^m).model().len() == m.model().len() + 1)]
pub fn size_after_insert_fresh(m: &mut Map, key: i64, value: i64) {
    let before = snapshot!(m.model());
    m.update(key, Some(value));
    proof_assert!(!before.contains(key@));
    proof_assert!(m.model() == before.insert(key@, value));
}
