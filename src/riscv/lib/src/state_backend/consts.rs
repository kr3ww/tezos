// SPDX-FileCopyrightText: 2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

use super::{AllocatedOf, CellRead, CellWrite, EmptyLayout, Manager};
use std::marker::PhantomData;

pub type ConstCellLayout = EmptyLayout;

pub trait ConstCellValue {
    type ConstType;
    const VALUE: Self::ConstType;
}

/// Cell representing an enumeration type
pub struct ConstCell<T, M>
where
    M: Manager,
    T: ConstCellValue,
{
    _pd: PhantomData<(T, M)>,
}

impl<T, M> ConstCell<T, M>
where
    M: Manager,
    T: ConstCellValue,
{
    pub fn bind(_space: AllocatedOf<ConstCellLayout, M>) -> Self {
        Self { _pd: PhantomData }
    }
}

impl<T, M> CellRead for ConstCell<T, M>
where
    M: Manager,
    T: ConstCellValue,
{
    type Value = T::ConstType;

    #[inline(always)]
    fn read(&self) -> Self::Value {
        T::VALUE
    }
}

impl<T, M> CellWrite for ConstCell<T, M>
where
    M: Manager,
    T: ConstCellValue,
{
    #[inline(always)]
    fn write(&mut self, _value: Self::Value) {}

    #[inline(always)]
    fn replace(&mut self, _value: Self::Value) -> Self::Value {
        T::VALUE
    }
}
