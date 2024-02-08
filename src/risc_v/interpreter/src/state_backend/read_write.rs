// SPDX-FileCopyrightText: 2023 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

// We need a private module containing the super trait to allow us to seal the
// [ReadWritePerms] trait.
mod seal {
    pub trait Seal {}

    impl Seal for super::Immutable {}

    impl Seal for super::Mutable {}

    pub enum Void {}
}

pub struct Immutable(seal::Void);

pub struct Mutable(seal::Void);

pub trait HasRefs: seal::Seal {
    type Ref<'a, T: 'a>;

    type Ptr<T>;
}

impl HasRefs for Immutable {
    type Ref<'a, T: 'a> = &'a T;

    type Ptr<T> = *const T;
}

impl HasRefs for Mutable {
    type Ref<'a, T: 'a> = &'a mut T;

    type Ptr<T> = *mut T;
}

pub trait AllowsMut: HasRefs {}

impl AllowsMut for Mutable {}
