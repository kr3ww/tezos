// SPDX-FileCopyrightText: 2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

//! # Move semantics aware state types
//!
//! Mutable and Immutable wrappers over a generic type `T`.
//! Exposes a mutable & immutable API to an underlying state when interfacing with OCaml

use std::sync::Arc;

#[derive(Clone)]
pub struct ImmutableState<T>(Arc<T>);

impl<T> ImmutableState<T> {
    pub fn new(state: T) -> Self {
        ImmutableState(Arc::new(state))
    }
}

/// Simple [`ImmutableState`]. Functions that modify state can have signature `ImmutableState -> ImmutableState`
impl<T> ImmutableState<T>
where
    T: Clone,
{
    /// Create a new [`MutableState`] based on the current immutable state.
    #[inline]
    pub fn as_mut_state(&self) -> MutableState<T> {
        // Avoid doing a deep copy when calling the conversion function.
        // Instead, copy the state eventually when an actual mutable operation is called over the state.
        MutableState::Borrowed(Arc::clone(&self.0))
    }

    /// Apply a read-only function `f` over the underlying state. Never clones data.
    #[inline]
    pub fn apply_ro<R>(&self, f: impl FnOnce(&T) -> R) -> R {
        f(&self.0)
    }

    /// Apply a mutable function `f` over the underlying state. Moves the old data to the new object.
    #[inline]
    pub fn apply_imm<R>(&self, f: impl FnOnce(&mut T) -> R) -> (Self, R)
    where
        T: Clone,
    {
        let mut new_state = (*self.0).clone();
        let result = f(&mut new_state);
        return (ImmutableState::new(new_state), result);
    }
}

/// [`MutableState`] can hold a state of type `T` and have it borrowed or owned.
/// Mutable functions never return a new reference, as the mutation occurs in place.
/// Signatures allowed to use this type are: `MutableState -> unit` or `MutableState -> metadata`
///
/// Lifecycle of a [`MutableState`] is:
/// 1. Created from an [`ImmutableState`] becoming [`MutableState::Borrowed`].
/// 2. Transform to [`MutableState::Owned`] when a mutable operation is performed on [`MutableState::Borrowed`].
///
/// or
///
/// 1. Created from an underlying state `T` directly with constructor [`MutableState::Owned`]
#[derive(Clone)]
pub enum MutableState<T> {
    /// Owned variant of the state. When a mutating function is applied, the state is NOT copied, saving memory.
    Owned(T),
    /// Borrowed variant of the state.
    Borrowed(Arc<T>),
}

impl<T> MutableState<T>
where
    T: Clone,
{
    /// Create a new [`ImmutableState`] based on the current mutable state
    #[inline]
    pub fn as_imm_state(&self) -> ImmutableState<T> {
        match self {
            // Make a deep copy, since the underlying state can be mutated in place later
            MutableState::Owned(state) => ImmutableState(Arc::new(state.clone())),
            // Make a shallow copy
            MutableState::Borrowed(arc_state) => ImmutableState(Arc::clone(arc_state)),
        }
    }

    /// Apply a read-only function `f` over the underlying state. Never clones data.
    #[inline]
    pub fn apply_ro<R>(&self, f: impl FnOnce(&T) -> R) -> R {
        match self {
            MutableState::Owned(state) => f(state),
            MutableState::Borrowed(state) => f(state),
        }
    }

    /// Apply a mutable function `f` over the underlying state. Mutate in place if possible.
    #[inline]
    pub fn apply_mut<R>(&mut self, f: impl FnOnce(&mut T) -> R) -> R
    where
        T: Clone,
    {
        match self {
            MutableState::Owned(state) => f(state),
            MutableState::Borrowed(arc_state) => {
                // XXX: We would like to use Arc::try_unwrap to optimize a possible clone
                // if this reference is the only reference left,
                // However, ocaml::Pointer does not have a "try_unwrap"-like function
                let mut new_state = (**arc_state).clone();
                let result = f(&mut new_state);
                *self = MutableState::Owned(new_state);
                result
            }
        }
    }
}
