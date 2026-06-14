//! Creusot spike — **M5: de-trust the map container boundary** by proving a
//! faithful *persistent representation* satisfies the `FMap` laws the proofs
//! assume (audit 2026-06-14).
//!
//! `mir-creusot-coll-spike` models Michelson `map`/`set` against the `FMap` logic
//! model, but the connection real-container ↔ `FMap` is a **trusted boundary**:
//! the runtime map container (prod `BTreeMap`; `coll-spike` uses a `HashMap`
//! stand-in) has no creusot-std model, so `Map::model()` is
//! `#[logic(opaque)]` (`dead`) and each op (`empty`/`get`/`mem`/`update`) is
//! `#[trusted]` with an `#[ensures]` *asserting* its effect on `model()`. That is
//! assumption **M5** (dashboard `#row-m5`): "the abstract `FMap`/cons-list
//! container laws match `MichelsonList`/`BTreeMap`".
//!
//! This spike removes that trust for the `map` half. Michelson maps are
//! **persistent** values, so the faithful representation is a persistent
//! last-write-wins binding log (a cons-list of `Bind`/`Unbind` entries — the same
//! shape the dashboard already uses for `Code`). On it:
//!   - `model()` is **defined, not opaque** — folded into an `FMap`;
//!   - every op (`empty`/`get`/`mem`/`update`) is **proved, NOT `#[trusted]`**,
//!     to satisfy exactly the `coll-spike` ensures;
//!   - a structural-induction lemma proves `lookup ≡ model().get`, so the
//!     executable front-scan agrees with the `FMap` model.
//!
//! The only remaining trust is creusot-std's `FMap`/`Mapping` laws (its verified
//! core — NOT M5). Faithfulness to `BTreeMap`: the persistent log is
//! observationally equivalent to `BTreeMap` on `GET`/`MEM`/`UPDATE` (a finite
//! partial function); `BTreeMap`'s ordering/balancing is unobservable through
//! this interface. (`SIZE` over a log needs distinct-live-key counting — scoped
//! out here; this spike de-trusts the get/mem/update laws.)

use creusot_std::logic::FMap;
use creusot_std::prelude::*;

/// A persistent Michelson `map` value: a last-write-wins binding log. The newest
/// binding is at the head, so a front-to-back scan observes last-write-wins.
/// `Bind(k, v, rest)` = `UPDATE(k, Some v)`; `Unbind(k, rest)` = `UPDATE(k, None)`.
pub enum PMap {
    Nil,
    Bind(i64, i64, Box<PMap>),
    Unbind(i64, Box<PMap>),
}

impl PMap {
    /// Concrete logic semantics: the value the map binds `key` to (front-scan,
    /// last-write-wins). This replaces the `coll-spike`'s opaque `model()`.
    #[logic(open)]
    pub fn lookup(self, key: Int) -> Option<i64> {
        pearlite! {
            match self {
                PMap::Nil => None,
                PMap::Bind(k, v, rest) => if k@ == key { Some(v) } else { rest.lookup(key) },
                PMap::Unbind(k, rest) => if k@ == key { None } else { rest.lookup(key) },
            }
        }
    }

    /// The `FMap` model, **defined** (not opaque) by folding the log: each entry
    /// is applied on top of the rest, so the head (newest) wins.
    #[logic(open)]
    pub fn model(self) -> FMap<Int, i64> {
        pearlite! {
            match self {
                PMap::Nil => FMap::empty(),
                PMap::Bind(k, v, rest) => rest.model().insert(k@, v),
                PMap::Unbind(k, rest) => rest.model().remove(k@),
            }
        }
    }

    /// **Repr-equivalence lemma (proof by structural induction):** the concrete
    /// front-scan semantics equals the `FMap` model's `get`. Discharged using
    /// `FMap::insert`/`remove`'s `to_mapping().set` laws + `Mapping`'s set/get.
    #[logic]
    #[ensures(self.lookup(key) == self.model().get(key))]
    pub fn lemma_lookup_eq_model(self, key: Int) {
        match self {
            PMap::Nil => {}
            PMap::Bind(_, _, rest) => {
                rest.lemma_lookup_eq_model(key);
            }
            PMap::Unbind(_, rest) => {
                rest.lemma_lookup_eq_model(key);
            }
        }
    }

    /// Number of `Bind`/`Unbind` entries in the log (structural size). Used only
    /// as a memory-fits bound for `SIZE`: it strictly decreases through the
    /// recursion, so a bound on it propagates cleanly (unlike the live count,
    /// which an `Unbind` can grow by one in the tail).
    #[logic(open)]
    #[ensures(result >= 0)]
    pub fn entries(self) -> Int {
        pearlite! {
            match self {
                PMap::Nil => 0,
                PMap::Bind(_, _, rest) => 1 + rest.entries(),
                PMap::Unbind(_, rest) => 1 + rest.entries(),
            }
        }
    }

    /// **Live key count never exceeds the entry count** (induction). Lets a
    /// memory-fits bound on `entries` carry over to `model().len()`.
    #[logic]
    #[ensures(self.model().len() <= self.entries())]
    pub fn lemma_len_le_entries(self) {
        match self {
            PMap::Nil => {}
            PMap::Bind(_, _, rest) => {
                rest.lemma_len_le_entries();
            }
            PMap::Unbind(_, rest) => {
                rest.lemma_len_le_entries();
            }
        }
    }
}

// --- the container ops, PROVED (not #[trusted]) against the concrete model -----

/// `EMPTY_MAP`. Was `#[trusted]` in `coll-spike`; here proved.
#[ensures(result.model() == FMap::empty())]
#[ensures(forall<k: Int> result.lookup(k) == None)]
pub fn empty() -> PMap {
    PMap::Nil
}

/// `UPDATE(key, value)`. Was `#[trusted]`; here the model relation is by
/// construction of the fold — proved, matching the `coll-spike` ensures exactly.
#[ensures(match value {
    Some(v) => result.model() == m.model().insert(key@, v),
    None => result.model() == m.model().remove(key@),
})]
pub fn update(m: PMap, key: i64, value: Option<i64>) -> PMap {
    match value {
        Some(v) => PMap::Bind(key, v, Box::new(m)),
        None => PMap::Unbind(key, Box::new(m)),
    }
}

/// `GET`. Was `#[trusted]`; here the executable front-scan is proved to equal
/// `lookup`, then the lemma lifts it to `model().get` — no trust.
#[ensures(result == m.lookup(key@))]
#[ensures(result == m.model().get(key@))]
pub fn get(m: &PMap, key: i64) -> Option<i64> {
    proof_assert!(m.lemma_lookup_eq_model(key@); true);
    match m {
        PMap::Nil => None,
        PMap::Bind(k, v, rest) => {
            if *k == key {
                Some(*v)
            } else {
                get(rest, key)
            }
        }
        PMap::Unbind(k, rest) => {
            if *k == key {
                None
            } else {
                get(rest, key)
            }
        }
    }
}

/// `MEM`. Was `#[trusted]`; here proved via `get`/`lookup` ≡ `model`.
#[ensures(result == m.model().contains(key@))]
pub fn mem(m: &PMap, key: i64) -> bool {
    let r = get(m, key);
    r.is_some()
}

/// `SIZE`: number of live bindings — the **last** `coll-spike` `#[trusted]` op,
/// here proved against `model().len()` (no trust). The dedup mirrors
/// `BTreeMap::len`'s cached count: a binding grows the count only if the key was
/// not already live. The `usize` result fits because the live count is bounded by
/// the entry count (`lemma_len_le_entries`), and the entry count fits memory
/// (precondition) — the bound the live count alone could not provide (an `Unbind`
/// tail can hold one more live key than the node).
#[requires(m.entries() <= u64::MAX@)]
#[ensures(result@ == m.model().len())]
pub fn size(m: &PMap) -> usize {
    match m {
        PMap::Nil => 0,
        PMap::Bind(k, v, rest) => {
            proof_assert!(m.model() == rest.model().insert((*k)@, *v));
            proof_assert!(rest.lemma_len_le_entries(); true); // rest.len <= rest.entries <= MAX-1
            let s = size(rest);
            if get(rest, *k).is_some() {
                proof_assert!(rest.model().contains((*k)@));
                s
            } else {
                proof_assert!(!rest.model().contains((*k)@));
                s + 1 // no overflow: s == rest.len <= rest.entries < u64::MAX
            }
        }
        PMap::Unbind(k, rest) => {
            proof_assert!(m.model() == rest.model().remove((*k)@));
            let s = size(rest);
            if get(rest, *k).is_some() {
                // contains ⟹ remove len == len-1, and len() >= 0 ⟹ len >= 1, so s-1 sound
                proof_assert!(rest.model().contains((*k)@));
                proof_assert!(rest.model().remove((*k)@).len() >= 0);
                proof_assert!(rest.model().remove((*k)@).len() == rest.model().len() - 1);
                proof_assert!(rest.model().len() >= 1);
                s - 1
            } else {
                proof_assert!(!rest.model().contains((*k)@));
                s
            }
        }
    }
}

// --- instruction laws, now resting on a PROVEN boundary (no #[trusted]) --------

/// `UPDATE(k, Some v)` then `GET(k)` = `Some v`.
#[ensures(result == Some(value))]
pub fn get_after_set(m: PMap, key: i64, value: i64) -> Option<i64> {
    let m2 = update(m, key, Some(value));
    get(&m2, key)
}

/// `UPDATE(k, None)` then `GET(k)` = `None`.
#[ensures(result == None)]
pub fn get_after_remove(m: PMap, key: i64) -> Option<i64> {
    let m2 = update(m, key, None);
    get(&m2, key)
}

/// `UPDATE(k, Some v)` then `MEM(k)` = `true`.
#[ensures(result == true)]
pub fn mem_after_set(m: PMap, key: i64, value: i64) -> bool {
    let m2 = update(m, key, Some(value));
    mem(&m2, key)
}

/// `UPDATE(k, None)` then `MEM(k)` = `false`.
#[ensures(result == false)]
pub fn mem_after_remove(m: PMap, key: i64) -> bool {
    let m2 = update(m, key, None);
    mem(&m2, key)
}

/// `GET` on a fresh `EMPTY_MAP` is `None`.
#[ensures(result == None)]
pub fn get_empty(key: i64) -> Option<i64> {
    let m = empty();
    get(&m, key)
}
