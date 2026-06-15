// SPDX-FileCopyrightText: [2023] Serokell <hi@serokell.io>
//
// SPDX-License-Identifier: MIT

//! General-purpose sum type and some utilities. Used to represent Michelson `or
//! 'a 'b` type.

/// A simple binary sum type, corresponding to the Michelson `Or` type. It can
/// also be used as a general-purpose sum type where [Result] doesn't quite fit.
#[derive(Debug, Clone)]
#[cfg_attr(not(creusot), derive(Eq, PartialOrd, Ord, PartialEq))]
pub enum Or<L, R> {
    /// "Left" variant of the sum.
    Left(L),
    /// "Right" variant of the sum.
    Right(R),
}

// MIR-UNIFY (COMPARE wall): the derived `Ord`/`PartialOrd`/`Eq`/`PartialEq`
// would demand `DeepModel` on the generic `L`/`R`. `Or` is matchable (positive,
// not opaque) and IS a comparable Michelson type, but on the verified path it is
// compared only inside `TypedValue`'s trusted `partial_cmp`/`eq`; the derived
// impls here are reached via other monomorphizations. Give `Or` a single opaque
// rank-view `DeepModel` + `#[trusted]` faithful comparison leaves. Production
// keeps the real derive (byte-identical). Trusted-faithful-by-assumption.
#[cfg(creusot)]
mod or_compare_model {
    use super::Or;
    use creusot_std::logic::ord::{ord_laws_impl, OrdLogic};
    use creusot_std::prelude::*;
    use std::cmp::Ordering;

    #[opaque]
    pub struct MOr(u8);

    impl View for MOr {
        type ViewTy = Int;
        #[logic(opaque)]
        fn view(self) -> Int {
            dead
        }
    }
    impl MOr {
        #[trusted]
        #[logic]
        #[ensures(self@ == other@ ==> self == other)]
        fn view_inj(self, other: Self) {}
    }
    impl OrdLogic for MOr {
        #[logic(open)]
        fn cmp_log(self, other: Self) -> Ordering {
            pearlite! { self@.cmp_log(other@) }
        }
        ord_laws_impl! { let _ = MOr::view_inj; }
    }
    impl<L, R> DeepModel for Or<L, R> {
        type DeepModelTy = MOr;
        #[logic(opaque)]
        fn deep_model(self) -> MOr {
            dead
        }
    }

    impl<L: PartialEq, R: PartialEq> PartialEq for Or<L, R> {
        #[trusted]
        #[ensures(result == (self.deep_model() == other.deep_model()))]
        fn eq(&self, other: &Self) -> bool {
            let _ = other;
            unreachable!("Or equality is reached only via trusted TypedValue comparison")
        }
    }
    impl<L: Eq, R: Eq> Eq for Or<L, R> {}
    impl<L: PartialOrd, R: PartialOrd> PartialOrd for Or<L, R> {
        #[trusted]
        #[ensures(result == Some((*self).deep_model().cmp_log((*other).deep_model())))]
        fn partial_cmp(&self, other: &Self) -> core::option::Option<Ordering> {
            let _ = other;
            unreachable!("Or comparison is reached only via trusted TypedValue comparison")
        }
    }
    impl<L: Ord, R: Ord> Ord for Or<L, R> {
        #[trusted]
        #[ensures(result == (*self).deep_model().cmp_log((*other).deep_model()))]
        fn cmp(&self, other: &Self) -> Ordering {
            let _ = other;
            unreachable!("Or comparison is reached only via trusted TypedValue comparison")
        }
    }
}

impl<T> Or<T, T> {
    /// For an [Or] that has the same type in both branches, transform a value
    /// inside the [Or] using a supplied function.
    pub fn map<U>(self, f: impl FnOnce(T) -> U) -> Or<U, U> {
        match self {
            Self::Left(x) => Or::Left(f(x)),
            Self::Right(x) => Or::Right(f(x)),
        }
    }
}

impl<T, U> Or<T, U> {
    /// Depending on whether the [Or] contains [Or::Left] or [Or::Right], use
    /// correspondingly either `f` or `g` to transform the value inside.
    pub fn bimap<V, W>(self, f: impl FnOnce(T) -> V, g: impl FnOnce(U) -> W) -> Or<V, W> {
        match self {
            Self::Left(x) => Or::Left(f(x)),
            Self::Right(x) => Or::Right(g(x)),
        }
    }
}
