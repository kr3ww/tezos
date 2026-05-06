// SPDX-License-Identifier: MIT

//! OCaml bindings for MIR's interpreter, exposed via `ocaml-rs`.
//!
//! Each Rust type surfaced to OCaml is a `Pointer<_>`-friendly custom block,
//! in the same style as `src/rust_deps/rust_tezos_context`.
//!
//! # Lifetime strategy: leak to `'static`
//!
//! MIR's `Parser<'a>` is *invariant* in `'a` (it contains `Arena<Micheline<'a>>`,
//! and `typed_arena::Arena<T>` is invariant in `T`). That invariance rules out
//! the usual `self_cell` / `ouroboros` patterns, which rely on shrinking a
//! stored `'static` down to a self-borrow lifetime. Without reworking MIR's
//! public types, the only workable approach is to leak every parser, source
//! string, and interpretation arena to `'static`, so every exposed type
//! carries the single concrete lifetime `'static` and `interpret_one`'s
//! generic `'a` trivially unifies.
//!
//! The cost is memory growth proportional to parsed Michelson and stacks
//! created. Fine for short-lived or test processes; for long-lived OCaml apps
//! this needs a follow-up (either `unsafe` self-referential storage, or
//! making MIR's `Parser` covariant).

#![allow(missing_docs)]

use ocaml::Pointer;
use typed_arena::Arena;

use std::rc::Rc;

use crate::ast::{Instruction, Micheline};
use crate::context::Ctx;
use crate::gas::Gas;
use crate::parser::Parser;
use crate::stack::{FailingTypeStack, IStack, Stack, TypeStack};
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

/// A runtime stack together with the leaked arena the interpreter uses to
/// allocate new Micheline nodes (e.g. for `DIP`-style continuations).
/// Also tracks a parallel `TypeStack` so that `mir_parse_instruction` can
/// resolve overloaded instructions against the current stack types.
#[ocaml::sig]
pub struct StackHandle {
    arena: &'static Arena<Micheline<'static>>,
    stack: IStack<'static>,
    types: TypeStack,
}
ocaml::custom!(StackHandle);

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

/// Reset the gas counter of an existing context to its default value.
/// Used by benchmarks to give every sample a fresh gas budget without
/// allocating a new context on every iteration.
#[ocaml::func]
#[ocaml::sig("ctx_handle -> unit")]
pub fn mir_ctx_reset_gas(mut ctx: Pointer<CtxHandle>) {
    ctx.as_mut().0.gas = Gas::default();
}

#[ocaml::func]
#[ocaml::sig("unit -> stack_handle")]
pub fn mir_stack_empty() -> Pointer<StackHandle> {
    let arena: &'static Arena<Micheline<'static>> = Box::leak(Box::new(Arena::new()));
    Pointer::alloc_custom(StackHandle {
        arena,
        stack: Stack::new(),
        types: Stack::new(),
    })
}

/// Create a deep copy of a stack handle. The clone gets its own arena and
/// independent copies of all values and types, so mutating one stack does
/// not affect the other.
#[ocaml::func]
#[ocaml::sig("stack_handle -> stack_handle")]
pub fn mir_stack_clone(src: Pointer<StackHandle>) -> Pointer<StackHandle> {
    let src = src.as_ref();
    let arena: &'static Arena<Micheline<'static>> = Box::leak(Box::new(Arena::new()));
    Pointer::alloc_custom(StackHandle {
        arena,
        stack: src.stack.clone(),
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
    let arena: &'static Arena<Micheline<'static>> = stack.as_ref().arena;

    let type_micheline =
        Micheline::decode_raw(arena, type_bytes).map_err(|e| e.to_string())?;
    let value_micheline =
        Micheline::decode_raw(arena, value_bytes).map_err(|e| e.to_string())?;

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
    instr
        .as_ref()
        .0
        .interpret(&mut ctx.as_mut().0, stack.arena, &mut stack.stack)
        .map_err(|e| e.to_string())
}
