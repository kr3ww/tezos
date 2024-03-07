// SPDX-FileCopyrightText: 2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

use super::{AllocatedOf, Atom, Cell, Elem, Manager};
use std::{convert::TryFrom, fmt, marker::PhantomData};

///
pub struct IsoCell<R: Elem, T, M: Manager> {
    cell: Cell<R, M>,
    _pd: PhantomData<T>,
}

///
pub type IsoCellLayout<R> = Atom<R>;

impl<R: Elem, T, M: Manager> IsoCell<R, T, M> {
    ///
    pub fn bind(space: AllocatedOf<IsoCellLayout<R>, M>) -> Self {
        Self {
            cell: Cell::bind(space),
            _pd: PhantomData,
        }
    }
}

impl<R: Elem, T: Default + Into<R>, M: Manager> IsoCell<R, T, M> {
    ///
    pub fn reset(&mut self) {
        self.cell.write(T::default().into());
    }
}

impl<R: Elem, T, M: Manager> IsoCell<R, T, M>
where
    T: From<R> + Into<R>,
{
    ///
    pub fn read(&self) -> T
    where
        <T as TryFrom<R>>::Error: fmt::Debug,
    {
        T::from(self.cell.read())
    }

    ///
    pub fn write(&mut self, value: T) {
        self.cell.write(value.into())
    }
}
