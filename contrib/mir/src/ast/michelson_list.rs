// SPDX-FileCopyrightText: [2023] Serokell <hi@serokell.io>
//
// SPDX-License-Identifier: MIT

//! Representation for typed Michelson `list 'a` values.

/// A representation of a Michelson list.
// MIR-UNIFY: `TypedValue::List(MichelsonList<Rc<Self>>)` recurses through this
// newtype, which Creusot can't infer is positive. It's an owned `Vec<T>`, so it
// is strictly positive in `T`; declare it. `interpret` still pattern-matches /
// iterates lists, so this stays a positive newtype (NOT opaque). Inert under
// plain rustc.
#[cfg_attr(creusot, creusot_std::macros::trusted(positive(T)))]
#[derive(Debug, Clone)]
#[cfg_attr(not(creusot), derive(Eq, PartialEq))]
pub struct MichelsonList<T>(Vec<T>);

// MIR-UNIFY (COMPARE wall): the derived `Eq`/`PartialEq` would demand
// `T: DeepModel` unconditionally. `list` is not a Michelson-comparable type
// (no COMPARE/SET/MAP key path on lists), so list equality is a Rust-level
// artifact, not a verified-core obligation. Under creusot, model the list as a
// `Seq` of the element model and provide a `#[trusted]` faithful `eq` leaf.
// Production keeps the real derive (byte-identical). Stays matchable (positive).
#[cfg(creusot)]
mod michelson_list_compare_model {
    use super::MichelsonList;
    use creusot_std::prelude::*;

    impl<T: DeepModel> DeepModel for MichelsonList<T> {
        type DeepModelTy = Seq<T::DeepModelTy>;
        #[logic(opaque)]
        fn deep_model(self) -> Seq<T::DeepModelTy> {
            dead
        }
    }

    impl<T: PartialEq + DeepModel> PartialEq for MichelsonList<T> {
        #[trusted]
        #[ensures(result == (self.deep_model() == other.deep_model()))]
        fn eq(&self, other: &Self) -> bool {
            let _ = other;
            unreachable!("MichelsonList equality is not on a verified path")
        }
    }
    impl<T: Eq + DeepModel> Eq for MichelsonList<T> {}
}

impl<T> MichelsonList<T> {
    /// Construct a new empty list.
    pub fn new() -> Self {
        MichelsonList(Vec::new())
    }

    /// Add an element to the start of the list.
    pub fn cons(&mut self, x: T) {
        self.0.push(x)
    }

    /// Remove an element from the start of the list.
    pub fn uncons(&mut self) -> Option<T> {
        self.0.pop()
    }

    /// Get the list length, i.e. the number of elements.
    #[allow(clippy::len_without_is_empty)]
    pub fn len(&self) -> usize {
        self.0.len()
    }

    /// Construct an iterator over references to the list elements.
    pub fn iter(&self) -> Iter<'_, T> {
        // delegate to `impl IntoIterator for &MichelsonList`
        self.into_iter()
    }

    /// Construct an iterator over mutable references to the list elements.
    pub fn iter_mut(&mut self) -> impl Iterator<Item = &mut T> {
        self.0.iter_mut().rev()
    }
}

impl<T> Default for MichelsonList<T> {
    fn default() -> Self {
        Self::new()
    }
}

/// Owning iterator for [MichelsonList].
pub struct IntoIter<T>(std::iter::Rev<std::vec::IntoIter<T>>);

impl<T> Iterator for IntoIter<T> {
    type Item = T;

    fn next(&mut self) -> Option<Self::Item> {
        self.0.next()
    }

    fn size_hint(&self) -> (usize, Option<usize>) {
        self.0.size_hint()
    }
}

impl<T> ExactSizeIterator for IntoIter<T> {}

// MIR-UNIFY (Phase A): `IntoIter`/`Iter` are 1-field newtypes over
// `Rev<vec::IntoIter>` / `Rev<slice::Iter>`, both of which already carry a
// creusot-std `IteratorSpec` (via `DoubleEndedIteratorSpec` on the underlying
// `vec::IntoIter` / `slice::Iter`). The driver's `for` loops over a
// `MichelsonList` therefore only need a *delegating* `IteratorSpec` that
// forwards `produces`/`completed`/laws to the inner `Rev`. Modeled on
// creusot-std's `Rev`/`Skip` newtype-delegation pattern (`std/iter/rev.rs`,
// `std/iter/skip.rs`). `#[cfg(creusot)]`, inert under plain rustc.
#[cfg(creusot)]
mod into_iter_spec {
    use super::IntoIter;
    use creusot_std::prelude::*;
    use creusot_std::resolve::structural_resolve;
    use std::iter::Rev;
    use std::vec::IntoIter as VecIntoIter;

    /// Opaque-logic accessor to the wrapped `Rev<vec::IntoIter>`.
    pub trait IntoIterExt<T> {
        #[logic]
        fn inner(self) -> Rev<VecIntoIter<T>>;
        #[logic]
        fn inner_mut(&mut self) -> &mut Rev<VecIntoIter<T>>;
    }

    impl<T> IntoIterExt<T> for IntoIter<T> {
        #[logic(opaque)]
        fn inner(self) -> Rev<VecIntoIter<T>> {
            dead
        }
        #[trusted]
        #[logic(opaque)]
        #[ensures((*self).inner() == *result && (^self).inner() == ^result)]
        fn inner_mut(&mut self) -> &mut Rev<VecIntoIter<T>> {
            dead
        }
    }

    impl<T> Resolve for IntoIter<T> {
        #[logic(open, prophetic, inline)]
        fn resolve(self) -> bool {
            resolve(self.inner())
        }
        #[trusted]
        #[logic(prophetic)]
        #[requires(structural_resolve(self))]
        #[ensures(self.resolve())]
        fn resolve_coherence(self) {}
    }

    impl<T> Invariant for IntoIter<T> {
        #[logic(prophetic, open, inline)]
        fn invariant(self) -> bool {
            inv(self.inner())
        }
    }

    impl<T> IteratorSpec for IntoIter<T> {
        #[logic(open, prophetic)]
        fn completed(&mut self) -> bool {
            pearlite! { self.inner_mut().completed() }
        }
        #[logic(open, prophetic)]
        fn produces(self, visited: Seq<Self::Item>, o: Self) -> bool {
            pearlite! { self.inner().produces(visited, o.inner()) }
        }
        #[logic(law)]
        #[ensures(self.produces(Seq::empty(), self))]
        fn produces_refl(self) {}
        #[logic(law)]
        #[requires(a.produces(ab, b))]
        #[requires(b.produces(bc, c))]
        #[ensures(a.produces(ab.concat(bc), c))]
        fn produces_trans(a: Self, ab: Seq<Self::Item>, b: Self, bc: Seq<Self::Item>, c: Self) {}
    }
}

/// Non-owning iterator for [MichelsonList].
pub struct Iter<'a, T>(std::iter::Rev<core::slice::Iter<'a, T>>);

impl<'a, T> Iterator for Iter<'a, T> {
    type Item = &'a T;

    fn next(&mut self) -> Option<Self::Item> {
        self.0.next()
    }

    fn size_hint(&self) -> (usize, Option<usize>) {
        self.0.size_hint()
    }
}

impl<T> ExactSizeIterator for Iter<'_, T> {}

// MIR-UNIFY (Phase A): delegating `IteratorSpec` for the borrowing `Iter`
// newtype over `Rev<slice::Iter>` (see `IntoIter` above for rationale).
#[cfg(creusot)]
mod iter_spec {
    use super::Iter;
    use creusot_std::prelude::*;
    use creusot_std::resolve::structural_resolve;
    use core::slice::Iter as SliceIter;
    use std::iter::Rev;

    pub trait IterExt<'a, T> {
        #[logic]
        fn inner(self) -> Rev<SliceIter<'a, T>>;
        #[logic]
        fn inner_mut(&mut self) -> &mut Rev<SliceIter<'a, T>>;
    }

    impl<'a, T> IterExt<'a, T> for Iter<'a, T> {
        #[logic(opaque)]
        fn inner(self) -> Rev<SliceIter<'a, T>> {
            dead
        }
        #[trusted]
        #[logic(opaque)]
        #[ensures((*self).inner() == *result && (^self).inner() == ^result)]
        fn inner_mut(&mut self) -> &mut Rev<SliceIter<'a, T>> {
            dead
        }
    }

    impl<'a, T> Resolve for Iter<'a, T> {
        #[logic(open, prophetic, inline)]
        fn resolve(self) -> bool {
            resolve(self.inner())
        }
        #[trusted]
        #[logic(prophetic)]
        #[requires(structural_resolve(self))]
        #[ensures(self.resolve())]
        fn resolve_coherence(self) {}
    }

    impl<'a, T> Invariant for Iter<'a, T> {
        #[logic(prophetic, open, inline)]
        fn invariant(self) -> bool {
            inv(self.inner())
        }
    }

    impl<'a, T> IteratorSpec for Iter<'a, T> {
        #[logic(open, prophetic)]
        fn completed(&mut self) -> bool {
            pearlite! { self.inner_mut().completed() }
        }
        #[logic(open, prophetic)]
        fn produces(self, visited: Seq<Self::Item>, o: Self) -> bool {
            pearlite! { self.inner().produces(visited, o.inner()) }
        }
        #[logic(law)]
        #[ensures(self.produces(Seq::empty(), self))]
        fn produces_refl(self) {}
        #[logic(law)]
        #[requires(a.produces(ab, b))]
        #[requires(b.produces(bc, c))]
        #[ensures(a.produces(ab.concat(bc), c))]
        fn produces_trans(a: Self, ab: Seq<Self::Item>, b: Self, bc: Seq<Self::Item>, c: Self) {}
    }
}

impl<T> IntoIterator for MichelsonList<T> {
    type IntoIter = IntoIter<T>;
    type Item = T;
    fn into_iter(self) -> Self::IntoIter {
        IntoIter(self.0.into_iter().rev())
    }
}

impl<'a, T> IntoIterator for &'a MichelsonList<T> {
    type IntoIter = Iter<'a, T>;
    type Item = &'a T;
    fn into_iter(self) -> Self::IntoIter {
        Iter(self.0.iter().rev())
    }
}

/// Construct a `MichelsonList<T>` from `Vec<T>`. O(n).
impl<T> From<Vec<T>> for MichelsonList<T> {
    fn from(mut value: Vec<T>) -> Self {
        value.reverse();
        MichelsonList(value)
    }
}

// MIR-UNIFY: list <-> Vec construction/extraction plumbing. The `.map().collect()`
// / `reverse()` iterator chains hit creusot iterator-spec limits (`IteratorSpec::
// produces` unresolved) -- a representational conversion wall, out of the verified
// interpret-value core. Trusted per-method (the `From`/`FromIterator` traits are
// foreign/untrusted, so the impl cannot be trusted wholesale). Inert under rustc.

/// Construct a `MichelsonList<Rc<T>>` from `Vec<T>`. O(n).
impl<T> From<Vec<T>> for MichelsonList<std::rc::Rc<T>> {
    #[cfg_attr(creusot, creusot_std::macros::trusted)]
    fn from(mut value: Vec<T>) -> Self {
        value.reverse();
        MichelsonList(value.into_iter().map(std::rc::Rc::new).collect())
    }
}

/// Extract a `Vec<T>` from `MichelsonList<T>`. O(n).
impl<T> From<MichelsonList<T>> for Vec<T> {
    #[cfg_attr(creusot, creusot_std::macros::trusted)]
    fn from(MichelsonList(mut vec): MichelsonList<T>) -> Self {
        vec.reverse();
        vec
    }
}

/// Construct a `MichelsonList<T>` from an iterator. O(n).
impl<T> FromIterator<T> for MichelsonList<T> {
    #[cfg_attr(creusot, creusot_std::macros::trusted)]
    fn from_iter<I: IntoIterator<Item = T>>(iter: I) -> Self {
        MichelsonList::from(Vec::from_iter(iter))
    }
}

/// Construct a `MichelsonList<Rc<T>>` from an iterator. O(n).
impl<T> FromIterator<T> for MichelsonList<std::rc::Rc<T>> {
    #[cfg_attr(creusot, creusot_std::macros::trusted)]
    fn from_iter<I: IntoIterator<Item = T>>(iter: I) -> Self {
        MichelsonList::from(Vec::from_iter(iter))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn cons() {
        let mut lst = MichelsonList::new();
        let expected = vec![1, 2, 3].into();
        lst.cons(3);
        lst.cons(2);
        lst.cons(1);
        assert_eq!(lst, expected);
    }

    #[test]
    fn len() {
        assert_eq!(MichelsonList::<i32>::from_iter(1..=42).len(), 42);
    }

    #[test]
    fn uncons() {
        let mut lst = MichelsonList::<i32>::from(vec![1, 2, 3]);
        assert_eq!(lst.uncons(), Some(1));
        assert_eq!(lst.uncons(), Some(2));
        assert_eq!(lst.uncons(), Some(3));
        assert_eq!(lst.uncons(), None);
    }

    #[test]
    fn into_iter() {
        let lst = MichelsonList::<i32>::from(vec![1, 2, 3]);
        assert_eq!(lst.into_iter().collect::<Vec<_>>(), vec![1, 2, 3]);
    }

    #[test]
    fn from_iter() {
        assert_eq!(
            MichelsonList::<i32>::from_iter(1..=3),
            MichelsonList::<i32>::from(vec![1, 2, 3])
        );
    }

    #[test]
    fn to_vec() {
        assert_eq!(
            Vec::from(MichelsonList::<i32>::from(vec![1, 2, 3])),
            vec![1, 2, 3]
        );
    }

    #[test]
    fn default() {
        assert_eq!(MichelsonList::default(), MichelsonList::<()>::new());
    }
}
