/******************************************************************************/
/*                                                                            */
/* SPDX-License-Identifier: MIT                                               */
/* Copyright (c) [2023] Serokell <hi@serokell.io>                             */
/*                                                                            */
/******************************************************************************/

//! Only parse the script once, save a few cycles on subsequent runs.

use mir::ast::*;
use mir::context::Ctx;
use mir::parser::Parser;
use std::sync::OnceLock;

/// A simple contract that peformas arithmetic operations on an integer storage.
static SCRIPT: &str = r#" parameter (or (or (or (or (int %decrement) (int %increment)) (unit %reset)) (int %set)) (unit %double)) ;
        storage int;
        code {
            DUP ;
            CDR ;
            SWAP ;
            CAR ;
            IF_LEFT {
                IF_LEFT {
                    IF_LEFT
                    {
                        IF_LEFT
                            { SWAP ; SUB }
                            { ADD }
                    }
                    {
                        DROP 2; PUSH int 0
                    }
                }
                { SWAP ; DROP }
            }
            { DROP ; DUP ; ADD};
            NIL operation ;
            PAIR
        }"#;

static CONTRACT: OnceLock<Micheline<'static>> = OnceLock::new();

/// Lazily parse the contract into [Micheline]. This unavoidably leaks a
/// [Parser] on initialization, but since it's supposed to be static, that
/// [Parser] would have to live for the duration of the program anyway, and it
/// only happens once, so memory-wise this shouldn't make a difference.
fn contract() -> &'static Micheline<'static> {
    CONTRACT.get_or_init(|| {
        let parser = Box::leak(Box::new(Parser::new()));
        parser.parse_top_level(SCRIPT).unwrap()
    })
}

/// We pass storage as a parameter, generally it would be stored somewhere.
fn run_contract(parameter: &str, storage: Micheline, entrypoint: Entrypoint) {
    let wrapped_parameter;
    let parser = Parser::new();
    let contract_micheline = contract();
    let mut ctx = Ctx::default();
    let contract_typechecked = contract_micheline.typecheck_script(&mut ctx).unwrap();
    wrapped_parameter = contract_typechecked
        .wrap_input(parameter, &entrypoint)
        .unwrap();

    let parsed_parameter = parser.parse(&wrapped_parameter).unwrap();

    let (_, new_storage) = contract_typechecked
        .interpret(&mut ctx, &parser.arena, parsed_parameter, storage)
        .unwrap();
    let TypedValue::Int(storage_int) = &new_storage else {
        unreachable!()
    };
    println!("{storage_int}");
}

fn main() {
    run_contract("30", 20.into(), Entrypoint::try_from("increment").unwrap()); // prints "50", takes notably longer then subsequent runs.
    run_contract("100", 80.into(), Entrypoint::try_from("decrement").unwrap()); // prints "-20"
    run_contract("7", 123.into(), Entrypoint::try_from("set").unwrap()); // prints "7"
    run_contract("Unit", 9.into(), Entrypoint::try_from("double").unwrap()); // prints "18"
    run_contract("Unit", 27.into(), Entrypoint::try_from("reset").unwrap()); // prints "0"
}
