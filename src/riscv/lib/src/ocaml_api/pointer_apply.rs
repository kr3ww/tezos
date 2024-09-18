// SPDX-FileCopyrightText: 2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

//! Defines extension traits for [`ocaml::Pointer`] holding either [`super::ImmutableState<T>`] or a [`super::MutableState<T>`]

use super::move_semantics::{ImmutableState, MutableState};

ocaml::custom!(ImmutableState<T>);
ocaml::custom!(MutableState<T>);

/// Introduces `apply` and `apply_ro` methods for operating over
/// an immutable state of type `T`.
pub trait ImmutableApply<T>
where
    Self: Sized,
{
    /// Apply a mutable function on a [`ImmutableState<T>`] held under an [`ocaml::Pointer`].
    /// It may perform a deep copy if the reference is not unique.
    fn apply<R>(self, f: impl FnOnce(&mut T) -> R) -> (Self, R);

    /// Apply an immutable function on a [`ImmutableState<T>`] held under an [`ocaml::Pointer`].
    fn apply_ro<R>(&self, f: impl FnOnce(&T) -> R) -> R;
}

impl<T> ImmutableApply<T> for ocaml::Pointer<ImmutableState<T>>
where
    T: Clone,
{
    fn apply<R>(self, f: impl FnOnce(&mut T) -> R) -> (Self, R) {
        let (new_state, result) = self.as_ref().to_owned().apply(f);
        (new_state.into(), result)
    }

    fn apply_ro<R>(&self, f: impl FnOnce(&T) -> R) -> R {
        self.as_ref().apply_ro(f)
    }
}

/// Introduces `apply` and `apply_ro` methods for operating over
/// a mutable state of type `T`.
pub trait MutableApply<T>
where
    Self: Sized,
{
    /// Apply a mutable function on a [`MutableState<T>`] held under an [`ocaml::Pointer`].
    /// It may perform a deep copy if the reference is not unique.
    fn apply<R>(self, f: impl FnOnce(&mut T) -> R) -> R;

    /// Apply an immutable function on a [`MutableState<T>`] held under an [`ocaml::Pointer`].
    fn apply_ro<R>(&self, f: impl FnOnce(&T) -> R) -> R;
}

impl<T> MutableApply<T> for ocaml::Pointer<MutableState<T>>
where
    T: Clone,
{
    fn apply<R>(mut self, f: impl FnOnce(&mut T) -> R) -> R {
        self.as_mut().apply(f)
    }

    fn apply_ro<R>(&self, f: impl FnOnce(&T) -> R) -> R {
        self.as_ref().apply_ro(f)
    }
}
