//! Grind batch **G13** — remaining host / collection ops: `EMIT`, `VIEW`,
//! `GET_AND_UPDATE` (map), `SELF`.
//!
//! `EMIT` (emit an event = an operation), `VIEW` (call another contract's view, a
//! host lookup), `SELF` (push this contract) on the host-trait recipe; `GET_AND_UPDATE`
//! on the `FMap` boundary (returns the old binding and applies the update atomically).

use creusot_std::logic::{FMap, Mapping};
use creusot_std::macros::trusted;
use creusot_std::prelude::*;
use std::collections::HashMap;

pub trait Context {
    #[logic]
    fn self_addr(self) -> Int;
    /// Result of a view call `(addr, name, arg) -> option result` (opaque host).
    #[logic]
    fn view_result(self, addr: Int, arg: Int) -> Option<i64>;

    #[ensures(result@ == self.self_addr())]
    fn read_self(&self) -> i64;
    #[ensures(result == self.view_result(addr@, arg@))]
    fn call_view(&self, addr: i64, arg: i64) -> Option<i64>;
}

pub enum Operation {
    /// `EMIT`: an event carrying a tag + payload.
    Event { tag: i64, payload: i64 },
}

/// `SELF` / `SELF_ADDRESS`: this contract.
#[ensures(result@ == ctx.self_addr())]
pub fn self_(ctx: &impl Context) -> i64 {
    ctx.read_self()
}

/// `VIEW`: call a view and return exactly the host's verdict.
#[ensures(result == ctx.view_result(addr@, arg@))]
pub fn view(ctx: &impl Context, addr: i64, arg: i64) -> Option<i64> {
    ctx.call_view(addr, arg)
}

/// `EMIT`: append an event operation carrying exactly the requested tag/payload.
#[ensures((^ops)@ == ops@.push_back(Operation::Event { tag, payload }))]
pub fn emit(ops: &mut Vec<Operation>, tag: i64, payload: i64) {
    ops.push(Operation::Event { tag, payload });
}

// --- GET_AND_UPDATE on a map -------------------------------------------------

pub struct Map(HashMap<i64, i64>);

impl Map {
    #[logic(opaque)]
    pub fn model(self) -> FMap<Int, i64> {
        dead
    }

    /// `GET_AND_UPDATE`: return the previous binding of `key` and apply the update
    /// (`Some v` = set, `None` = delete) — atomically.
    #[trusted]
    #[ensures(result == self.model().get(key@))]
    #[ensures(match value {
        Some(v) => (^self).model() == self.model().insert(key@, v),
        None => (^self).model() == self.model().remove(key@),
    })]
    pub fn get_and_update(&mut self, key: i64, value: Option<i64>) -> Option<i64> {
        let old = self.0.get(&key).copied();
        match value {
            Some(v) => { self.0.insert(key, v); }
            None => { self.0.remove(&key); }
        }
        old
    }
}

/// **Law:** `GET_AND_UPDATE(k, Some v)` returns the old binding *and* leaves `k`
/// bound to `v` (a later `GET` would see `v`).
#[ensures(result == old_v(m, key))]
#[ensures((^m).model().get(key@) == Some(value))]
pub fn get_and_update_sets(m: &mut Map, key: i64, value: i64) -> Option<i64> {
    m.get_and_update(key, Some(value))
}

#[logic]
pub fn old_v(m: &Map, key: i64) -> Option<i64> {
    pearlite! { m.model().get(key@) }
}
