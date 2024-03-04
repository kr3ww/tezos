// SPDX-FileCopyrightText: 2023 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

use super::alloc::{Choreographer, Location, Placed};
use std::{array, marker::PhantomData};

/// Structural description of a state type
pub trait Layout {
    /// Representation of the locations in the state backend
    type Placed;

    /// Arrange the locations for atoms of this layout using a [Choreographer].
    fn place_with(alloc: &mut Choreographer) -> Self::Placed;

    /// See [`Choreographer::place`].
    fn placed() -> Placed<Self::Placed> {
        Choreographer::place::<Self>()
    }

    /// Representation of the allocated regions in the state backend
    type Allocated<B: super::Manager>;

    /// Representation of the allocated regions in the state backend
    type AllocatedRO<B: super::ManagerRO>;

    /// Allocate regions in the given state backend.
    fn allocate<B: super::Manager>(backend: &mut B, placed: Self::Placed) -> Self::Allocated<B>;

    /// Allocate regions in the given state backend.
    fn allocate_ro<B: super::ManagerRO>(backend: &B, placed: Self::Placed) -> Self::AllocatedRO<B>;
}

/// `L::Placed`
pub type PlacedOf<L> = <L as Layout>::Placed;

/// `L::Allocated`
pub type AllocatedOf<L, M> = <L as Layout>::Allocated<M>;

pub type AllocatedOfRO<L, M> = <L as Layout>::AllocatedRO<M>;

/// Layout for a single value
#[repr(transparent)]
pub struct Atom<T> {
    _pd: PhantomData<T>,
}

impl<T: super::Elem> Layout for Atom<T> {
    type Placed = Location<T>;

    fn place_with(alloc: &mut Choreographer) -> Self::Placed {
        alloc.alloc()
    }

    type Allocated<B: super::Manager> = super::Cell<T, B, B::Region<T, 1>>;

    fn allocate<B: super::Manager>(backend: &mut B, placed: Self::Placed) -> Self::Allocated<B> {
        backend.allocate_cell(placed)
    }

    type AllocatedRO<B: super::ManagerRO> = super::Cell<T, B, B::RegionRO<T, 1>>;

    fn allocate_ro<B: super::ManagerRO>(backend: &B, placed: Self::Placed) -> Self::AllocatedRO<B> {
        backend.allocate_cell_ro(placed)
    }
}

/// Layout for a fixed number of values
#[repr(transparent)]
pub struct Array<T, const LEN: usize> {
    _pd: PhantomData<T>,
}

impl<T: super::Elem, const LEN: usize> Layout for Array<T, LEN> {
    type Placed = Location<[T; LEN]>;

    fn place_with(alloc: &mut Choreographer) -> Self::Placed {
        alloc.alloc()
    }

    type Allocated<B: super::Manager> = B::Region<T, LEN>;

    fn allocate<B: super::Manager>(backend: &mut B, placed: Self::Placed) -> Self::Allocated<B> {
        backend.allocate_region(placed)
    }

    type AllocatedRO<B: super::ManagerRO> = B::RegionRO<T, LEN>;

    fn allocate_ro<B: super::ManagerRO>(backend: &B, placed: Self::Placed) -> Self::AllocatedRO<B> {
        backend.allocate_region_ro(placed)
    }
}

impl<A, B> Layout for (A, B)
where
    A: Layout,
    B: Layout,
{
    type Placed = (A::Placed, B::Placed);

    fn place_with(alloc: &mut Choreographer) -> Self::Placed {
        (A::place_with(alloc), B::place_with(alloc))
    }

    type Allocated<Back: super::Manager> = (A::Allocated<Back>, B::Allocated<Back>);

    fn allocate<Back: super::Manager>(
        backend: &mut Back,
        placed: Self::Placed,
    ) -> Self::Allocated<Back> {
        (
            A::allocate(backend, placed.0),
            B::allocate(backend, placed.1),
        )
    }

    type AllocatedRO<Back: super::ManagerRO> =
        (A::AllocatedRO<Back>, B::AllocatedRO<Back>);

    fn allocate_ro<Back: super::ManagerRO>(
        backend: &Back,
        placed: Self::Placed,
    ) -> Self::AllocatedRO<Back> {
        (
            A::allocate_ro(backend, placed.0),
            B::allocate_ro(backend, placed.1),
        )
    }
}

impl<A, B, C> Layout for (A, B, C)
where
    A: Layout,
    B: Layout,
    C: Layout,
{
    type Placed = (A::Placed, B::Placed, C::Placed);

    fn place_with(alloc: &mut Choreographer) -> Self::Placed {
        (
            A::place_with(alloc),
            B::place_with(alloc),
            C::place_with(alloc),
        )
    }

    type Allocated<Back: super::Manager> =
        (A::Allocated<Back>, B::Allocated<Back>, C::Allocated<Back>);

    fn allocate<Back: super::Manager>(
        backend: &mut Back,
        placed: Self::Placed,
    ) -> Self::Allocated<Back> {
        (
            A::allocate(backend, placed.0),
            B::allocate(backend, placed.1),
            C::allocate(backend, placed.2),
        )
    }

    type AllocatedRO<Back: super::ManagerRO> =
        (A::AllocatedRO<Back>, B::AllocatedRO<Back>, C::AllocatedRO<Back>);

    fn allocate_ro<Back: super::ManagerRO>(
        backend: &Back,
        placed: Self::Placed,
    ) -> Self::AllocatedRO<Back> {
        (
            A::allocate_ro(backend, placed.0),
            B::allocate_ro(backend, placed.1),
            C::allocate_ro(backend, placed.2),
        )
    }
}

impl<A, B, C, D> Layout for (A, B, C, D)
where
    A: Layout,
    B: Layout,
    C: Layout,
    D: Layout,
{
    type Placed = (A::Placed, B::Placed, C::Placed, D::Placed);

    fn place_with(alloc: &mut Choreographer) -> Self::Placed {
        (
            A::place_with(alloc),
            B::place_with(alloc),
            C::place_with(alloc),
            D::place_with(alloc),
        )
    }

    type Allocated<Back: super::Manager> = (
        A::Allocated<Back>,
        B::Allocated<Back>,
        C::Allocated<Back>,
        D::Allocated<Back>,
    );

    fn allocate<Back: super::Manager>(
        backend: &mut Back,
        placed: Self::Placed,
    ) -> Self::Allocated<Back> {
        (
            A::allocate(backend, placed.0),
            B::allocate(backend, placed.1),
            C::allocate(backend, placed.2),
            D::allocate(backend, placed.3),
        )
    }

    type AllocatedRO<Back: super::ManagerRO> =
        (A::AllocatedRO<Back>, B::AllocatedRO<Back>, C::AllocatedRO<Back>, D::AllocatedRO<Back>);

    fn allocate_ro<Back: super::ManagerRO>(
        backend: &Back,
        placed: Self::Placed,
    ) -> Self::AllocatedRO<Back> {
        (
            A::allocate_ro(backend, placed.0),
            B::allocate_ro(backend, placed.1),
            C::allocate_ro(backend, placed.2),
            D::allocate_ro(backend, placed.3),
        )
    }
}

impl<A, B, C, D, E> Layout for (A, B, C, D, E)
where
    A: Layout,
    B: Layout,
    C: Layout,
    D: Layout,
    E: Layout,
{
    type Placed = (A::Placed, B::Placed, C::Placed, D::Placed, E::Placed);

    fn place_with(alloc: &mut Choreographer) -> Self::Placed {
        (
            A::place_with(alloc),
            B::place_with(alloc),
            C::place_with(alloc),
            D::place_with(alloc),
            E::place_with(alloc),
        )
    }

    type Allocated<Back: super::Manager> = (
        A::Allocated<Back>,
        B::Allocated<Back>,
        C::Allocated<Back>,
        D::Allocated<Back>,
        E::Allocated<Back>,
    );

    fn allocate<Back: super::Manager>(
        backend: &mut Back,
        placed: Self::Placed,
    ) -> Self::Allocated<Back> {
        (
            A::allocate(backend, placed.0),
            B::allocate(backend, placed.1),
            C::allocate(backend, placed.2),
            D::allocate(backend, placed.3),
            E::allocate(backend, placed.4),
        )
    }

    type AllocatedRO<Back: super::ManagerRO> =
        (A::AllocatedRO<Back>, B::AllocatedRO<Back>, C::AllocatedRO<Back>, D::AllocatedRO<Back>, E::AllocatedRO<Back>);

    fn allocate_ro<Back: super::ManagerRO>(
        backend: &Back,
        placed: Self::Placed,
    ) -> Self::AllocatedRO<Back> {
        (
            A::allocate_ro(backend, placed.0),
            B::allocate_ro(backend, placed.1),
            C::allocate_ro(backend, placed.2),
            D::allocate_ro(backend, placed.3),
            E::allocate_ro(backend, placed.4),
        )
    }
}

impl<T, const LEN: usize> Layout for [T; LEN]
where
    T: Layout,
{
    type Placed = [T::Placed; LEN];

    fn place_with(alloc: &mut Choreographer) -> Self::Placed {
        array::from_fn(|_| T::place_with(alloc))
    }

    type Allocated<B: super::Manager> = [T::Allocated<B>; LEN];

    fn allocate<B: super::Manager>(backend: &mut B, placed: Self::Placed) -> Self::Allocated<B> {
        placed.map(|placed| T::allocate(backend, placed))
    }

    type AllocatedRO<B: super::ManagerRO> = [T::AllocatedRO<B>; LEN];

    fn allocate_ro<B: super::ManagerRO>(backend: &B, placed: Self::Placed) -> Self::AllocatedRO<B> {
        placed.map(|placed| T::allocate_ro(backend, placed))
    }
}
