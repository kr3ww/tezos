// SPDX-FileCopyrightText: 2025 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

use std::{
    fmt,
    num::NonZeroU64,
    ops::{Add, Sub},
};

use crate::default::ConstDefault;

/// Virtual address
#[derive(
    Copy,
    Clone,
    PartialEq,
    Eq,
    PartialOrd,
    Ord,
    derive_more::From,
    derive_more::Into,
    serde::Serialize,
    serde::Deserialize,
)]
pub struct VirtAddr(u64);

impl VirtAddr {
    ///
    pub const fn new(addr: u64) -> Self {
        Self(addr)
    }

    /// Return an aligned address that is equal or lower than the current address.
    pub const fn align_down(self, align: NonZeroU64) -> Self {
        let mask = !(align.get() - 1);
        VirtAddr(self.0 & mask)
    }

    /// Return an aligned address that is equal or higher than the current address.
    pub const fn align_up(self, align: NonZeroU64) -> Option<Self> {
        let max_unaligned = align.get() - 1;
        let mask = !max_unaligned;
        let Some(one_higher) = self.0.checked_add(max_unaligned) else {
            // The ? operator is not allowed in const functions
            return None;
        };
        Some(VirtAddr(one_higher & mask))
    }

    ///
    pub const fn is_aligned(self, align: NonZeroU64) -> bool {
        (self.0 & (align.get() - 1)) == 0
    }
}

impl ConstDefault for VirtAddr {
    const DEFAULT: Self = VirtAddr(u64::MAX);
}

impl fmt::Debug for VirtAddr {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        write!(f, "{:#x}", self.0)
    }
}

impl fmt::Display for VirtAddr {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        write!(f, "{:#x}", self.0)
    }
}

impl Add<u64> for VirtAddr {
    type Output = Self;

    fn add(self, rhs: u64) -> Self::Output {
        VirtAddr(self.0.wrapping_add(rhs))
    }
}

impl Sub for VirtAddr {
    type Output = i64;

    fn sub(self, rhs: Self) -> Self::Output {
        (self.0 as i64).wrapping_sub(rhs.0 as i64)
    }
}

impl Sub<u64> for VirtAddr {
    type Output = Self;

    fn sub(self, rhs: u64) -> Self::Output {
        VirtAddr(self.0.wrapping_sub(rhs))
    }
}
