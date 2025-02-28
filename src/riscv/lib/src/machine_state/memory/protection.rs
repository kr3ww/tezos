// SPDX-FileCopyrightText: 2025 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

use super::Address;
use crate::state_backend::{
    AllocatedOf, Array, Cells, FnManager, ManagerBase, ManagerClone, ManagerDeserialise,
    ManagerRead, ManagerSerialise, ManagerWrite, Ref,
};

/// State layout for page permissions
pub type PagePermissionsLayout<const PAGES: usize> = Array<bool, PAGES>;

/// Tracks access permissions for each page
pub struct PagePermissions<const PAGES: usize, M: ManagerBase> {
    pages: Cells<bool, PAGES, M>,
}

impl<const PAGES: usize, M: ManagerBase> PagePermissions<PAGES, M> {
    /// Bind the given allocated space as a page protections state value.
    pub fn bind(space: AllocatedOf<PagePermissionsLayout<PAGES>, M>) -> Self {
        Self { pages: space }
    }

    /// Given a manager morphism `f : &M -> N`, return the layout's allocated structure containing
    /// the constituents of `N` that were produced from the constituents of `&M`.
    pub fn struct_ref<'a, F: FnManager<Ref<'a, M>>>(
        &'a self,
    ) -> AllocatedOf<PagePermissionsLayout<PAGES>, F::Output> {
        self.pages.struct_ref::<F>()
    }

    /// Check if the given address can be accessed.
    #[inline]
    pub fn can_access(&self, address: Address, length: usize) -> bool
    where
        M: ManagerRead,
    {
        if length < 1 {
            return true;
        }

        let address = address as usize;
        let start_page = address >> super::OFFSET_BITS;
        let end_page = address.wrapping_add(length).wrapping_sub(1) >> super::OFFSET_BITS;

        for page in start_page..=end_page {
            if !self.pages.read(page) {
                return false;
            }
        }

        true
    }

    /// Change the access permissions for the given range.
    pub fn modify_access(&mut self, address: Address, length: usize, accessible: bool)
    where
        M: ManagerWrite,
    {
        if length < 1 {
            return;
        }

        let address = address as usize;
        let start_page = address >> super::OFFSET_BITS;
        let end_page = address.wrapping_add(length).wrapping_sub(1) >> super::OFFSET_BITS;

        for page in start_page..=end_page {
            self.pages.write(page, accessible);
        }
    }
}

impl<'de, const PAGES: usize, M: ManagerDeserialise> serde::Deserialize<'de>
    for PagePermissions<PAGES, M>
{
    fn deserialize<D>(deserializer: D) -> Result<Self, D::Error>
    where
        D: serde::Deserializer<'de>,
    {
        Ok(Self {
            pages: Cells::deserialize(deserializer)?,
        })
    }
}

impl<const PAGES: usize, M: ManagerSerialise> serde::Serialize for PagePermissions<PAGES, M> {
    fn serialize<S>(&self, serializer: S) -> Result<S::Ok, S::Error>
    where
        S: serde::Serializer,
    {
        Cells::serialize(&self.pages, serializer)
    }
}

impl<const PAGES: usize, M: ManagerClone> Clone for PagePermissions<PAGES, M> {
    fn clone(&self) -> Self {
        Self {
            pages: self.pages.clone(),
        }
    }
}
