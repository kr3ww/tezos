// SPDX-License-Identifier: MIT

//! OCaml bindings for MIR's interpreter, exposed via `ocaml-rs`.
//!
//! Each Rust type surfaced to OCaml is a `Pointer<_>`-friendly custom block,
//! in the same style as `src/rust_deps/rust_tezos_context`.
//!
//! # Lifetime strategy: leak parsers, refcount arenas
//!
//! MIR's `Parser<'a>` is *invariant* in `'a` (it contains `Arena<Micheline<'a>>`,
//! and `typed_arena::Arena<T>` is invariant in `T`). That invariance rules out
//! the usual `self_cell` / `ouroboros` patterns, which rely on shrinking a
//! stored `'static` down to a self-borrow lifetime.
//!
//! The interpretation arena attached to a `StackHandle` is the hot allocation
//! site: every `mir_stack_clone` call would allocate one, and benchmarks clone
//! the stack on every measurement iteration (millions of times). We therefore
//! own that arena via `Rc<Arena<Micheline<'static>>>` and share it across
//! clones: the clone gets its own `IStack` / `TypeStack` (so push/pop don't
//! alias) while reusing the source's arena. The `'static` lifetime claimed on
//! arena references is a lie repaired by `unsafe` lifetime extension at each
//! use site; the `Rc` ensures the arena outlives any reference handed out
//! during the current OCaml->Rust call (the OCaml GC cannot run during it).
//!
//! Parsers are still leaked to `'static` (one per `mir_parser_new`, infrequent
//! and bounded). Source strings handed to `mir_stack_push_value` and
//! `mir_parse_instruction` are also still leaked; fixing those would require
//! storing them in the resulting handles to keep them alive, which is left for
//! a follow-up.

#![allow(missing_docs)]

use ocaml::Pointer;
use typed_arena::Arena;

use std::rc::Rc;

use crate::ast::{Instruction, Micheline, TypedValue};
use crate::context::Ctx;
use crate::gas::Gas;
use crate::parser::Parser;
use crate::stack::{FailingTypeStack, IStack, Stack, TopIsFirst, TypeStack};
use crate::typechecker::{self, parse_ty, typecheck_value};

// ---------------------------------------------------------------------------
// Custom blocks exposed to OCaml
// ---------------------------------------------------------------------------

/// A leaked `Parser<'static>`. Cheap to clone (it's just a reference).
#[ocaml::sig]
pub struct ParserHandle(&'static Parser<'static>);
ocaml::custom!(ParserHandle);

/// A default-constructed execution context.
#[ocaml::sig]
pub struct CtxHandle(Ctx<'static>);
ocaml::custom!(CtxHandle);

/// A typechecked instruction. The arena it borrows from lives inside a leaked
/// `Parser`, so the `'static` claim is upheld.
#[ocaml::sig]
pub struct InstructionHandle(Instruction<'static>);
ocaml::custom!(InstructionHandle);

/// A runtime stack together with the arena the interpreter uses to allocate
/// new Micheline nodes (e.g. for `DIP`-style continuations). Also tracks a
/// parallel `TypeStack` so that `mir_parse_instruction` can resolve
/// overloaded instructions against the current stack types.
///
/// The arena is heap-owned via `Rc` so that it is freed when no live handle
/// references it (in particular, when OCaml's GC finalizes the custom block).
/// `mir_stack_clone` shares the arena with the source rather than allocating
/// a fresh one, which keeps cloning O(1) and avoids the per-clone leak that
/// previously OOM-killed benchmark runs.
#[ocaml::sig]
pub struct StackHandle {
    arena: Rc<Arena<Micheline<'static>>>,
    stack: IStack<'static>,
    types: TypeStack,
}
ocaml::custom!(StackHandle);

impl StackHandle {
    /// Borrow the arena with a lifetime extended to `'static`. The MIR
    /// `interpret` / `Micheline::decode_raw` APIs require an `&'a Arena<...>`
    /// matching the surrounding `'a`, which is fixed at `'static` for every
    /// type crossing the OCaml boundary.
    ///
    /// SAFETY: the returned reference must not be used after `self` is
    /// dropped. In practice this is upheld because every caller is a single
    /// `#[ocaml::func]` invocation: the `Pointer<StackHandle>` argument keeps
    /// `self` alive for the duration of the call (the OCaml GC cannot run
    /// during it), and the reference is not stored anywhere outliving the
    /// call.
    unsafe fn arena_static(&self) -> &'static Arena<Micheline<'static>> {
        std::mem::transmute::<&Arena<_>, &'static Arena<_>>(&*self.arena)
    }
}

// ---------------------------------------------------------------------------
// Constructors
// ---------------------------------------------------------------------------

#[ocaml::func]
#[ocaml::sig("unit -> parser_handle")]
pub fn mir_parser_new() -> Pointer<ParserHandle> {
    let parser: &'static Parser<'static> = Box::leak(Box::new(Parser::new()));
    Pointer::alloc_custom(ParserHandle(parser))
}

#[ocaml::func]
#[ocaml::sig("unit -> ctx_handle")]
pub fn mir_ctx_default() -> Pointer<CtxHandle> {
    Pointer::alloc_custom(CtxHandle(Ctx::default()))
}

/// Reset an existing context in place to its default state. Used by
/// benchmark loops that reuse a single context across many measurement
/// iterations: without this, the per-call gas charges accumulate and the
/// context eventually returns [`OutOfGas`].
#[ocaml::func]
#[ocaml::sig("ctx_handle -> unit")]
pub fn mir_ctx_reset(mut ctx: Pointer<CtxHandle>) {
    ctx.as_mut().0 = Ctx::default();
}

#[ocaml::func]
#[ocaml::sig("unit -> stack_handle")]
pub fn mir_stack_empty() -> Pointer<StackHandle> {
    Pointer::alloc_custom(StackHandle {
        arena: Rc::new(Arena::new()),
        stack: Stack::new(),
        types: Stack::new(),
    })
}

/// Create a clone of a stack handle. The clone gets its own `IStack` and
/// `TypeStack` (so push/pop on one does not affect the other) but shares the
/// source's arena via `Rc`. Sharing is safe because `typed_arena::Arena`
/// allocates through shared references (it uses interior mutability) and
/// existing references into the arena keep pointing at stable addresses as
/// new entries are added.
#[ocaml::func]
#[ocaml::sig("stack_handle -> stack_handle")]
pub fn mir_stack_clone(src: Pointer<StackHandle>) -> Pointer<StackHandle> {
    let src = src.as_ref();
    Pointer::alloc_custom(StackHandle {
        arena: Rc::clone(&src.arena),
        stack: src.stack.clone(),
        types: src.types.clone(),
    })
}

/// Like [`mir_stack_clone`], but each top-level `Rc<TypedValue>` in the
/// returned stack has refcount = 1: the inner `TypedValue` is deep-cloned.
/// Children that are themselves `Rc<Self>` (e.g. set/map keys, pair fields)
/// stay shared via [`Rc::clone`] — only the wrapper that the interpreter
/// `Rc::make_mut`s on is unshared.
///
/// Used by benchmarks to amortise stack setup across amplification
/// iterations without triggering a copy-on-write deep-clone of containers
/// (Set/Map/BigMap) inside the timed region: production code paths
/// typically own their stack values, so the make_mut should be a no-op.
#[ocaml::func]
#[ocaml::sig("stack_handle -> stack_handle")]
pub fn mir_stack_clone_unique(src: Pointer<StackHandle>) -> Pointer<StackHandle> {
    let src = src.as_ref();
    let new_stack: Stack<Rc<TypedValue<'static>>> = TopIsFirst::from_iter(
        src.stack.iter().map(|v| Rc::new((**v).clone())),
    )
    .0;
    Pointer::alloc_custom(StackHandle {
        arena: Rc::clone(&src.arena),
        stack: new_stack,
        types: src.types.clone(),
    })
}

/// Push a single typed value onto a stack handle. The caller supplies the
/// Michelson type and value as human-readable text (e.g. `"int"` / `"42"`).
/// The function parses both, typechecks the value, and pushes the result.
#[ocaml::func]
#[ocaml::sig("stack_handle -> parser_handle -> string -> string -> (unit, string) result")]
pub fn mir_stack_push_value(
    mut stack: Pointer<StackHandle>,
    parser: Pointer<ParserHandle>,
    type_str: String,
    value_str: String,
) -> Result<(), String> {
    let parser: &'static Parser<'static> = parser.as_ref().0;
    let type_str: &'static str = Box::leak(type_str.into_boxed_str());
    let value_str: &'static str = Box::leak(value_str.into_boxed_str());

    let type_micheline = parser.parse(type_str).map_err(|e| e.to_string())?;
    let value_micheline = parser.parse(value_str).map_err(|e| e.to_string())?;

    let mut gas = Gas::default();
    let ty = parse_ty(&mut gas, &type_micheline).map_err(|e| e.to_string())?;

    let mut ctx = Ctx::default();
    let typed_value =
        typecheck_value(&value_micheline, &mut ctx, &ty).map_err(|e| e.to_string())?;

    let stack = stack.as_mut();
    stack.stack.push(Rc::new(typed_value));
    stack.types.push(ty);
    Ok(())
}

/// Push a single typed value onto a stack handle, taking the Michelson type
/// and value as canonical Micheline binary (matching OCaml's
/// `Script.expr_encoding`). Avoids the text round-trip through the parser.
#[ocaml::func]
#[ocaml::sig("stack_handle -> bytes -> bytes -> (unit, string) result")]
pub fn mir_stack_push_value_bin(
    mut stack: Pointer<StackHandle>,
    type_bytes: &[u8],
    value_bytes: &[u8],
) -> Result<(), String> {
    // SAFETY: see `StackHandle::arena_static`.
    let arena: &'static Arena<Micheline<'static>> = unsafe { stack.as_ref().arena_static() };

    let mut gas = Gas::default();
    let type_micheline = Micheline::decode_raw(arena, type_bytes, &mut gas)
        .map_err(|e| e.to_string())?
        .map_err(|e| e.to_string())?;
    let value_micheline = Micheline::decode_raw(arena, value_bytes, &mut gas)
        .map_err(|e| e.to_string())?
        .map_err(|e| e.to_string())?;

    let ty = parse_ty(&mut gas, &type_micheline).map_err(|e| e.to_string())?;

    let mut ctx = Ctx::default();
    let typed_value =
        typecheck_value(&value_micheline, &mut ctx, &ty).map_err(|e| e.to_string())?;

    let stack = stack.as_mut();
    stack.stack.push(Rc::new(typed_value));
    stack.types.push(ty);
    Ok(())
}

// ---------------------------------------------------------------------------
// Parsing & typechecking
// ---------------------------------------------------------------------------

#[ocaml::func]
#[ocaml::sig("parser_handle -> stack_handle -> string -> (instruction_handle, string) result")]
pub fn mir_parse_instruction(
    parser: Pointer<ParserHandle>,
    stack: Pointer<StackHandle>,
    source: String,
) -> Result<Pointer<InstructionHandle>, String> {
    let parser: &'static Parser<'static> = parser.as_ref().0;
    let source: &'static str = Box::leak(source.into_boxed_str());
    let micheline: Micheline<'static> = parser.parse(source).map_err(|e| e.to_string())?;
    let mut gas = Gas::default();
    let mut opt_stack = FailingTypeStack::Ok(stack.as_ref().types.clone());
    let instr: Instruction<'static> =
        typechecker::typecheck_instruction(&micheline, &mut gas, None, &mut opt_stack, false)
            .map_err(|e| e.to_string())?;
    Ok(Pointer::alloc_custom(InstructionHandle(instr)))
}

// ---------------------------------------------------------------------------
// Interpretation
// ---------------------------------------------------------------------------

#[ocaml::func]
#[ocaml::sig("ctx_handle -> instruction_handle -> stack_handle -> (unit, string) result")]
pub fn mir_interpret_one(
    mut ctx: Pointer<CtxHandle>,
    instr: Pointer<InstructionHandle>,
    mut stack: Pointer<StackHandle>,
) -> Result<(), String> {
    let stack = stack.as_mut();
    // SAFETY: see `StackHandle::arena_static`.
    let arena: &'static Arena<Micheline<'static>> = unsafe { stack.arena_static() };
    instr
        .as_ref()
        .0
        .interpret(&mut ctx.as_mut().0, arena, &mut stack.stack)
        .map_err(|e| e.to_string())
}
