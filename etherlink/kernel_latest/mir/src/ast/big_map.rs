// SPDX-FileCopyrightText: [2023] Serokell <hi@serokell.io>
//
// SPDX-License-Identifier: MIT

//! `big_map` typed representation and utilities for working with `big_map`s.

use num_bigint::{BigInt, Sign};
use num_traits::{One, Zero};
use rpds::RedBlackTreeMap;
use std::{
    collections::{BTreeMap, BTreeSet},
    fmt::Display,
    mem,
    rc::Rc,
};
use tezos_data_encoding::enc::BinWriter;
use tezos_data_encoding::nom::NomReader;
use tezos_data_encoding::types::Zarith;
use tezos_smart_rollup_host::{path::PathError, runtime::RuntimeError};
use typed_arena::Arena;

use super::{
    CreateContract, Micheline, MichelsonList, OperationInfo, TransferTokens, Type,
    TypedValue,
};
use crate::gas::OutOfGas;
use crate::serializer::DecodeError;
use crate::typechecker::TcError;

/// Id of big map in the lazy storage.
#[derive(BinWriter, NomReader, Clone, Debug, PartialEq, Eq, PartialOrd, Ord)]
pub struct BigMapId {
    /// Value of the ID
    pub value: Zarith,
}

impl Display for BigMapId {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        let Zarith(ref int_value) = self.value;
        write!(f, "{int_value}")
    }
}

impl From<i64> for BigMapId {
    fn from(n: i64) -> Self {
        BigMapId {
            value: Zarith(BigInt::from(n)),
        }
    }
}

impl From<BigInt> for BigMapId {
    fn from(n: BigInt) -> Self {
        BigMapId { value: Zarith(n) }
    }
}

impl BigMapId {
    /// Get successor of the id
    pub fn succ(&self) -> Self {
        let Zarith(ref int_value) = self.value;
        let result = if self.is_temporary() {
            int_value - BigInt::one()
        } else {
            int_value + BigInt::one()
        };
        BigMapId {
            value: Zarith(result),
        }
    }

    /// Increment the mutable id
    pub fn incr(&mut self) {
        let Zarith(ref int_value) = self.value;
        let result = if self.is_temporary() {
            int_value - BigInt::one()
        } else {
            int_value + BigInt::one()
        };
        self.value = Zarith(result);
    }

    /// Decrement the id
    ///
    /// If there's no predecessor return false, otherwise true
    pub fn dec(&mut self) -> bool {
        let Zarith(ref int_value) = self.value;
        let result = if self.is_temporary() {
            int_value + BigInt::one()
        } else {
            int_value - BigInt::one()
        };
        let has_pred = !result.eq(&BigInt::zero());
        if has_pred {
            self.value = Zarith(result);
        }
        has_pred
    }

    /// Tells if a big_map id is temporary
    pub fn is_temporary(&self) -> bool {
        self.value.0.sign() == Sign::Minus
    }
}

/// Represents the content of a big_map value in the case it is
/// backed by a map in the lazy storage.
///
/// It is split into two parts - the id pointing to the map in the
/// lazy storage, and the in-memory overlay that carries a diff from
/// the map in the lazy storage.
#[derive(Debug, Clone, Eq, PartialEq)]
pub struct BigMapFromId<'a> {
    /// Id of the big map in the lazy storage.
    pub id: BigMapId,

    /// In-memory part, carries the diff that is to be applied to the map in the
    /// storage.
    ///
    /// Normally, execution of all writing instructions update this part, and at
    /// certain key points like the end of the contract execution this diff is
    /// dumped into the storage. Change in storage can be applied in-place or,
    /// if necessary, with copy of the stored map.
    pub overlay: RedBlackTreeMap<TypedValue<'a>, Option<TypedValue<'a>>>,
}

/// The content of a big map, either backed by a map in the lazy
/// storage or fully in memory
#[derive(Debug, Clone, Eq, PartialEq)]
pub enum BigMapContent<'a> {
    /// Big map can be backed by no map in the lazy storage and yet
    /// stay fully in memory.
    InMemory(RedBlackTreeMap<TypedValue<'a>, TypedValue<'a>>),
    /// Otherwise they come from the lazy storage and have both an
    /// identifier and an overlay
    FromId(BigMapFromId<'a>),
}

/// An empty in-memory big map, used as a cheap placeholder when moving the
/// content out of a `&mut BigMap` without cloning.
impl Default for BigMapContent<'_> {
    fn default() -> Self {
        BigMapContent::InMemory(RedBlackTreeMap::new())
    }
}

/// Represents a big_map value.
#[derive(Debug, Clone, Eq, PartialEq)]
pub struct BigMap<'a> {
    /// Content of the big map.
    pub content: BigMapContent<'a>,

    /// Type of the map key.
    pub key_type: Type,

    /// Type of the map value.
    pub value_type: Type,
}

impl<'a> BigMap<'a> {
    /// Create an in-memory big map from the given entries.
    pub fn new(
        key_type: Type,
        value_type: Type,
        map: RedBlackTreeMap<TypedValue<'a>, TypedValue<'a>>,
    ) -> Self {
        Self {
            content: BigMapContent::InMemory(map),
            key_type,
            value_type,
        }
    }

    /// Michelson's `EMPTY_BIG_MAP`
    pub fn empty(key_type: Type, value_type: Type) -> Self {
        Self::new(key_type, value_type, RedBlackTreeMap::new())
    }

    /// Michelson's `GET`.
    pub fn get(
        &self,
        arena: &'a Arena<Micheline<'a>>,
        key: &TypedValue,
        storage: &mut (impl LazyStorage<'a> + ?Sized),
    ) -> Result<Option<TypedValue<'a>>, LazyStorageError> {
        Ok(match &self.content {
            BigMapContent::InMemory(m) => m.get(key).cloned(),
            BigMapContent::FromId(BigMapFromId { id, overlay }) => {
                match overlay.get(key) {
                    // If the key is mentioned in the overlay, the associated value is
                    // always used, even if it is `None` (and `get` returned
                    // `Some(None)`) which means removal.
                    Some(change) => change.clone(),
                    None => storage.big_map_get(arena, id, key, &self.value_type)?,
                }
            }
        })
    }

    /// Michelson's `MEM`.
    pub fn mem(
        &self,
        key: &TypedValue,
        storage: &mut (impl LazyStorage<'a> + ?Sized),
    ) -> Result<bool, LazyStorageError> {
        Ok(match &self.content {
            BigMapContent::InMemory(m) => m.get(key).is_some(),
            BigMapContent::FromId(BigMapFromId { id, overlay }) => {
                match overlay.get(key) {
                    // If the key is mentioned in the overlay, the associated value is
                    // always used, even if it is `None` (and `get` returned
                    // `Some(None)`) which means removal.
                    Some(change) => change.is_some(),
                    None => storage.big_map_mem(id, key)?,
                }
            }
        })
    }

    /// Michelson's `UPDATE`.
    pub fn update(&mut self, key: TypedValue<'a>, value: Option<TypedValue<'a>>) {
        match &mut self.content {
            BigMapContent::InMemory(m) => match value {
                Some(value) => {
                    m.insert_mut(key, value);
                }
                None => {
                    m.remove_mut(&key);
                }
            },
            BigMapContent::FromId(BigMapFromId { id: _, overlay }) => {
                overlay.insert_mut(key, value);
            }
        }
    }

    /// Length of the in-memory part of the big map
    pub fn len_for_gas(&self) -> usize {
        match &self.content {
            BigMapContent::InMemory(m) => m.size(),
            BigMapContent::FromId(BigMapFromId { id: _, overlay }) => overlay.size(),
        }
    }
}

/// Errors that can happen when working with lazy storage.
#[derive(Debug, PartialEq, Eq, Clone, thiserror::Error)]
pub enum LazyStorageError {
    /// Error when computing path in storage
    #[error("Error generating path: {0}")]
    PathError(#[from] PathError),
    /// Error when decoding value from storage
    #[error("Error decoding stored value: {0}")]
    DecodeError(#[from] DecodeError),
    /// Runtime error while manipulating storage
    #[error("Runtime error: {0}")]
    RuntimeError(#[from] RuntimeError),
    /// Typecheck error when returning value from storage
    #[error("Error typechecking stored value: {0}")]
    TcError(#[from] TcError),
    /// Error when using nom_read to interact with the storage
    #[error("Error nom_reading stored value: {0}")]
    NomReadError(String),
    /// Error when using bin_write to interact with the storage
    ///
    /// Wrapped in `Rc` because [`tezos_data_encoding::enc::BinError`]
    /// does not implement [`Clone`] (its `IOError` variant carries a
    /// non-Clone `std::io::Error`), and this enum derives `Clone`.
    #[error("Error bin_writing value to store: {0}")]
    BinWriteError(std::rc::Rc<tezos_data_encoding::enc::BinError>),
    /// The requested big_map id was not found in the lazy storage.
    #[error("big map with ID {0} not found in the lazy storage")]
    BigMapNotFound(BigMapId),
    /// Gas exhaustion while serializing a key.
    #[error("{0}")]
    OutOfGasError(#[from] OutOfGas),
}

impl From<tezos_data_encoding::enc::BinError> for LazyStorageError {
    fn from(err: tezos_data_encoding::enc::BinError) -> Self {
        LazyStorageError::BinWriteError(std::rc::Rc::new(err))
    }
}

/// All the operations for working with the lazy storage.
///
/// Note that in the Tezos protocol implementation, work with this layer is
/// observable. When you call a contract with `octez-client`, you can see, for
/// instance:
///
/// ```txt
/// Updated storage: (Pair 69183 70325)
/// Updated big_maps:
///   Clear map(69179)
///   New map(70325) of type (big_map int int)
///   Set map(69183)[5] to 5
/// ```
///
/// So we try to mimic what the Tezos protocol does, and do it carefully so that
/// if we also need to log actions done at this layer, it would be close to what
/// the Tezos protocol does.
///
/// Lifetime parameter `'a` matches the lifetime of the arena used to place
/// Micheline.
pub trait LazyStorage<'a> {
    /// Get a value under the given key of the given big map.
    ///
    /// The specified big map id must point to a valid map in the lazy storage.
    /// Key type must match the type of key of the stored map.
    fn big_map_get(
        &mut self,
        arena: &'a Arena<Micheline<'a>>,
        id: &BigMapId,
        key: &TypedValue,
        value_type: &Type,
    ) -> Result<Option<TypedValue<'a>>, LazyStorageError>;

    /// Check whether a value is present under the given key of the given big
    /// map.
    ///
    /// The specified big map id must point to a valid map in the lazy storage.
    /// Key type must match the type of key of the stored map.
    fn big_map_mem(
        &mut self,
        id: &BigMapId,
        key: &TypedValue,
    ) -> Result<bool, LazyStorageError>;

    /// Add or remove a value in big map, accepts `Option` as value like in
    /// Michelson.
    ///
    /// The specified big map id must point to a valid map in the lazy storage.
    /// Key and value types must match the type of key of the stored map.
    fn big_map_update(
        &mut self,
        id: &BigMapId,
        key: TypedValue<'a>,
        value: Option<TypedValue<'a>>,
    ) -> Result<(), LazyStorageError>;

    /// Allocate a new empty big map.
    fn big_map_new(
        &mut self,
        key_type: &Type,
        value_type: &Type,
        temporary: bool,
    ) -> Result<BigMapId, LazyStorageError>;

    /// Allocate a new big map, filling it with the contents from another map
    /// in the lazy storage.
    ///
    /// The specified big map id must point to a valid map in the lazy storage.
    fn big_map_copy(
        &mut self,
        id: &BigMapId,
        temporary: bool,
    ) -> Result<BigMapId, LazyStorageError>;

    /// Remove a big map.
    ///
    /// The caller is obliged to never use this big map ID in the given
    /// storage.
    fn big_map_remove(&mut self, id: &BigMapId) -> Result<(), LazyStorageError>;

    /// Record a big map's id at its position in the dump walk (AST pre-order);
    /// the receipt builder reverses it to match L1's order. Default: no-op.
    fn record_diff_order(&mut self, _id: &BigMapId) {}
}

/// Bulk-update the big_map. This trait exists mostly for convenience, and has a
/// blanket implementation.
pub trait LazyStorageBulkUpdate<'a>: LazyStorage<'a> {
    /// Update big map with multiple changes, generalizes
    /// [LazyStorage::big_map_update].
    ///
    /// The specified big map id must point to a valid map in the lazy storage.
    /// Key and value types must match the type of key of the stored map.
    fn big_map_bulk_update(
        &mut self,
        id: &BigMapId,
        entries_iter: impl IntoIterator<Item = (TypedValue<'a>, Option<TypedValue<'a>>)>,
    ) -> Result<(), LazyStorageError> {
        for (k, v) in entries_iter {
            self.big_map_update(id, k, v)?
        }
        Ok(())
    }
}

impl<'a, T: LazyStorage<'a> + ?Sized> LazyStorageBulkUpdate<'a> for T {}

/// A `big_map` representation with metadata, used in [InMemoryLazyStorage].
#[derive(Clone, PartialEq, Eq, Debug)]
pub(crate) struct MapInfo<'a> {
    map: RedBlackTreeMap<TypedValue<'a>, TypedValue<'a>>,
    key_type: Type,
    value_type: Type,
}

impl<'a> MapInfo<'a> {
    /// Construct a new, empty, in-memory storage.
    pub fn new(
        map: RedBlackTreeMap<TypedValue<'a>, TypedValue<'a>>,
        key_type: Type,
        value_type: Type,
    ) -> Self {
        MapInfo {
            map,
            key_type,
            value_type,
        }
    }
}

/// Simple implementation for [LazyStorage].
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct InMemoryLazyStorage<'a> {
    next_id: BigMapId,
    next_temp_id: BigMapId,
    big_maps: BTreeMap<BigMapId, MapInfo<'a>>,
}

impl<'a> InMemoryLazyStorage<'a> {
    /// Construct a new, empty, in-memory storage.
    pub fn new() -> Self {
        InMemoryLazyStorage {
            next_id: 0.into(),
            next_temp_id: (-1).into(),
            big_maps: BTreeMap::new(),
        }
    }

    /// Construct in tzt with given big maps.
    pub(crate) fn with_big_maps(big_maps: BTreeMap<BigMapId, MapInfo<'a>>) -> Self {
        let next_id = big_maps
            .keys()
            .max()
            .map(|id| id.succ())
            .unwrap_or_else(|| 0.into());
        InMemoryLazyStorage {
            next_id,
            next_temp_id: (-1).into(),
            big_maps,
        }
    }

    fn get_next_id(&mut self) -> BigMapId {
        let id = self.next_id.clone();
        self.next_id = self.next_id.succ();
        id
    }

    fn get_next_temp_id(&mut self) -> BigMapId {
        let id = self.next_temp_id.clone();
        self.next_temp_id = self.next_temp_id.succ();
        id
    }

    pub(crate) fn big_map_get_type(
        &mut self,
        id: &BigMapId,
    ) -> Result<Option<(Type, Type)>, LazyStorageError> {
        Ok(self
            .big_maps
            .get(id)
            .map(|info| (info.key_type.clone(), info.value_type.clone())))
    }
}

impl Default for InMemoryLazyStorage<'_> {
    fn default() -> Self {
        InMemoryLazyStorage::new()
    }
}

impl<'a> InMemoryLazyStorage<'a> {
    fn access_big_map(&self, id: &BigMapId) -> Result<&MapInfo<'a>, LazyStorageError> {
        self.big_maps
            .get(id)
            .ok_or_else(|| LazyStorageError::BigMapNotFound(id.clone()))
    }

    fn access_big_map_mut(
        &mut self,
        id: &BigMapId,
    ) -> Result<&mut MapInfo<'a>, LazyStorageError> {
        self.big_maps
            .get_mut(id)
            .ok_or_else(|| LazyStorageError::BigMapNotFound(id.clone()))
    }
}

impl<'a> LazyStorage<'a> for InMemoryLazyStorage<'a> {
    fn big_map_get(
        &mut self,
        _arena: &'a Arena<Micheline<'a>>,
        id: &BigMapId,
        key: &TypedValue,
        _value_type: &Type,
    ) -> Result<Option<TypedValue<'a>>, LazyStorageError> {
        let info = self.access_big_map(id)?;
        Ok(info.map.get(key).cloned())
    }

    fn big_map_mem(
        &mut self,
        id: &BigMapId,
        key: &TypedValue,
    ) -> Result<bool, LazyStorageError> {
        let info = self.access_big_map(id)?;
        Ok(info.map.contains_key(key))
    }

    fn big_map_update(
        &mut self,
        id: &BigMapId,
        key: TypedValue<'a>,
        value: Option<TypedValue<'a>>,
    ) -> Result<(), LazyStorageError> {
        let info = self.access_big_map_mut(id)?;
        match value {
            None => {
                info.map.remove_mut(&key);
            }
            Some(value) => {
                info.map.insert_mut(key, value);
            }
        }
        Ok(())
    }

    fn big_map_new(
        &mut self,
        key_type: &Type,
        value_type: &Type,
        temporary: bool,
    ) -> Result<BigMapId, LazyStorageError> {
        let id = if temporary {
            self.get_next_temp_id()
        } else {
            self.get_next_id()
        };
        self.big_maps.insert(
            id.clone(),
            MapInfo {
                map: RedBlackTreeMap::new(),
                key_type: key_type.clone(),
                value_type: value_type.clone(),
            },
        );
        Ok(id)
    }

    fn big_map_remove(&mut self, id: &BigMapId) -> Result<(), LazyStorageError> {
        self.big_maps.remove(id);
        Ok(())
    }

    fn big_map_copy(
        &mut self,
        copied_id: &BigMapId,
        temporary: bool,
    ) -> Result<BigMapId, LazyStorageError> {
        let id = if temporary {
            self.get_next_temp_id()
        } else {
            self.get_next_id()
        };
        let info = self.access_big_map(copied_id)?.clone();
        self.big_maps.insert(id.clone(), info);
        Ok(id)
    }
}

/// This will also implement [LazyStorage].
///
/// Worth mentioning, that this type will eventually wrap `&mut impl Runtime`
/// (or rather `&mut R (where R: Runtime)` which has to be a mere reference,
/// this `Runtime` will provide access to rollup's persistent storage. And this
/// potentially indicates some problems for us.
///
/// * We will have to put this storage to the context, meaning that in `Ctx` we
///   will have to account for lifetimes and for the `R` generic argument.
/// * One cannot put `&mut impl Runtime` twice into context because of borrowing
///   restrictions. So trying to have e.g. `RollupStorage` as one context field,
///   and some `OriginatedContractParameterGetter` that also works via `Runtime`
///   as another context field won't be possible. We may end up with the entire
///   `Ctx` implementing all the traits that our engine should be polymorphic
///   over (`LazyStorage` is probably one of them), which is ugly and
///   boilerplat-y.
/// * The caller may have a similar problem - he will have to give
///   typechecker/interpreter's context exclusive access to `Runtime`. We will
///   have to make sure it doesn't restrict the caller from e.g. writing
///   something to the storage between typechecker and interpreter calls.
#[allow(dead_code)]
struct RollupStorage();

#[cfg(test)]
mod test_big_map_operations {
    use super::*;

    fn check_get_mem<'a>(
        map: &BigMap<'a>,
        arena: &'a Arena<Micheline<'a>>,
        storage: &mut impl LazyStorage<'a>,
        key: TypedValue,
        expected_val: Option<TypedValue<'a>>,
    ) {
        assert_eq!(map.get(arena, &key, storage).unwrap(), expected_val);
        assert_eq!(map.mem(&key, storage).unwrap(), expected_val.is_some());
    }

    #[test]
    fn test_get_mem_in_memory() {
        let arena = &Arena::new();
        let storage = &mut InMemoryLazyStorage::new();
        let content = BigMapContent::InMemory(RedBlackTreeMap::from_iter([(
            TypedValue::int(1),
            TypedValue::int(1),
        )]));
        let map = BigMap {
            content,
            key_type: Type::Int,
            value_type: Type::Int,
        };

        check_get_mem(&map, arena, storage, TypedValue::int(0), None);
        check_get_mem(
            &map,
            arena,
            storage,
            TypedValue::int(1),
            Some(TypedValue::int(1)),
        );
    }

    #[test]
    fn test_get_mem_backed_by_storage() {
        let arena = &Arena::new();
        let storage = &mut InMemoryLazyStorage::new();
        let map_id = storage.big_map_new(&Type::Int, &Type::Int, false).unwrap();
        storage
            .big_map_update(&map_id, TypedValue::int(0), Some(TypedValue::int(0)))
            .unwrap();
        storage
            .big_map_update(&map_id, TypedValue::int(1), Some(TypedValue::int(1)))
            .unwrap();
        storage
            .big_map_update(&map_id, TypedValue::int(2), Some(TypedValue::int(2)))
            .unwrap();
        let content = BigMapContent::FromId(BigMapFromId {
            id: map_id,
            overlay: RedBlackTreeMap::from_iter([
                (TypedValue::int(1), Some(TypedValue::int(-1))),
                (TypedValue::int(2), None),
                (TypedValue::int(3), Some(TypedValue::int(3))),
            ]),
        });
        let map = BigMap {
            content,
            key_type: Type::Int,
            value_type: Type::Int,
        };

        check_get_mem(
            &map,
            arena,
            storage,
            TypedValue::int(0),
            Some(TypedValue::int(0)),
        );
        check_get_mem(
            &map,
            arena,
            storage,
            TypedValue::int(1),
            Some(TypedValue::int(-1)),
        );
        check_get_mem(&map, arena, storage, TypedValue::int(2), None);
        check_get_mem(
            &map,
            arena,
            storage,
            TypedValue::int(3),
            Some(TypedValue::int(3)),
        );
    }
}

impl<'a> TypedValue<'a> {
    /// Traverses a `TypedValue` in AST pre-order and applies `f` to every big
    /// map inside it, replacing self with the updated value.
    fn for_each_big_map_mut(&mut self, f: &mut impl FnMut(&mut BigMap<'a>)) {
        if let Some(updated) = self.update_big_maps(f) {
            // Sole owner of a freshly built value, so this moves, never clones.
            *self = TypedValue::unwrap_rc(updated);
        }
    }

    /// Copy-on-write core of [TypedValue::for_each_big_map_mut]: applies `f`
    /// to every big map in self, in AST pre-order, and returns
    /// `Some(rebuilt)` when self held at least one big map, `None` when it
    /// held none (in which case self is left untouched).
    ///
    /// Only the spine leading to a big map is rebuilt; every other child is
    /// carried over as an `Rc::clone`. Descending with [Rc::make_mut]
    /// instead would deep-copy *every* shared child on the way down, big map
    /// below it or not — including leaves that can hold gigabytes, such as
    /// `bytes`. A value duplicated N times then cost N full copies, enough to
    /// exhaust the kernel's `wasm32` heap and abort it (L2-1831).
    ///
    /// A shared subtree is still visited once per occurrence and each
    /// occurrence gets its own rebuilt big map, so [dump_one_big_map]'s dedup
    /// sees them separately exactly as the `Rc::make_mut` walk made it.
    ///
    /// Kept exhaustive (no catch-all) and in lock-step with
    /// [TypedValue::for_each_big_map], see that function's comment.
    ///
    /// Returns an `Rc` rather than an owned value, and delegates the container
    /// arms to `#[inline(never)]` helpers, to keep this frame small: it
    /// recurses once per level of a value whose depth is attacker-chosen,
    /// against a 1 MiB kernel stack, so a fat frame here is itself a way to
    /// trap the kernel.
    fn update_big_maps(&self, f: &mut impl FnMut(&mut BigMap<'a>)) -> Option<Rc<Self>> {
        use crate::ast::Or::*;
        use TypedValue::*;
        match self {
            Int(_) => None,
            Nat(_) => None,
            Mutez(_) => None,
            Bool(_) => None,
            Unit => None,
            String(_) => None,
            Bytes(_) => None,
            Address(_) => None,
            KeyHash(_) => None,
            Key(_) => None,
            Signature(_) => None,
            ChainId(_) => None,
            Contract(_) => None,
            Timestamp(_) => None,
            #[cfg(feature = "bls")]
            Bls12381Fr(_) => None,
            #[cfg(feature = "bls")]
            Bls12381G1(_) => None,
            #[cfg(feature = "bls")]
            Bls12381G2(_) => None,
            Pair(l, r) => {
                let new_l = l.update_big_maps(f);
                let new_r = r.update_big_maps(f);
                match (new_l, new_r) {
                    (None, None) => None,
                    (new_l, new_r) => Some(Rc::new(Pair(
                        new_l.unwrap_or_else(|| l.clone()),
                        new_r.unwrap_or_else(|| r.clone()),
                    ))),
                }
            }
            Or(p) => match p {
                Left(l) => l.update_big_maps(f).map(|l| Rc::new(Or(Left(l)))),
                Right(r) => r.update_big_maps(f).map(|r| Rc::new(Or(Right(r)))),
            },
            Option(p) => p
                .as_ref()
                .and_then(|x| x.update_big_maps(f))
                .map(|x| Rc::new(Option(Some(x)))),
            List(l) => Self::update_big_maps_in_list(l, f),
            Set(_) => {
                // Elements are comparable and so have no big maps
                None
            }
            Map(m) => Self::update_big_maps_in_map(m, f),
            BigMap(m) => {
                let mut m = m.clone();
                f(&mut m);
                Some(Rc::new(BigMap(m)))
            }
            Ticket(_) => {
                // Value is comparable, has no big map
                None
            }
            Lambda(_) => {
                // Can contain only pushable values, thus no big maps
                None
            }
            Operation(op) => Self::update_big_maps_in_operation(op, f),
        }
    }

    /// The `List` arm of [TypedValue::update_big_maps], kept out of its frame.
    #[inline(never)]
    fn update_big_maps_in_list(
        l: &MichelsonList<Rc<Self>>,
        f: &mut impl FnMut(&mut BigMap<'a>),
    ) -> Option<Rc<Self>> {
        // Build the replacement vector lazily: a list with no big map
        // anywhere must not even allocate one pointer per element.
        let mut new: Option<Vec<Rc<Self>>> = None;
        for (i, v) in l.iter().enumerate() {
            match v.update_big_maps(f) {
                Some(new_v) => new
                    .get_or_insert_with(|| l.iter().take(i).cloned().collect())
                    .push(new_v),
                None => {
                    if let Some(new) = new.as_mut() {
                        new.push(v.clone())
                    }
                }
            }
        }
        new.map(|new| Rc::new(TypedValue::List(new.into())))
    }

    /// The `Map` arm of [TypedValue::update_big_maps], kept out of its frame.
    #[inline(never)]
    fn update_big_maps_in_map(
        m: &RedBlackTreeMap<Rc<Self>, Rc<Self>>,
        f: &mut impl FnMut(&mut BigMap<'a>),
    ) -> Option<Rc<Self>> {
        // Keys are comparable (no big maps); only values are visited.
        let mut new: Option<RedBlackTreeMap<Rc<Self>, Rc<Self>>> = None;
        for (k, v) in m.iter() {
            if let Some(new_v) = v.update_big_maps(f) {
                new.get_or_insert_with(|| m.clone())
                    .insert_mut(k.clone(), new_v);
            }
        }
        new.map(|new| Rc::new(TypedValue::Map(new)))
    }

    /// The `Operation` arm of [TypedValue::update_big_maps], kept out of its
    /// frame.
    #[inline(never)]
    fn update_big_maps_in_operation(
        op: &OperationInfo<'a>,
        f: &mut impl FnMut(&mut BigMap<'a>),
    ) -> Option<Rc<Self>> {
        let operation = match &op.operation {
            crate::ast::Operation::TransferTokens(t) => {
                t.param.update_big_maps(f).map(|param| {
                    crate::ast::Operation::TransferTokens(TransferTokens {
                        // Sole owner of a freshly built value: moves.
                        param: TypedValue::unwrap_rc(param),
                        destination_address: t.destination_address.clone(),
                        amount: t.amount,
                    })
                })
            }
            crate::ast::Operation::SetDelegate(_) => None,
            crate::ast::Operation::Emit(_) => {
                // Can contain only pushable values, thus no big maps
                None
            }
            crate::ast::Operation::CreateContract(cc) => {
                cc.storage.update_big_maps(f).map(|storage| {
                    crate::ast::Operation::CreateContract(CreateContract {
                        storage: TypedValue::unwrap_rc(storage),
                        delegate: cc.delegate.clone(),
                        amount: cc.amount,
                        code: cc.code.clone(),
                        micheline_code: cc.micheline_code,
                        address: cc.address.clone(),
                    })
                })
            }
        };
        operation.map(|operation| {
            Rc::new(TypedValue::Operation(Box::new(OperationInfo {
                operation,
                counter: op.counter,
            })))
        })
    }

    /// Read-only counterpart of [TypedValue::update_big_maps]: applies
    /// `f` to every big map inside self in AST order without mutating it. Map
    /// values are walked via [RedBlackTreeMap::values].
    ///
    /// Kept exhaustive (no catch-all) and in lock-step with
    /// [TypedValue::update_big_maps] on purpose: this read-only walk feeds
    /// `started_with_map_ids` while the mutable walk feeds `seen_source_ids`,
    /// and [dump_big_map_updates] removes ids present in the former but not the
    /// latter. A new big-map-carrying variant must be added to both walks or a
    /// dropped big map could leak; a wildcard here would silently skip it while
    /// the mutable walk still compile-errored, so the two would diverge.
    fn for_each_big_map<'b>(&'b self, f: &mut impl FnMut(&'b BigMap<'a>)) {
        use crate::ast::Or::*;
        use TypedValue::*;
        match self {
            Int(_) => {}
            Nat(_) => {}
            Mutez(_) => {}
            Bool(_) => {}
            Unit => {}
            String(_) => {}
            Bytes(_) => {}
            Address(_) => {}
            KeyHash(_) => {}
            Key(_) => {}
            Signature(_) => {}
            ChainId(_) => {}
            Contract(_) => {}
            Timestamp(_) => {}
            #[cfg(feature = "bls")]
            Bls12381Fr(_) => {}
            #[cfg(feature = "bls")]
            Bls12381G1(_) => {}
            #[cfg(feature = "bls")]
            Bls12381G2(_) => {}
            Pair(l, r) => {
                l.for_each_big_map(f);
                r.for_each_big_map(f);
            }
            Or(p) => match p {
                Left(x) | Right(x) => x.for_each_big_map(f),
            },
            Option(p) => {
                if let Some(x) = p {
                    x.for_each_big_map(f)
                }
            }
            List(l) => l.iter().for_each(|v| v.for_each_big_map(f)),
            Set(_) => {
                // Elements are comparable and so have no big maps
            }
            Map(m) => m.values().for_each(|v| v.for_each_big_map(f)),
            BigMap(m) => f(m),
            Ticket(_) => {
                // Value is comparable, has no big map
            }
            Lambda(_) => {
                // Can contain only pushable values, thus no big maps
            }
            Operation(op) => match &op.operation {
                crate::ast::Operation::TransferTokens(t) => t.param.for_each_big_map(f),
                crate::ast::Operation::SetDelegate(_) => {}
                crate::ast::Operation::Emit(_) => {}
                crate::ast::Operation::CreateContract(cc) => {
                    cc.storage.for_each_big_map(f)
                }
            },
        }
    }

    /// Collects the big_map identifiers reachable from self.
    pub fn view_big_map_ids(&self, out: &mut Vec<BigMapId>) {
        self.for_each_big_map(&mut |m| {
            if let BigMapContent::FromId(content) = &m.content {
                out.push(content.id.clone())
            }
        });
    }
}

/// Given big map IDs before contract execution and big maps after the
/// execution, dump all the updates to the lazy storage. All the big maps
/// remaining unused will be removed from the storage.
///
/// After the call, [BigMap::overlay] field in all provided big maps is
/// guaranteed to be empty and all [BigMap::id]s are guaranteed to be non-None.
/// Also, some [BigMap::id] fields may change to avoid duplications.
pub fn dump_big_map_updates<'a>(
    storage: &mut (impl LazyStorage<'a> + ?Sized),
    started_with_map_ids: &[BigMapId],
    root: &mut TypedValue<'a>,
    temporary: bool,
) -> Result<(), LazyStorageError> {
    // Note: structurally similar to `extract_lazy_storage_diff` /
    // `extract_lazy_storage_updates` in the L1 protocol implementation
    // (`script_ir_translator.ml`). Like L1, we allocate fresh ids as we
    // walk the storage in source order; [TypedValue::for_each_big_map_mut]
    // visits big maps in AST order, so the assigned ids respect that order.
    //
    // After this call, the provided big maps satisfy:
    // * Every [BigMap]'s content is `FromId` with an empty overlay.
    // * No `BigMapId` appears twice across the slice. This guarantees
    //   that a big map in the storage cannot be updated in parallel via
    //   different `Value::BigMap` values.
    // * Big maps whose ids were in `started_with_map_ids` but are no
    //   longer referenced have been removed from the lazy storage.
    // * Best effort is made to avoid copies: when a big map can keep
    //   its existing id, its overlay is applied in place.
    //
    // The `temporary` flag indicates whether the result should live in
    // the temporary id range (e.g. the dump used at the end of contract
    // execution for big maps reachable from the produced operation
    // list, before the internal operations are interpreted).
    //
    // The general policy when visiting a big map in AST order:
    //   * `InMemory`                           -> allocate a fresh id.
    //   * `FromId(id)` with `id` temporary
    //     OR result must be temporary         -> allocate a fresh id
    //                                            via `big_map_copy`,
    //                                            so the value escapes
    //                                            the (soon-to-be
    //                                            cleared) temporary
    //                                            range.
    //   * `FromId(id)` already seen earlier
    //     in the walk                          -> dedup: copy from `id`.
    //   * `FromId(id)`, first occurrence,
    //     not temporary                        -> keep `id`, update in
    //                                            place.
    //
    // First-occurrence in-place updates are deferred to a final pass so
    // that, when a later occurrence of the same source id triggers a
    // copy, the copy reads the pre-update state of the source (matching
    // L1, which adds the in-place diff first to the accumulator so it
    // is applied last).
    //
    // `seen_source_ids` records, for every encountered `FromId` map,
    // the source id at the moment we visited it. This drives both the
    // dedup detection and the "remove gone ids" pass: a started id that
    // never appears in `seen_source_ids` is dropped storage that we
    // must clean up.
    let mut seen_source_ids: BTreeSet<BigMapId> = BTreeSet::new();
    let deferred = dump_big_map_walk(storage, root, temporary, &mut seen_source_ids)?;
    remove_unreferenced_big_maps(storage, started_with_map_ids, &seen_source_ids)?;
    // Single walk: apply the deferral now (safe after the removal pass, which
    // only touches ids absent from `seen_source_ids`).
    apply_deferred_big_map_updates(storage, deferred)?;
    Ok(())
}

/// Deferred first-occurrence in-place overlays from [dump_big_map_walk],
/// applied once every walk sharing the lazy storage has run.
pub type DeferredBigMapUpdates<'a> = Vec<(
    BigMapId,
    RedBlackTreeMap<TypedValue<'a>, Option<TypedValue<'a>>>,
)>;

/// Apply the deferred in-place overlays returned by [dump_big_map_walk].
pub fn apply_deferred_big_map_updates<'a>(
    storage: &mut (impl LazyStorage<'a> + ?Sized),
    deferred: DeferredBigMapUpdates<'a>,
) -> Result<(), LazyStorageError> {
    for (id, overlay) in deferred {
        storage.big_map_bulk_update(
            &id,
            overlay.iter().map(|(k, v)| (k.clone(), v.clone())),
        )?;
    }
    Ok(())
}

/// Walk `finished_with_maps` in AST order, dumping each big map's updates
/// to the lazy storage and recording every encountered `FromId` source id
/// in `seen_source_ids`. See [dump_big_map_updates] for the full policy
/// driving how each big map is dumped.
///
/// This performs the dump and the in-walk dedup, but NOT the removal of
/// started ids that are no longer referenced — that decision is deferred
/// to [remove_unreferenced_big_maps]. Splitting the two lets a caller run
/// several walks against the same storage (e.g. the returned storage then
/// the emitted operation list) and copy from a source id during a later
/// walk before that id is removed. See the interpreter's contract-result
/// dump, where a big map moved from parent storage into an outgoing
/// operation must survive the storage walk's removal pass.
pub fn dump_big_map_walk<'a>(
    storage: &mut (impl LazyStorage<'a> + ?Sized),
    root: &mut TypedValue<'a>,
    temporary: bool,
    seen_source_ids: &mut BTreeSet<BigMapId>,
) -> Result<DeferredBigMapUpdates<'a>, LazyStorageError> {
    let mut deferred_in_place_updates: DeferredBigMapUpdates<'a> = Vec::new();
    // The per-big-map work is fallible, but for_each_big_map_mut takes an
    // infallible closure, so the first error is captured here and later big
    // maps are skipped (the tree walk still completes harmlessly).
    let mut result: Result<(), LazyStorageError> = Ok(());
    root.for_each_big_map_mut(&mut |map: &mut BigMap<'a>| {
        if result.is_ok() {
            result = dump_one_big_map(
                map,
                storage,
                temporary,
                seen_source_ids,
                &mut deferred_in_place_updates,
            );
        }
    });
    result?;

    // Return the deferred updates so a multi-walk caller applies them only
    // after every walk has copied from the pre-update source (L2-1761).
    Ok(deferred_in_place_updates)
}

/// Dump a single big map to the lazy storage, threading the dedup state across
/// maps. Split from [dump_big_map_walk] so the fallible per-map work can use
/// `?` inside the infallible [TypedValue::for_each_big_map_mut] closure.
fn dump_one_big_map<'a>(
    map: &mut BigMap<'a>,
    storage: &mut (impl LazyStorage<'a> + ?Sized),
    temporary: bool,
    seen_source_ids: &mut BTreeSet<BigMapId>,
    deferred_in_place_updates: &mut DeferredBigMapUpdates<'a>,
) -> Result<(), LazyStorageError> {
    match map.content {
        BigMapContent::FromId(ref mut m) => {
            let source_id = m.id.clone();
            let already_seen = !seen_source_ids.insert(source_id);
            let must_copy = temporary || m.id.is_temporary() || already_seen;
            if must_copy {
                let new_id = storage.big_map_copy(&m.id, temporary)?;
                let overlay = mem::take(&mut m.overlay);
                storage.big_map_bulk_update(
                    &new_id,
                    overlay.iter().map(|(k, v)| (k.clone(), v.clone())),
                )?;
                m.id = new_id;
            } else {
                // First occurrence of a permanent id with a
                // permanent result: keep the id and defer the
                // overlay write until later occurrences (if any)
                // have completed their copies.
                deferred_in_place_updates.push((m.id.clone(), mem::take(&mut m.overlay)));
            }
            storage.record_diff_order(&m.id);
        }
        BigMapContent::InMemory(ref mut m) => {
            // The entire big map is still in memory. Allocate a
            // fresh id and write the data straight away — there is
            // no source for any later occurrence to read from, so
            // no need to defer.
            let id = storage.big_map_new(&map.key_type, &map.value_type, temporary)?;
            storage.record_diff_order(&id);
            let in_memory = mem::take(m);
            storage.big_map_bulk_update(
                &id,
                in_memory
                    .iter()
                    .map(|(key, value)| (key.clone(), Some(value.clone()))),
            )?;
            map.content = BigMapContent::FromId(BigMapFromId {
                id,
                overlay: RedBlackTreeMap::new(),
            });
        }
    }
    Ok(())
}

/// Remove every id in `started_with_map_ids` that is absent from
/// `seen_source_ids` — i.e. storage that started the execution but is no
/// longer reachable from any dumped big map (neither kept in place nor
/// used as a copy source).
///
/// Call this only after every relevant [dump_big_map_walk] has run, so an
/// id still reachable from a later walk's payload has been copied before
/// it is removed. `seen_source_ids` must therefore reflect reachability
/// from the result(s) that own those started ids — for a contract result,
/// the returned storage, since a big map moved out into an operation is
/// copied into the temporary range and no longer keeps the started id
/// alive.
pub fn remove_unreferenced_big_maps<'a>(
    storage: &mut (impl LazyStorage<'a> + ?Sized),
    started_with_map_ids: &[BigMapId],
    seen_source_ids: &BTreeSet<BigMapId>,
) -> Result<(), LazyStorageError> {
    for map_id in started_with_map_ids {
        if !seen_source_ids.contains(map_id) {
            storage.big_map_remove(map_id)?
        }
    }
    Ok(())
}

#[cfg(test)]
mod test_big_map_to_storage_update {
    use crate::ast::Type;

    use super::*;

    #[track_caller]
    fn check_is_dumped_map(map: BigMap, id: BigMapId) {
        match map.content {
            BigMapContent::InMemory(_) => panic!("Big map has not been dumped"),
            BigMapContent::FromId(map) => {
                assert_eq!((map.id, map.overlay), (id, RedBlackTreeMap::new()))
            }
        };
    }

    /// Run [dump_big_map_updates] over a list of big maps by wrapping them in a
    /// right-nested comb of pairs, visited in AST order by for_each_big_map_mut,
    /// and unwinding the mutated maps back out in the same order.
    fn dump_maps<'a>(
        storage: &mut (impl LazyStorage<'a> + ?Sized),
        started: &[BigMapId],
        maps: Vec<BigMap<'a>>,
        temporary: bool,
    ) -> Vec<BigMap<'a>> {
        let mut iter = maps.into_iter().rev();
        let mut root = TypedValue::BigMap(iter.next().expect("at least one map"));
        for m in iter {
            root = TypedValue::new_pair(TypedValue::BigMap(m), root);
        }
        dump_big_map_updates(storage, started, &mut root, temporary).unwrap();
        // Walk the comb in the same AST order it was built and take each mutated
        // big map back out. A by-value `Pair(l, r)` destructure is rejected
        // because `TypedValue` implements `Drop` (L2-1672), so we visit through
        // [TypedValue::for_each_big_map_mut] and swap a placeholder in instead.
        let mut out = Vec::new();
        root.for_each_big_map_mut(&mut |m| {
            out.push(mem::replace(m, BigMap::empty(Type::Unit, Type::Unit)));
        });
        out
    }

    #[test]
    fn test_map_from_memory() {
        let storage = &mut InMemoryLazyStorage::new();
        let content = BigMapContent::InMemory(RedBlackTreeMap::from_iter([
            (TypedValue::int(1), TypedValue::int(1)),
            (TypedValue::int(2), TypedValue::int(2)),
        ]));
        let map = BigMap {
            content,
            key_type: Type::Int,
            value_type: Type::Int,
        };
        let map = dump_maps(storage, &[], vec![map], false).pop().unwrap();

        check_is_dumped_map(map, 0.into());
        assert_eq!(
            storage.big_maps,
            BTreeMap::from([(
                0.into(),
                MapInfo {
                    map: RedBlackTreeMap::from_iter([
                        (TypedValue::int(1), TypedValue::int(1)),
                        (TypedValue::int(2), TypedValue::int(2))
                    ]),
                    key_type: Type::Int,
                    value_type: Type::Int
                }
            )])
        )
    }

    #[test]
    fn test_map_updates_to_storage() {
        let storage = &mut InMemoryLazyStorage::new();
        let map_id = storage.big_map_new(&Type::Int, &Type::Int, false).unwrap();
        storage
            .big_map_update(&map_id, TypedValue::int(0), Some(TypedValue::int(0)))
            .unwrap();
        storage
            .big_map_update(&map_id, TypedValue::int(1), Some(TypedValue::int(1)))
            .unwrap();
        let content = BigMapContent::FromId(BigMapFromId {
            id: map_id,
            overlay: RedBlackTreeMap::from_iter([
                (TypedValue::int(0), None),
                (TypedValue::int(1), Some(TypedValue::int(5))),
                (TypedValue::int(2), None),
                (TypedValue::int(3), Some(TypedValue::int(3))),
            ]),
        });
        let map = BigMap {
            content,
            key_type: Type::Int,
            value_type: Type::Int,
        };
        let map = dump_maps(storage, &[], vec![map], false).pop().unwrap();

        check_is_dumped_map(map, 0.into());
        assert_eq!(
            storage.big_maps,
            BTreeMap::from([(
                0.into(),
                MapInfo {
                    map: RedBlackTreeMap::from_iter([
                        (TypedValue::int(1), TypedValue::int(5)),
                        (TypedValue::int(3), TypedValue::int(3))
                    ]),
                    key_type: Type::Int,
                    value_type: Type::Int
                }
            )])
        )
    }

    #[test]
    fn test_duplicate_ids() {
        let storage = &mut InMemoryLazyStorage::new();
        let map_id1 = storage.big_map_new(&Type::Int, &Type::Int, false).unwrap();
        let map_id2 = storage.big_map_new(&Type::Int, &Type::Int, false).unwrap();
        let content = BigMapContent::FromId(BigMapFromId {
            id: map_id1.clone(),
            overlay: RedBlackTreeMap::from_iter([(
                TypedValue::int(11),
                Some(TypedValue::int(11)),
            )]),
        });
        let map1_1 = BigMap {
            content,
            key_type: Type::Int,
            value_type: Type::Int,
        };
        let content = BigMapContent::FromId(BigMapFromId {
            id: map_id1,
            overlay: RedBlackTreeMap::from_iter([(
                TypedValue::int(12),
                Some(TypedValue::int(12)),
            )]),
        });
        let map1_2 = BigMap {
            content,
            key_type: Type::Int,
            value_type: Type::Int,
        };
        let content = BigMapContent::FromId(BigMapFromId {
            id: map_id2,
            overlay: RedBlackTreeMap::from_iter([(
                TypedValue::int(2),
                Some(TypedValue::int(2)),
            )]),
        });
        let map2 = BigMap {
            content,
            key_type: Type::Int,
            value_type: Type::Int,
        };
        let mut out =
            dump_maps(storage, &[], vec![map1_1, map1_2, map2], false).into_iter();
        let map1_1 = out.next().unwrap();
        let map1_2 = out.next().unwrap();
        let map2 = out.next().unwrap();

        check_is_dumped_map(map1_1, 0.into());
        check_is_dumped_map(map1_2, 2.into()); // newly created map
        check_is_dumped_map(map2, 1.into());

        assert_eq!(
            storage.big_maps,
            BTreeMap::from([
                (
                    0.into(),
                    MapInfo {
                        map: RedBlackTreeMap::from_iter([(
                            TypedValue::int(11),
                            TypedValue::int(11)
                        )]),
                        key_type: Type::Int,
                        value_type: Type::Int
                    }
                ),
                (
                    1.into(),
                    MapInfo {
                        map: RedBlackTreeMap::from_iter([(
                            TypedValue::int(2),
                            TypedValue::int(2)
                        )]),
                        key_type: Type::Int,
                        value_type: Type::Int
                    }
                ),
                (
                    2.into(),
                    MapInfo {
                        map: RedBlackTreeMap::from_iter([(
                            TypedValue::int(12),
                            TypedValue::int(12)
                        )]),
                        key_type: Type::Int,
                        value_type: Type::Int
                    }
                )
            ])
        );
    }

    #[test]
    fn test_remove_ids() {
        let storage = &mut InMemoryLazyStorage::new();
        let map_id1 = storage.big_map_new(&Type::Int, &Type::Int, false).unwrap();
        storage
            .big_map_update(&map_id1, TypedValue::int(0), Some(TypedValue::int(0)))
            .unwrap();
        let map_id2 = storage.big_map_new(&Type::Int, &Type::Int, false).unwrap();
        storage
            .big_map_update(&map_id2, TypedValue::int(0), Some(TypedValue::int(0)))
            .unwrap();
        let content = BigMapContent::FromId(BigMapFromId {
            id: map_id1.clone(),
            overlay: RedBlackTreeMap::from_iter([(
                TypedValue::int(1),
                Some(TypedValue::int(1)),
            )]),
        });
        let map1 = BigMap {
            content,
            key_type: Type::Int,
            value_type: Type::Int,
        };
        dump_maps(storage, &[map_id1, map_id2], vec![map1], false);

        assert_eq!(
            storage.big_maps,
            BTreeMap::from([(
                0.into(),
                MapInfo {
                    map: RedBlackTreeMap::from_iter([
                        (TypedValue::int(0), TypedValue::int(0)),
                        (TypedValue::int(1), TypedValue::int(1))
                    ]),
                    key_type: Type::Int,
                    value_type: Type::Int
                }
            )])
        );
    }

    /// Regression for the "internal origination assigns bigmap ids in
    /// reverse AST order" bug. When the slice contains `FromId` maps
    /// with temporary ids that were allocated in AST order
    /// (`-1, -2, -3`) — as happens when a parent contract dumps the
    /// storage of a `CREATE_CONTRACT` operation with `temporary=true`
    /// — the subsequent permanent dump must reassign ids in the same
    /// AST order: leftmost map gets the lowest fresh permanent id.
    #[test]
    fn test_temporary_from_id_ast_order() {
        let storage = &mut InMemoryLazyStorage::new();
        // Seed three empty temporary maps through the real allocator,
        // mirroring the state left behind by a prior
        // `dump_big_map_updates(..., temporary=true)` (e.g. the
        // temporary dump applied to a `CREATE_CONTRACT` operation's
        // storage at the end of the parent's execution).
        let temp_ids: Vec<BigMapId> = (0..3)
            .map(|_| storage.big_map_new(&Type::Int, &Type::Int, true).unwrap())
            .collect();
        assert_eq!(
            temp_ids,
            vec![(-1).into(), (-2).into(), (-3).into()],
            "sanity: temp ids allocated in AST order"
        );
        let make_map = |id: BigMapId| BigMap {
            content: BigMapContent::FromId(BigMapFromId {
                id,
                overlay: RedBlackTreeMap::new(),
            }),
            key_type: Type::Int,
            value_type: Type::Int,
        };
        let map_ast_first = make_map(temp_ids[0].clone());
        let map_ast_second = make_map(temp_ids[1].clone());
        let map_ast_third = make_map(temp_ids[2].clone());
        let mut out = dump_maps(
            storage,
            &[],
            vec![map_ast_first, map_ast_second, map_ast_third],
            false,
        )
        .into_iter();
        // Fresh permanent ids start at 0 (no prior permanent
        // allocations on this storage). The leftmost AST occurrence
        // must get the lowest fresh id.
        check_is_dumped_map(out.next().unwrap(), 0.into());
        check_is_dumped_map(out.next().unwrap(), 1.into());
        check_is_dumped_map(out.next().unwrap(), 2.into());
    }
}

#[cfg(test)]
mod review_verification {
    //! Tests added while reviewing the persistent-collections change
    //! (L2-1649): they pin the two properties the review leaned on — that
    //! the `rpds` trees iterate in the same order as the `std` maps they
    //! replaced, and that the read-only big-map walk reaches every position
    //! the mutable walk does.
    use super::*;
    use crate::ast::{MichelsonList, Or, Type};
    use rpds::RedBlackTreeSet;

    /// Consensus-critical invariant behind the whole migration: `rpds`
    /// `RedBlackTreeMap`/`RedBlackTreeSet` must iterate in ascending key
    /// order, byte-for-byte matching the `BTreeMap`/`BTreeSet` they replaced.
    /// PACK/serialization, `ITER`, `MAP` and the big-map durable layout all
    /// depend on this; if a future `rpds` bump changed it, this fails loudly.
    #[test]
    fn rpds_collections_iterate_in_btreemap_order() {
        // Deliberately unsorted, with negatives, a zero, and a duplicate.
        let ks = [
            TypedValue::int(5),
            TypedValue::int(-3),
            TypedValue::int(0),
            TypedValue::int(100),
            TypedValue::int(-1),
            TypedValue::int(2),
            TypedValue::int(-3),
        ];
        let mut rb = RedBlackTreeMap::new();
        let mut bt = BTreeMap::new();
        let mut rs = RedBlackTreeSet::new();
        let mut bs = BTreeSet::new();
        for (i, k) in ks.iter().enumerate() {
            rb.insert_mut(k.clone(), i);
            bt.insert(k.clone(), i);
            rs.insert_mut(k.clone());
            bs.insert(k.clone());
        }
        assert!(
            rb.iter().map(|(k, _)| k).eq(bt.keys()),
            "RedBlackTreeMap key order diverges from BTreeMap"
        );
        assert!(
            rs.iter().eq(bs.iter()),
            "RedBlackTreeSet order diverges from BTreeSet"
        );
        // Strictly ascending, independent of insertion order.
        let mut sorted: Vec<TypedValue> = ks.to_vec();
        sorted.sort();
        sorted.dedup();
        assert_eq!(rb.keys().cloned().collect::<Vec<_>>(), sorted);
    }

    /// A persisted (`FromId`) big map placed in every value position the
    /// mutable dump walk descends into must also be reached by the read-only
    /// [TypedValue::view_big_map_ids] walk — otherwise `started_with_map_ids`
    /// under-reports and [dump_big_map_updates]'s removal pass could leak a
    /// dropped big map. Guards the two walks against drifting apart.
    #[test]
    fn view_big_map_ids_covers_all_container_positions() {
        let bm = |id: i64| {
            TypedValue::BigMap(BigMap {
                content: BigMapContent::FromId(BigMapFromId {
                    id: id.into(),
                    overlay: RedBlackTreeMap::new(),
                }),
                key_type: Type::Int,
                value_type: Type::Int,
            })
        };
        // Nest a distinct FromId big map in: Pair (both sides), Or, Option,
        // List element, and Map value.
        let value = TypedValue::new_pair(
            TypedValue::new_pair(bm(0), bm(1)),
            TypedValue::new_pair(
                TypedValue::Or(Or::Left(Rc::new(bm(2)))),
                TypedValue::new_pair(
                    TypedValue::Option(Some(Rc::new(bm(3)))),
                    TypedValue::new_pair(
                        TypedValue::List(MichelsonList::from(vec![Rc::new(bm(4))])),
                        TypedValue::Map(RedBlackTreeMap::from_iter([(
                            Rc::new(TypedValue::int(0)),
                            Rc::new(bm(5)),
                        )])),
                    ),
                ),
            ),
        );
        let mut ids = vec![];
        value.view_big_map_ids(&mut ids);
        ids.sort();
        assert_eq!(
            ids,
            (0..=5).map(BigMapId::from).collect::<Vec<_>>(),
            "view_big_map_ids missed a big map in some container position"
        );
    }

    /// The mutable walk must not unshare a subtree that holds no big map:
    /// `DUP` is an `Rc::clone`, so a duplicated multi-gigabyte value would
    /// otherwise be deep-copied once per occurrence and exhaust the kernel's
    /// `wasm32` heap (L2-1831). Asserted on pointer identity rather than
    /// value equality, which a deep copy would still satisfy.
    #[test]
    fn walk_leaves_big_map_free_subtrees_shared() {
        let shared = Rc::new(TypedValue::Bytes(vec![0xab; 64]));
        // The value shape of the L2-1831 reproduction: one operation `DUP`ed
        // into a three-element `list operation`, all three elements pointing
        // at a single allocation.
        let mut root = TypedValue::List(MichelsonList::from(vec![
            shared.clone(),
            shared.clone(),
            shared.clone(),
        ]));
        let strong_before = Rc::strong_count(&shared);

        let mut visited = 0;
        root.for_each_big_map_mut(&mut |_| visited += 1);

        assert_eq!(visited, 0, "no big map to visit");
        assert_eq!(
            Rc::strong_count(&shared),
            strong_before,
            "the walk copied a big-map-free subtree"
        );
        let TypedValue::List(elements) = &root else {
            panic!("root is no longer a list")
        };
        for element in elements.iter() {
            assert!(Rc::ptr_eq(element, &shared));
        }
    }

    /// Mutable-walk counterpart of
    /// [view_big_map_ids_covers_all_container_positions]: a big map sitting in
    /// any container position must be visited by `for_each_big_map_mut`, and
    /// in AST pre-order. [dump_one_big_map] allocates lazy-storage ids in
    /// visit order, so this order is consensus-observable — a container arm
    /// that visits out of order, or not at all, changes execution results.
    ///
    /// `test_big_map_to_storage_update::dump_maps` only ever builds a
    /// right-nested comb of `Pair`s, so without this the `Or` / `Option` /
    /// `List` / `Map` / `Operation` arms have no ordering coverage.
    #[test]
    fn mutable_walk_visits_every_container_position_in_order() {
        let bm = |id: i64| {
            TypedValue::BigMap(BigMap {
                content: BigMapContent::FromId(BigMapFromId {
                    id: id.into(),
                    overlay: RedBlackTreeMap::new(),
                }),
                key_type: Type::Int,
                value_type: Type::Int,
            })
        };
        let operation_carrying = |inner: TypedValue<'static>| {
            TypedValue::new_operation(
                crate::ast::Operation::TransferTokens(TransferTokens {
                    param: inner,
                    destination_address:
                        crate::ast::michelson_address::Address::try_from(
                            "tz1Nw5nr152qddEjKT2dKBH8XcBMDAg72iLw",
                        )
                        .unwrap(),
                    amount: 0,
                }),
                0,
            )
        };
        // Distinct ids, laid out so that AST pre-order is 0,1,2,3,4,5,6.
        let mut value = TypedValue::new_pair(
            TypedValue::new_pair(bm(0), bm(1)),
            TypedValue::new_pair(
                TypedValue::Or(Or::Left(Rc::new(bm(2)))),
                TypedValue::new_pair(
                    TypedValue::Option(Some(Rc::new(bm(3)))),
                    TypedValue::new_pair(
                        TypedValue::List(MichelsonList::from(vec![
                            Rc::new(bm(4)),
                            Rc::new(operation_carrying(bm(5))),
                        ])),
                        TypedValue::Map(RedBlackTreeMap::from_iter([(
                            Rc::new(TypedValue::int(0)),
                            Rc::new(bm(6)),
                        )])),
                    ),
                ),
            ),
        );

        let mut visit_order = vec![];
        value.for_each_big_map_mut(&mut |map| {
            if let BigMapContent::FromId(ref m) = map.content {
                visit_order.push(m.id.clone())
            }
        });
        assert_eq!(
            visit_order,
            (0..=6).map(BigMapId::from).collect::<Vec<_>>(),
            "the mutable walk missed a container position or visited out of order"
        );
        // The rebuilt value must still expose the same big maps in the same
        // order, i.e. the rebuild put every child back where it belongs.
        let mut ids_after = vec![];
        value.view_big_map_ids(&mut ids_after);
        assert_eq!(ids_after, (0..=6).map(BigMapId::from).collect::<Vec<_>>());
    }

    /// The walk recurses once per level of a value whose depth the contract
    /// chooses, against the kernel's 1 MiB stack, so its frame size is a
    /// safety property. Pins that a spine far deeper than anything the
    /// existing dump tests build still completes.
    ///
    /// This is a frame-size regression guard, NOT proof of unbounded-depth
    /// safety. The walk is recursive, before and after the copy-on-write
    /// rewrite, and a deep enough spine overflows it.
    ///
    /// **The cost per level depends on the container**, because the `List`,
    /// `Map` and `Operation` arms live in `#[inline(never)]` helpers, so
    /// recursing through one of those costs two frames per level rather than
    /// one. Measured on this debug build (`sub $…,%rsp` plus pushes plus the
    /// return address):
    ///
    /// | spine   | frames per level          | bytes |
    /// |---------|---------------------------|-------|
    /// | `pair`  | `update_big_maps`         |   704 |
    /// | `list`  | ` + …_in_list`            |  1056 |
    /// | `map`   | ` + …_in_map`             |  1200 |
    ///
    /// So all three shapes are exercised here, and `DEPTH` is set for the
    /// worst of them: 1 MiB / 1200 ≈ 870 levels, leaving a margin. A `pair`
    /// spine alone would pass at 1_000 and prove much less.
    ///
    /// Reaching such a depth takes straight-line code — a `LOOP` body has to
    /// preserve the stack type, so it cannot grow a spine — which bounds it by
    /// the contract's code size rather than by `MICHELSON_MAXIMUM_TYPE_SIZE`,
    /// since that parse cap does not bound instruction-synthesised types (see
    /// [crate::bounded_fmt]). Defence-in-depth, then, rather than an open
    /// vector — but this walk is the last recursive traversal left, `Drop`,
    /// `Debug`, the untypers and the comparison walk having all been made
    /// iterative (L2-1446, L2-1672). Raise `DEPTH` to 100_000 to match
    /// `drop_safety` once this one is too.
    #[test]
    fn walk_survives_a_deep_spine_on_the_kernel_stack() {
        // Sized for the `map` spine, the most expensive of the three.
        const DEPTH: usize = 500;

        fn deep_pair(depth: usize) -> TypedValue<'static> {
            (0..depth).fold(TypedValue::Unit, |acc, _| {
                TypedValue::new_pair(TypedValue::Unit, acc)
            })
        }
        fn deep_list(depth: usize) -> TypedValue<'static> {
            (0..depth).fold(TypedValue::Unit, |acc, _| {
                TypedValue::List(MichelsonList::from(vec![Rc::new(acc)]))
            })
        }
        fn deep_map(depth: usize) -> TypedValue<'static> {
            (0..depth).fold(TypedValue::Unit, |acc, _| {
                TypedValue::Map(RedBlackTreeMap::from_iter([(
                    Rc::new(TypedValue::int(0)),
                    Rc::new(acc),
                )]))
            })
        }

        for build in [deep_pair, deep_list, deep_map] {
            std::thread::Builder::new()
                // The WASM kernel stack budget.
                .stack_size(1024 * 1024)
                .spawn(move || {
                    let mut value = build(DEPTH);
                    let mut visited = 0;
                    value.for_each_big_map_mut(&mut |_| visited += 1);
                    assert_eq!(visited, 0);
                })
                .unwrap()
                .join()
                .expect("worker thread completes without stack overflow");
        }
    }

    /// The flip side of [walk_leaves_big_map_free_subtrees_shared]: a big map
    /// under a shared spine is still reached, still visited once per
    /// occurrence, and the rebuilt value carries `f`'s writes — while the
    /// big-map-free sibling stays shared.
    #[test]
    fn walk_updates_big_maps_under_a_shared_spine() {
        let big_map = |id: i64| {
            TypedValue::BigMap(BigMap {
                content: BigMapContent::FromId(BigMapFromId {
                    id: id.into(),
                    overlay: RedBlackTreeMap::new(),
                }),
                key_type: Type::Int,
                value_type: Type::Int,
            })
        };
        let shared_payload = Rc::new(TypedValue::Bytes(vec![0xcd; 64]));
        let shared_spine = Rc::new(TypedValue::new_pair_rc(
            Rc::new(big_map(7)),
            shared_payload.clone(),
        ));
        let mut root = TypedValue::List(MichelsonList::from(vec![
            shared_spine.clone(),
            shared_spine.clone(),
        ]));

        // Renumber every visited big map, so each visit is observable.
        let mut visited = 0;
        root.for_each_big_map_mut(&mut |map| {
            visited += 1;
            if let BigMapContent::FromId(ref mut m) = map.content {
                m.id = BigMapId::from(100 + visited);
            }
        });

        assert_eq!(visited, 2, "each occurrence must be visited on its own");
        // Only the pair spine is rebuilt; its big-map-free half is carried
        // over as an `Rc::clone`, never copied.
        let TypedValue::List(elements) = &root else {
            panic!("root is no longer a list")
        };
        for element in elements.iter() {
            let TypedValue::Pair(_, payload) = &**element else {
                panic!("element is no longer a pair")
            };
            assert!(
                Rc::ptr_eq(payload, &shared_payload),
                "the big-map-free half of the pair was copied"
            );
        }
        let mut ids = vec![];
        root.view_big_map_ids(&mut ids);
        assert_eq!(ids, vec![BigMapId::from(101), BigMapId::from(102)]);
        // The original is untouched: rebuilding is copy-on-write.
        let mut original_ids = vec![];
        shared_spine.view_big_map_ids(&mut original_ids);
        assert_eq!(original_ids, vec![BigMapId::from(7)]);
    }
}
