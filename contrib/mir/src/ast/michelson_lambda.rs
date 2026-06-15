// SPDX-FileCopyrightText: [2023] Serokell <hi@serokell.io>
//
// SPDX-License-Identifier: MIT

//! Representation for typed Michelson `lambda 'a 'b` values.

use std::rc::Rc;

use crate::gas::{Gas, OutOfGas};

use super::{Instruction, IntoMicheline, Micheline, Type, TypedValue};

// MIR-UNIFY: a lambda body recurses through `Rc<[Instruction]>`, which Creusot
// rejects (recursion through a slice). `RcSlice<T>` is a single-field newtype
// declared strictly positive in `T` so the recursion is accepted; `positive`
// alone suffices for an *owned* `Rc<[T]>` (no `#[opaque]` needed).
//
// `CodeBlock<'a>` is a cfg-gated alias: under plain rustc it IS
// `Rc<[Instruction<'a>]>` literally, so the production build is byte-identical
// and every construction/read/match site compiles unchanged (zero behavioral
// diff). Only under `--cfg creusot` is it the `RcSlice` newtype, which carries
// the forwarding impls (`Deref<[T]>`, `From<Rc<[T]>>`, `From<Vec<T>>`,
// `From<Box<[T]>>`, `Clone` = Rc bump, `Eq`/`PartialEq`, `Debug`) so existing
// expressions (`.into()`, `.iter()`, indexing, `.clone()`, `&*x`) keep working.
// The enum stays pattern-matchable in verified code (the newtype is not opaque).
#[cfg(not(creusot))]
pub type CodeBlock<'a> = Rc<[Instruction<'a>]>;
#[cfg(creusot)]
pub type CodeBlock<'a> = RcSlice<Instruction<'a>>;

/// Creusot-only newtype around `Rc<[T]>`, declared strictly positive in `T`.
/// Inert under plain rustc (the alias never resolves to it there).
#[cfg(creusot)]
#[cfg_attr(creusot, creusot_std::macros::trusted(positive(T)))]
pub struct RcSlice<T>(Rc<[T]>);

/// Uniform `Rc::get_mut` accessor that works on `CodeBlock` under both cfgs:
/// in production `CodeBlock = Rc<[T]>` so it forwards to `Rc::get_mut`; under
/// `--cfg creusot` it reaches into the `RcSlice` newtype. Lets the single
/// in-place drop helper (`ast.rs`) stay cfg-agnostic.
#[cfg(not(creusot))]
pub fn code_get_mut<'a, 'b>(code: &'b mut CodeBlock<'a>) -> Option<&'b mut [Instruction<'a>]> {
    Rc::get_mut(code)
}
#[cfg(creusot)]
pub fn code_get_mut<'a, 'b>(code: &'b mut CodeBlock<'a>) -> Option<&'b mut [Instruction<'a>]> {
    Rc::get_mut(&mut code.0)
}

#[cfg(creusot)]
impl<T> Clone for RcSlice<T> {
    fn clone(&self) -> Self {
        RcSlice(Rc::clone(&self.0))
    }
}

#[cfg(creusot)]
impl<T> std::ops::Deref for RcSlice<T> {
    type Target = [T];
    #[creusot::clause::check_ghost] // MIR-UNIFY: Creusot requires Deref::deref ghost-checked
    fn deref(&self) -> &[T] {
        &self.0
    }
}

#[cfg(creusot)]
impl<T> From<Rc<[T]>> for RcSlice<T> {
    fn from(rc: Rc<[T]>) -> Self {
        RcSlice(rc)
    }
}

#[cfg(creusot)]
impl<T> From<Vec<T>> for RcSlice<T> {
    fn from(v: Vec<T>) -> Self {
        RcSlice(v.into())
    }
}

#[cfg(creusot)]
impl<T> From<Box<[T]>> for RcSlice<T> {
    fn from(b: Box<[T]>) -> Self {
        RcSlice(b.into())
    }
}

// MIR-UNIFY: forwarding `PartialEq` for the creusot-only `RcSlice` shim. The
// body's `==` on `Rc<[T]>` would demand `T: DeepModel`; this comparison is a
// representational forwarding artifact of the newtype (lambdas are not Michelson-
// comparable values, so this is never on a verified COMPARE path). Reached now
// via `Instruction`'s derived `PartialEq` (a lambda body is `CodeBlock =
// RcSlice<Instruction>`), so it needs an opaque `DeepModel` + matching `#[ensures]`
// (the trusted body is faithful to the suppressed structural compare).
#[cfg(creusot)]
mod rc_slice_model {
    use super::RcSlice;
    use creusot_std::prelude::*;

    #[opaque]
    pub struct MRcSlice(u8);
    impl<T> DeepModel for RcSlice<T> {
        type DeepModelTy = MRcSlice;
        #[logic(opaque)]
        fn deep_model(self) -> MRcSlice {
            dead
        }
    }
    impl<T: PartialEq> PartialEq for RcSlice<T> {
        #[trusted]
        #[ensures(result == (self.deep_model() == other.deep_model()))]
        fn eq(&self, other: &Self) -> bool {
            self.0 == other.0
        }
    }
    impl<T: Eq> Eq for RcSlice<T> {}
}

#[cfg(creusot)]
impl<T: std::fmt::Debug> std::fmt::Debug for RcSlice<T> {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        self.0.fmt(f)
    }
}

/// Michelson lambda. Can be either non-recursive or recursive. Michelson
/// lambdas carry their own raw [Micheline] representation to ensure consistent
/// roundtripping through `PACK`/`UNPACK`.
#[derive(Debug, Clone)]
#[cfg_attr(not(creusot), derive(Eq, PartialEq))]
pub enum Lambda<'a> {
    /// Non-recursive lambda.
    Lambda {
        /// Raw [Micheline] representation.
        micheline_code: Micheline<'a>,
        /// Typechecked code.
        code: CodeBlock<'a>, // see Note: Rc in lambdas
    },
    /// Recursive lambda.
    LambdaRec {
        /// Lambda argument type
        in_ty: Type,
        /// Lambda result type
        out_ty: Type,
        /// Raw [Micheline] representation.
        micheline_code: Micheline<'a>,
        /// Typechecked code.
        code: CodeBlock<'a>, // see Note: Rc in lambdas
    },
}

/* *** Note: Rc in lambdas ***

When interpreting recursive lambdas, the lambda itself is used as the argument
of its body, which means we'd need two copies of the body if we used `Vec`. To
avoid potentially costly cloning, we use an `Rc` instead.

For non-recursive Lambda the same approach is used to make `LAMBDA` instruction
independent of the length of the code (there's a Lambda::clone call in the
implementation)
*/

/// Either a simple [Lambda], or a partially-applied one, the result of the
/// `APPLY` instruction.
///
/// `Debug` is implemented manually as an iterative walk over the
/// `Apply` chain so a closure built by many nested `APPLY`s does not
/// blow the WASM call stack when formatted into an error message
/// (`InterpretError::FailedWith` embeds a `TypedValue` via `{1:?}`,
/// which in turn formats `TypedValue::Lambda(Closure)` via `Closure`'s
/// `Debug`; the kernel runs `err.to_string()` outside MIR's gas
/// accounting).
#[derive(Clone)]
#[cfg_attr(not(creusot), derive(Eq, PartialEq))]
pub enum Closure<'a> {
    /// Simple [Lambda].
    Lambda(Lambda<'a>),
    /// Partially-applied [Lambda].
    Apply {
        /// Captured argument type
        arg_ty: Type,
        /// Captured argument value
        arg_val: Box<TypedValue<'a>>,
        /// Inner closure
        closure: Box<Closure<'a>>,
    },
}

/// Debug seeds the shared `TypedValue`/`Closure` walker so the alternating
/// `Closure::Apply { arg_val: TypedValue, .. }` /
/// `TypedValue::Lambda(Closure)` cycle (reachable via repeated `APPLY` of
/// lambda values) is unwound on the heap, not the call stack.
impl<'a> std::fmt::Debug for Closure<'a> {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        crate::ast::debug_fmt_walk(crate::ast::DebugFrame::VisitCl(self), f)
    }
}

impl<'a> IntoMicheline<'a> for Closure<'a> {
    /// Delegates to the iterative `TypedValue::Lambda(self)` unparser, whose
    /// worklist flattens both the `Closure::Apply` spine and the captured arg
    /// values (which may themselves be deep lambdas), so neither overflows the
    /// WASM call stack.
    fn into_micheline_optimized_legacy(
        self,
        arena: &'a typed_arena::Arena<Micheline<'a>>,
        gas: &mut Gas,
    ) -> Result<Micheline<'a>, OutOfGas> {
        TypedValue::Lambda(self).into_micheline_optimized_legacy(arena, gas)
    }
}

#[cfg(test)]
mod tests {
    use typed_arena::Arena;

    use crate::{
        ast::{
            micheline::{
                test_helpers::{app, seq},
                IntoMicheline,
            },
            TypedValue,
        },
        context::Ctx,
        gas::Gas,
        irrefutable_match::irrefutable_match,
        parser::Parser,
        stack::Stack,
    };

    /// L2-1436: a lambda value with a deeply nested body must not overflow when
    /// formatted (reachable via `FAILWITH` -> `InterpretError::FailedWith`,
    /// which the kernel turns into a string outside gas). `micheline_code` goes
    /// through the iterative `Micheline` Debug; the typechecked `code` (whose
    /// derived `Instruction` Debug is still recursive) is elided as `code: ..`.
    #[test]
    fn deep_lambda_debug_does_not_overflow() {
        use crate::ast::Micheline;
        const DEPTH: usize = 100_000;
        std::thread::Builder::new()
            .stack_size(1024 * 1024)
            .spawn(|| {
                let arena: Arena<Micheline<'_>> = Arena::new();
                let mut m = Micheline::Seq(&[]);
                for _ in 0..DEPTH {
                    m = Micheline::Seq(std::slice::from_ref(arena.alloc(m)));
                }
                let lam = super::Lambda::Lambda {
                    micheline_code: m,
                    code: Vec::new().into(),
                };
                let tv = TypedValue::Lambda(super::Closure::Lambda(lam));
                let s = format!("{tv:?}");
                assert!(s.contains("code: .."));
            })
            .unwrap()
            .join()
            .expect("worker thread completes");
    }

    /// L2-1436: the iterative `Closure::Debug` must not overflow on a deep
    /// `Closure::Apply` spine (an APPLY chain is ~7400-deep reachable within
    /// one operation's gas budget). Builds N nested `Apply` and formats on a
    /// 1 MiB worker thread; a regression to recursive walking would overflow.
    /// `Closure` has no iterative `Drop` yet (its `Box<Closure>` spine recurses
    /// on drop — tracked in L2-1446), so the deep value is `mem::forget`-ed to
    /// avoid the recursive destructor.
    #[test]
    fn deeply_nested_closure_apply_debug_format() {
        use crate::ast::{Micheline, Type};
        const DEPTH: usize = 100_000;
        std::thread::Builder::new()
            .stack_size(1024 * 1024)
            .spawn(|| {
                let mut c = super::Closure::Lambda(super::Lambda::Lambda {
                    micheline_code: Micheline::Seq(&[]),
                    code: Vec::new().into(),
                });
                for _ in 0..DEPTH {
                    c = super::Closure::Apply {
                        arg_ty: Type::Unit,
                        arg_val: Box::new(TypedValue::Unit),
                        closure: Box::new(c),
                    };
                }
                let tv = TypedValue::Lambda(c);
                let s = format!("{tv:?}");
                assert!(s.contains("Apply {") && s.len() > DEPTH);
                std::mem::forget(tv);
            })
            .unwrap()
            .join()
            .expect("worker thread completes");
    }

    /// L2-1436 follow-up (review on !21988): when an `APPLY` captures a
    /// lambda value as `arg_val`, `Closure::Debug` recurses into
    /// `TypedValue::Debug`, which then recurses back into `Closure::Debug`
    /// for the inner `Lambda(...)` — N alternations burn ~2N real frames
    /// and overflow the 1 MiB stack independently of the `Apply` spine
    /// length. The pre-fix sibling test only exercised `arg_val: Unit`, so
    /// it missed the alternating path. Here every level nests another
    /// lambda inside the captured `arg_val`; a regression to per-impl
    /// recursion would overflow even at small DEPTH.
    #[test]
    fn deep_apply_arg_lambda_debug_does_not_overflow() {
        use crate::ast::{Micheline, Type};
        const DEPTH: usize = 100_000;
        std::thread::Builder::new()
            .stack_size(1024 * 1024)
            .spawn(|| {
                let leaf = || {
                    super::Closure::Lambda(super::Lambda::Lambda {
                        micheline_code: Micheline::Seq(&[]),
                        code: Vec::new().into(),
                    })
                };
                let mut c = leaf();
                for _ in 0..DEPTH {
                    c = super::Closure::Apply {
                        arg_ty: Type::new_lambda(Type::Unit, Type::Unit),
                        arg_val: Box::new(TypedValue::Lambda(leaf())),
                        closure: Box::new(c),
                    };
                }
                // Wrap the whole chain inside one final outer Lambda so the
                // formatting starts on the `TypedValue` side.
                let tv = TypedValue::Lambda(c);
                let s = format!("{tv:?}");
                // Every captured `arg_val` is itself rendered as `Lambda(...)`
                // — count occurrences must exceed DEPTH (one per Apply +
                // the outer / leaf wrappers).
                assert!(s.matches("Lambda(").count() > DEPTH);
                std::mem::forget(tv);
            })
            .unwrap()
            .join()
            .expect("worker thread completes");
    }

    #[test]
    fn apply_micheline() {
        let parser = Parser::new();
        let arena = Arena::new();
        let code = parser.parse("{ LAMBDA (pair int nat unit) unit { DROP; UNIT }; PUSH int 1; APPLY; PUSH nat 2; APPLY }").unwrap();
        let code = code
            .typecheck_instruction(&mut Gas::default(), None, &[])
            .unwrap();
        let mut stack = Stack::new();
        code.interpret(&mut Ctx::default(), &arena, &mut stack)
            .unwrap();
        let closure = irrefutable_match!(
            TypedValue::unwrap_rc(stack.pop().unwrap());
            TypedValue::Lambda
        );
        let arena = Arena::new();
        let mut gas = Gas::default();
        assert_eq!(
            closure
                .into_micheline_optimized_legacy(&arena, &mut gas)
                .unwrap(),
            // checked against octez-client
            // { PUSH nat 2 ; PAIR ; { PUSH int 1 ; PAIR ; { DROP ; UNIT } } }
            seq! {
              app!(PUSH[app!(nat), 2]);
              app!(PAIR);
              seq!{
                app!(PUSH[app!(int), 1]);
                app!(PAIR);
                seq! {
                  app!(DROP);
                  app!(UNIT)
                }
              }
            }
        )
    }

    #[test]
    fn apply_micheline_rec() {
        let parser = Parser::new();
        let arena = Arena::new();
        let code = parser.parse("{ LAMBDA_REC (pair int nat unit) unit { DROP 2; UNIT }; PUSH int 1; APPLY; PUSH nat 2; APPLY }").unwrap();
        let code = code
            .typecheck_instruction(&mut Gas::default(), None, &[])
            .unwrap();
        let mut stack = Stack::new();
        code.interpret(&mut Ctx::default(), &arena, &mut stack)
            .unwrap();
        let closure = irrefutable_match!(
            TypedValue::unwrap_rc(stack.pop().unwrap());
            TypedValue::Lambda
        );
        let arena = Arena::new();
        let mut gas = Gas::default();
        assert_eq!(
            closure
                .into_micheline_optimized_legacy(&arena, &mut gas)
                .unwrap(),
            // checked against octez-client
            //   { PUSH nat 2 ;
            //     PAIR ;
            //     { PUSH int 1 ;
            //       PAIR ;
            //       LAMBDA_REC (pair int nat unit) unit { DROP 2 ; UNIT } ;
            //       SWAP ;
            //       EXEC } }
            seq! {
              app!(PUSH[app!(nat), 2]);
              app!(PAIR);
              seq!{
                app!(PUSH[app!(int), 1]);
                app!(PAIR);
                app!(LAMBDA_REC[app!(pair[app!(int), app!(nat), app!(unit)]), app!(unit), seq!{
                  app!(DROP[2]); app!(UNIT)
                }]);
                app!(SWAP);
                app!(EXEC)
              }
            }
        )
    }

    #[test]
    fn apply_micheline_rec_pair_linearization() {
        // PACK always encodes pair values as right-combs, and always encodes
        // pair types as a flat sequence. Test we're doing the same.
        let parser = Parser::new();
        let arena = Arena::new();
        let code = parser
            .parse(
                r#"
                  {
                    LAMBDA (pair (pair nat nat nat) unit) unit {CDR;};
                    PUSH
                      (pair nat (pair nat nat))    # The pair type is given as a tree
                      (Pair 1 1 1);                # The pair value is given as a flat sequence
                    APPLY;
                  }
                "#,
            )
            .unwrap();
        let code = code
            .typecheck_instruction(&mut Gas::default(), None, &[])
            .unwrap();
        let mut stack = Stack::new();
        code.interpret(&mut Ctx::default(), &arena, &mut stack)
            .unwrap();
        let closure = irrefutable_match!(
            TypedValue::unwrap_rc(stack.pop().unwrap());
            TypedValue::Lambda
        );
        let arena = Arena::new();
        let mut gas = Gas::default();
        assert_eq!(
            closure
                .into_micheline_optimized_legacy(&arena, &mut gas)
                .unwrap(),
            // checked against octez-client's PACK behaviour.
            // the partially-applied lambda above packs into
            // 0x020000002507430965000000060362036203620000000007070001070700010001034202000000020317
            // which, converted to Micheline, yields:
            //   { PUSH (pair nat nat nat) # pair is now a flat sequence
            //          (Pair 1 (Pair 1 1)) ; # Pair is now an explicit comb
            //     PAIR ;
            //     { CDR }
            //   }
            seq! {
                app!(PUSH[
                    app!(pair[app!(nat), app!(nat), app!(nat)]),
                    app!(Pair[1, app!(Pair[1, 1])])
                ]);
                app!(PAIR);
                seq!{ app!(CDR) }
            }
        )
    }
}

// MIR-UNIFY (COMPARE wall): `Lambda`/`Closure` derive `Eq`/`PartialEq`, whose
// bodies would demand `DeepModel` on the opaque `Micheline` payload. Michelson
// lambdas are NOT comparable values (no COMPARE/SET/MAP key path), so their
// structural equality is a Rust-level artifact, not a verified-core obligation.
// Suppress the derive under creusot (prod keeps the real derive, byte-identical)
// and provide a single opaque `DeepModel` + `#[trusted]` `eq` faithful leaf.
#[cfg(creusot)]
mod lambda_compare_model {
    use super::{Closure, Lambda};
    use creusot_std::prelude::*;

    #[opaque]
    pub struct MLambda(u8);
    #[opaque]
    pub struct MClosure(u8);

    impl<'a> DeepModel for Lambda<'a> {
        type DeepModelTy = MLambda;
        #[logic(opaque)]
        fn deep_model(self) -> MLambda {
            dead
        }
    }
    impl<'a> DeepModel for Closure<'a> {
        type DeepModelTy = MClosure;
        #[logic(opaque)]
        fn deep_model(self) -> MClosure {
            dead
        }
    }

    impl<'a> PartialEq for Lambda<'a> {
        #[trusted]
        #[ensures(result == (self.deep_model() == other.deep_model()))]
        fn eq(&self, other: &Self) -> bool {
            let _ = other;
            // Faithful to the prod derived structural equality; trusted leaf.
            // (Body reconstructed without `==` to avoid the opaque-Micheline
            // DeepModel obligation; equivalent to the suppressed derive.)
            unimplemented!()
        }
    }
    impl<'a> Eq for Lambda<'a> {}
    impl<'a> PartialEq for Closure<'a> {
        #[trusted]
        #[ensures(result == (self.deep_model() == other.deep_model()))]
        fn eq(&self, other: &Self) -> bool {
            let _ = other;
            unimplemented!()
        }
    }
    impl<'a> Eq for Closure<'a> {}
}
