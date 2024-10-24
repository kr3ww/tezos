// SPDX-FileCopyrightText: 2024 Nomadic Labs <contact@nomadic-labs.com>
//
// SPDX-License-Identifier: MIT

//! Proof-generating backend
//!
//! Generic backend used for PVM proof generation, which wraps a manager and
//! records all state accesses performed during an evaluation step.
//! After evaluation, a [`merkle::MerkleTree`] over the PVM state can be obtained,
//! which can be partially blinded to produce a proof as a partial Merkle tree.
//! The structure of the Merkle tree is informed by the layout of the state, by
//! implementing [`merkle::Merkleisable`] for each of its components.

use super::{
    owned_backend::Owned, ManagerBase, ManagerRead, ManagerReadWrite, ManagerSerialise,
    ManagerWrite,
};
use merkle::AccessInfo;
use std::{
    cell::{Cell, RefCell},
    collections::BTreeSet,
};

pub mod merkle;

/// Proof-generating backend
pub struct ProofGen<'a, M: ManagerBase> {
    _pd: std::marker::PhantomData<&'a M>,
}

/// Proof region which wraps a region managed by another manager.
/// A `M::Region` is never split across multiple leaves when Merkleised. An access
/// to any part of the region is thus recorded as an access to the region as whole.
pub struct ProofRegion<'a, M: ManagerBase, E: 'static, const LEN: usize> {
    source: &'a mut M::Region<E, LEN>,
    read: Cell<bool>,
    write: Cell<bool>,
}

impl<'a, M: ManagerBase, E: 'static, const LEN: usize> ProofRegion<'a, M, E, LEN> {
    pub fn get_access_info(&self) -> AccessInfo {
        AccessInfo::from_bools(self.read.get(), self.write.get())
    }

    pub fn from_source_region(source: &'a mut M::Region<E, LEN>) -> Self {
        Self {
            source,
            read: Cell::new(false),
            write: Cell::new(false),
        }
    }
}

/// Proof dynamic region which wraps a dynamic region managed by another manager.
/// When Merkleising a `M::DynRegion`, its data can be split into multiple leaves.
/// Accesses are thus recorded for each address, or as a whole if the entire
/// region is accessed (see [`DynAccess`]).
pub struct ProofDynRegion<'a, M: ManagerBase, const LEN: usize> {
    source: &'a mut M::DynRegion<LEN>,
    read: RefCell<DynAccess>,
    write: RefCell<DynAccess>,
}

impl<'a, M: ManagerBase, const LEN: usize> ProofDynRegion<'a, M, LEN> {
    pub fn get_read(&self) -> DynAccess {
        self.read.take()
    }

    pub fn get_write(&self) -> DynAccess {
        self.write.take()
    }
}

/// A record of accessed addresses in a dynamic region
pub enum DynAccess {
    Partial(BTreeSet<usize>),
    All,
}

impl Default for DynAccess {
    fn default() -> Self {
        DynAccess::Partial(BTreeSet::new())
    }
}

impl DynAccess {
    /// Insert an accessed address and return true if it has not previously
    /// been accessed.
    pub fn insert(&mut self, address: usize) -> bool {
        match self {
            Self::All => false,
            Self::Partial(set) => set.insert(address),
        }
    }

    /// Check whether any address within a given range of addresses
    /// has been accessed.
    pub fn includes_range(&self, r: std::ops::Range<usize>) -> bool {
        match self {
            DynAccess::All => true,
            DynAccess::Partial(log) => log.range(r).next().is_some(),
        }
    }
}

impl<'a, M: ManagerBase> ManagerBase for ProofGen<'a, M> {
    type Region<E: 'static, const LEN: usize> = ProofRegion<'a, M, E, LEN>;

    type DynRegion<const LEN: usize> = ProofDynRegion<'a, M, LEN>;
}

/// Implementation of [`super::ManagerRead`] which wraps another manager and
/// additionally records read locations.
impl<'a, M: ManagerRead> ManagerRead for ProofGen<'a, M> {
    fn region_read<E: Copy, const LEN: usize>(region: &Self::Region<E, LEN>, index: usize) -> E {
        region.read.set(true);
        M::region_read(region.source, index)
    }

    fn region_ref<E: 'static, const LEN: usize>(region: &Self::Region<E, LEN>, index: usize) -> &E {
        M::region_ref(region.source, index)
    }

    fn region_read_all<E: Copy, const LEN: usize>(region: &Self::Region<E, LEN>) -> Vec<E> {
        region.read.set(true);
        M::region_read_all(region.source)
    }

    fn region_read_some<E: Copy, const LEN: usize>(
        region: &Self::Region<E, LEN>,
        offset: usize,
        buffer: &mut [E],
    ) {
        region.read.set(true);
        M::region_read_some(region.source, offset, buffer)
    }

    fn dyn_region_read<E: super::Elem, const LEN: usize>(
        region: &Self::DynRegion<LEN>,
        address: usize,
    ) -> E {
        region.read.borrow_mut().insert(address);
        M::dyn_region_read(region.source, address)
    }

    fn dyn_region_read_all<E: super::Elem, const LEN: usize>(
        region: &Self::DynRegion<LEN>,
        address: usize,
        values: &mut [E],
    ) {
        region.read.replace(DynAccess::All);
        M::dyn_region_read_all(region.source, address, values)
    }
}

/// Implementation of [`super::ManagerWrite`] which wraps another manager and
/// additionally records written locations.
impl<'a, M: ManagerWrite> ManagerWrite for ProofGen<'a, M> {
    fn region_write<E: Copy, const LEN: usize>(
        region: &mut Self::Region<E, LEN>,
        index: usize,
        value: E,
    ) {
        region.write.set(true);
        M::region_write(region.source, index, value)
    }

    fn region_write_all<E: Copy, const LEN: usize>(region: &mut Self::Region<E, LEN>, value: &[E]) {
        region.write.set(true);
        M::region_write_all(region.source, value)
    }

    fn region_write_some<E: Copy, const LEN: usize>(
        region: &mut Self::Region<E, LEN>,
        index: usize,
        buffer: &[E],
    ) {
        region.write.set(true);
        M::region_write_some(region.source, index, buffer)
    }

    fn dyn_region_write<E: super::Elem, const LEN: usize>(
        region: &mut Self::DynRegion<LEN>,
        address: usize,
        value: E,
    ) {
        region.write.borrow_mut().insert(address);
        M::dyn_region_write(region.source, address, value)
    }

    fn dyn_region_write_all<E: super::Elem, const LEN: usize>(
        region: &mut Self::DynRegion<LEN>,
        address: usize,
        values: &[E],
    ) {
        region.write.replace(DynAccess::All);
        M::dyn_region_write_all(region.source, address, values)
    }
}

/// Implementation of [`super::ManagerReadWrite`] which wraps another manager and
/// additionally records read and written locations.
impl<'a, M: ManagerReadWrite> ManagerReadWrite for ProofGen<'a, M> {
    fn region_replace<E: Copy, const LEN: usize>(
        region: &mut Self::Region<E, LEN>,
        index: usize,
        value: E,
    ) -> E {
        region.read.set(true);
        region.write.set(true);
        M::region_replace(region.source, index, value)
    }
}

impl<'a, M: ManagerSerialise> ManagerSerialise for ProofGen<'a, M> {
    fn serialise_region<E: serde::Serialize, const LEN: usize, S: serde::Serializer>(
        region: &Self::Region<E, LEN>,
        serializer: S,
    ) -> Result<S::Ok, S::Error> {
        M::serialise_region(region.source, serializer)
    }

    fn serialise_dyn_region<const LEN: usize, S: serde::Serializer>(
        region: &Self::DynRegion<LEN>,
        serializer: S,
    ) -> Result<S::Ok, S::Error> {
        M::serialise_dyn_region(region.source, serializer)
    }
}

pub trait ManagerTransMut<'a, A: ManagerBase, B: ManagerBase> {
    fn apply_region<E, const LEN: usize>(
        &'a mut self,
        region: &'a mut A::Region<E, LEN>,
    ) -> B::Region<E, LEN>;

    fn apply_dyn_region<const LEN: usize>(
        &mut self,
        region: &mut A::DynRegion<LEN>,
    ) -> B::DynRegion<LEN>;
}

pub struct NatTransMut;

impl<'a> ManagerTransMut<'a, Owned, ProofGen<'a, Owned>> for NatTransMut {
    fn apply_region<E, const LEN: usize>(
        &mut self,
        region: &'a mut <Owned as ManagerBase>::Region<E, LEN>,
    ) -> <ProofGen<'a, Owned> as ManagerBase>::Region<E, LEN> {
        let a = ProofRegion::from_source_region(region);
        a as <ProofGen<'a, Owned> as ManagerBase>::Region<E, LEN>
    }

    fn apply_dyn_region<const LEN: usize>(
        &mut self,
        region: &mut <Owned as ManagerBase>::DynRegion<LEN>,
    ) -> <ProofGen<'a, Owned> as ManagerBase>::DynRegion<LEN> {
        todo!()
    }
}

pub trait Traverse<'a> {
    type P: ManagerBase;

    type Output<M: ManagerBase>: Traverse<'a>;

    fn traverse<B: ManagerBase, F: ManagerTransMut<'a, Self::P, B>>(self, f: F) -> Self::Output<B>;
}
