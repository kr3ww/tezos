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

pub trait Handles: seal::Seal {
    type Ref<'a, T: 'a>;

    type Ptr<T>;
}

impl Handles for Immutable {
    type Ref<'a, T: 'a> = &'a T;

    type Ptr<T> = *const T;
}

impl Handles for Mutable {
    type Ref<'a, T: 'a> = &'a T;

    type Ptr<T> = *const T;
}

pub trait MutHandles: Handles {
    type MutRef<'a, T: 'a>;

    type MutPtr<T>;
}

impl MutHandles for Mutable {
    type MutRef<'a, T: 'a> = &'a mut T;

    type MutPtr<T> = *mut T;
}

// pub trait Permissioned {
//     type Handles: Handles;
// }

// pub trait Writable: Permissioned
// where
//     <Self as Permissioned>::Handles: MutHandles,
// {
// }

// impl<T: Permissioned> Writable for T where <Self as Permissioned>::Handles: MutHandles {}
