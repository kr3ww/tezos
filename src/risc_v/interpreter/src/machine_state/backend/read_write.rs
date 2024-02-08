// SPDX-FileCopyrightText: 2023 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

// We need a private module containing the super trait to allow us to seal the
// [ReadWritePerms] trait.
mod seal {
    pub trait Marker {}

    impl Marker for super::Immutable {}

    impl Marker for super::Mutable {}

    pub enum Void {}
}

pub struct Immutable(seal::Void);

pub struct Mutable(seal::Void);

pub trait Readable: seal::Marker {
    type Ref<'a, T: 'a>;

    type Ptr<T>;
}

impl Readable for Immutable {
    type Ref<'a, T: 'a> = &'a T;

    type Ptr<T> = *const T;
}

impl Readable for Mutable {
    type Ref<'a, T: 'a> = &'a T;

    type Ptr<T> = *const T;
}

pub trait Writable: Readable {
    type MutRef<'a, T: 'a>;

    type MutPtr<T>;
}

impl Writable for Mutable {
    type MutRef<'a, T: 'a> = &'a mut T;

    type MutPtr<T> = *mut T;
}

pub trait Permissioned {
    type Marker: seal::Marker;
}
