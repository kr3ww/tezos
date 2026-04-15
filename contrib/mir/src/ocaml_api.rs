// SPDX-FileCopyrightText: 2025 Nomadic Labs <contact@nomadic-labs.com>
//
// SPDX-License-Identifier: MIT

//! OCaml FFI bindings for the MIR interpreter, exposed via ocaml-rs.
//!
//! These functions are intended to be called from OCaml (e.g. from snoop
//! benchmarks) to benchmark the Rust Michelson interpreter.
//!
//! The API is split into two phases:
//!
//! 1. [`mir_prepare_script`] parses and typechecks a Michelson script, returning
//!    an opaque handle. This is done once, outside the benchmark loop.
//!
//! 2. [`mir_run_interpret`] runs only the interpreter on a prepared script.
//!    This is the function that gets timed by snoop.

use ocaml::Pointer;

use crate::ast::michelson_address::Entrypoint;
use crate::ast::ContractScript;
use crate::context::Ctx;
use crate::gas::Gas;
use crate::parser::Parser;

/// Opaque handle holding a pre-parsed, pre-typechecked Michelson script.
///
/// Internally leaks memory (parser, source strings) so that arena-allocated
/// data lives for `'static`. This is acceptable for benchmarking.
#[ocaml::sig]
pub struct PreparedScript {
    contract: ContractScript<'static>,
    parser: &'static Parser<'static>,
    param_src: &'static str,
    storage_src: &'static str,
}

ocaml::custom!(PreparedScript);

/// Parse and typecheck a Michelson script, returning an opaque handle.
///
/// The [milligas] parameter controls the gas limit for typechecking.
/// This function is meant to be called once before the benchmark loop.
///
/// Panics on parse or typecheck errors (the caller is expected to provide
/// valid scripts).
#[ocaml::func]
#[ocaml::sig("string -> string -> string -> int -> prepared_script")]
pub fn mir_prepare_script(
    script: String,
    parameter: String,
    storage: String,
    milligas: ocaml::Int,
) -> Pointer<PreparedScript> {
    // Leak the source strings so they live for 'static.
    let script_src: &'static str = Box::leak(script.into_boxed_str());
    let param_src: &'static str = Box::leak(parameter.into_boxed_str());
    let storage_src: &'static str = Box::leak(storage.into_boxed_str());

    // Leak the parser so the arena (and everything allocated in it) lives
    // for 'static.
    let parser: &'static Parser<'static> = Box::leak(Box::new(Parser::new()));

    let parsed_script = parser
        .parse_top_level(script_src)
        .expect("mir_prepare_script: failed to parse script");

    let mich_script = parsed_script
        .split_script()
        .expect("mir_prepare_script: failed to split script");

    let mut gas = Gas::new(milligas as u32);
    let contract = mich_script
        .typecheck_script(&mut gas, false, false)
        .expect("mir_prepare_script: failed to typecheck script");

    let prepared = PreparedScript {
        contract,
        parser,
        param_src,
        storage_src,
    };

    Pointer::alloc_custom(prepared)
}

/// Run the interpreter on a previously prepared script.
///
/// Only the interpret phase is executed (parameter wrapping, storage
/// typechecking, and instruction interpretation). Parsing and script
/// typechecking are skipped — they were done in [`mir_prepare_script`].
///
/// The [milligas] parameter controls the gas limit for interpretation.
/// This is the function that should be timed by snoop.
#[ocaml::func]
#[ocaml::sig("prepared_script -> int -> string")]
pub fn mir_run_interpret(prepared: &PreparedScript, milligas: ocaml::Int) -> String {
    match run_interpret_inner(prepared, milligas as u32) {
        Ok(result) => result,
        Err(e) => format!("error: {e}"),
    }
}

fn run_interpret_inner(prepared: &PreparedScript, milligas: u32) -> Result<String, String> {
    // Parse parameter and storage values. These are typically tiny (e.g.
    // "Unit", "0"), so the cost is negligible.
    let parsed_param = prepared
        .parser
        .parse(prepared.param_src)
        .map_err(|e| format!("parameter parse error: {e}"))?;
    let parsed_storage = prepared
        .parser
        .parse(prepared.storage_src)
        .map_err(|e| format!("storage parse error: {e}"))?;

    let mut ctx = Ctx::default();
    ctx.gas = Gas::new(milligas);
    let entrypoint = Entrypoint::default();

    let (_ops, result_storage) = prepared
        .contract
        .interpret(
            &mut ctx,
            &prepared.parser.arena,
            parsed_param,
            &entrypoint,
            &parsed_storage,
        )
        .map_err(|e| format!("interpret error: {e}"))?;

    Ok(format!("{result_storage:?}"))
}
