// SPDX-FileCopyrightText: 2023 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

// We need a private module containing the super trait to allow us to seal the
// [ReadWritePerms] trait.
mod seal {
    pub trait Sealed {}

    impl Sealed for super::ReadOnly {}

    impl Sealed for super::ReadWrite {}

    pub enum Void {}
}

pub struct ReadOnly(seal::Void);

pub struct ReadWrite(seal::Void);

pub trait ReadPerms: seal::Sealed {
    type Ref<'a, T: 'a>;

    type Ptr<T>;
}

impl ReadPerms for ReadOnly {
    type Ref<'a, T: 'a> = &'a T;

    type Ptr<T> = *const T;
}

impl ReadPerms for ReadWrite {
    type Ref<'a, T: 'a> = &'a T;

    type Ptr<T> = *const T;
}

pub trait WritePerms: ReadPerms {
    type MutRef<'a, T: 'a>;

    type MutPtr<T>;
}

impl WritePerms for ReadWrite {
    type MutRef<'a, T: 'a> = &'a mut T;

    type MutPtr<T> = *mut T;
}
