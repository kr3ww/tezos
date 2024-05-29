// SPDX-FileCopyrightText: 2023 Nomadic Labs <contact@nomadic-labs.com>
// SPDX-License-Identifier: MIT

use crate::{handler::EvmHandler, precompiles::PrecompileOutcome, EthereumError};
use evm::{Context, CreateScheme, ExitReason, ExitSucceed, Transfer};
use host::runtime::Runtime;
use mir::ast::*;
use mir::context::Ctx;
use mir::parser::Parser;
use primitive_types::H160;
use std::borrow::Cow;
use tezos_evm_logging::log;
use tezos_evm_logging::Level::Debug;
use typed_arena::Arena;

pub fn mir_precompile<Host: Runtime>(
    handler: &mut EvmHandler<Host>,
    input: &[u8],
    _context: &Context,
    _is_static: bool,
    _transfer: Option<Transfer>,
) -> Result<PrecompileOutcome, EthereumError> {
    let mut offset = 0;

    // The input contains information about the the entrypoint, the parameter,
    // the code and the storage used to execute the contract.
    // Each of these fields is prefixed by a 4-byte integer indicating the size of the field.
    let entrypoint_size = u32::from_be_bytes([
        input[offset],
        input[1 + offset],
        input[2 + offset],
        input[3 + offset],
    ]) as usize;
    offset += 4;
    let entrypoint = std::str::from_utf8(&input[offset..offset + entrypoint_size])
        .expect("Invalid entrypoint string.");
    offset += entrypoint_size;

    log!(handler.borrow_host(), Debug, "Entrypoint: {:?}", entrypoint);

    let parameter_size = u32::from_be_bytes([
        input[offset],
        input[1 + offset],
        input[2 + offset],
        input[3 + offset],
    ]) as usize;
    offset += 4;
    let str_parameter = std::str::from_utf8(&input[offset..offset + parameter_size])
        .expect("Invalid parameter string.");
    offset += parameter_size;

    log!(
        handler.borrow_host(),
        Debug,
        "Parameter: {:?}",
        str_parameter
    );

    let code_size = u32::from_be_bytes([
        input[offset],
        input[1 + offset],
        input[2 + offset],
        input[3 + offset],
    ]) as usize;
    offset += 4;
    let code = std::str::from_utf8(&input[offset..offset + code_size])
        .expect("Invalid code string.");
    offset += code_size;

    log!(handler.borrow_host(), Debug, "Code: {:?}", code);

    let storage_size = u32::from_be_bytes([
        input[offset],
        input[1 + offset],
        input[2 + offset],
        input[3 + offset],
    ]) as usize;
    offset += 4;
    let serial_storage = &input[offset..offset + storage_size];

    log!(
        handler.borrow_host(),
        Debug,
        "Serialised Storage: {:?}",
        serial_storage
    );

    let mut string_parameter = String::new();

    // We parse the contract
    let parser = Parser::new();
    let contract_micheline = parser.parse_top_level(code).unwrap();
    let mut ctx = Ctx::default();
    let contract_typechecked = contract_micheline.typecheck_script(&mut ctx).unwrap();

    // We wrap the parameter into the entrypoint
    // TODO: handle errors
    let parsed_entrypoint = Entrypoint::try_from(entrypoint).unwrap();
    let str_wrapped_parameter = contract_typechecked
        .wrap_input(str_parameter, &parsed_entrypoint)
        .unwrap();
    string_parameter.push_str(&str_wrapped_parameter);

    log!(
        handler.borrow_host(),
        Debug,
        "Wrapped Parameter: {:?}",
        string_parameter
    );

    // We execute the contract
    let parsed_parameter = parser.parse(&string_parameter).unwrap();
    let storage = Micheline::decode_raw(&parser.arena, serial_storage).unwrap();

    log!(
        handler.borrow_host(),
        Debug,
        "Parsed Parameter: {:?}",
        parsed_parameter
    );

    log!(handler.borrow_host(), Debug, "Storage: {:?}", storage);
    let (_, new_storage) = contract_typechecked
        .interpret(&mut ctx, &parser.arena, parsed_parameter, storage)
        .unwrap();

    // We serialize the new storage into a u8 array representing the ascii values of the string
    let output = new_storage
        .into_micheline_optimized_legacy(&Arena::new())
        .encode();

    let estimated_ticks = 0; // TODO

    drop(ctx);

    Ok(PrecompileOutcome {
        exit_status: ExitReason::Succeed(ExitSucceed::Returned),
        output,
        withdrawals: vec![],
        estimated_ticks,
    })
}

pub fn deployer_precompile<Host: Runtime>(
    handler: &mut EvmHandler<Host>,
    input: &[u8],
    context: &Context,
    _is_static: bool,
    _transfer: Option<Transfer>,
) -> Result<PrecompileOutcome, EthereumError> {
    // First 4 bytes are the size of the code
    let serial_code_size =
        u32::from_be_bytes([input[0], input[1], input[2], input[3]]) as usize;
    // The following bytes are the code
    let serial_code = input[4..4 + serial_code_size].to_vec();
    // The following 4 bytes are the size of the initial storage
    let storage_size = u32::from_be_bytes([
        input[4 + serial_code_size],
        input[5 + serial_code_size],
        input[6 + serial_code_size],
        input[7 + serial_code_size],
    ]) as usize;
    // The following bytes are the initial storage
    let serial_storage =
        &input[8 + serial_code_size..8 + serial_code_size + storage_size];

    // The following is the code corresponding to an empty solidity contract that does nothing
    // let nop_code = hex::decode("6080604052348015600f57600080fd5b50603f80601d6000396000f3fe6080604052600080fdfea26469706673582212203cf4dcdac87b1d2e59493c1567c08d63e23133d635dd546d4ac68bb8a9c12f0d64736f6c63430008190033").unwrap();
    let deployed_address = handler.create_address(CreateScheme::Legacy {
        caller: context.caller,
    })?;

    let mut deployed_account = handler.get_or_create_account(deployed_address)?;

    let code = std::str::from_utf8(&serial_code)
        .map_err(|e| EthereumError::WrappedError(e.to_string().into()))?;
    let initial_storage = std::str::from_utf8(&serial_storage)
        .map_err(|e| EthereumError::WrappedError(e.to_string().into()))?;

    let parser = Parser::new();
    let contract_micheline = parser
        .parse_top_level(code)
        .map_err(|e| EthereumError::WrappedError(e.to_string().into()))?;
    let parsed_storage = parser
        .parse(initial_storage)
        .map_err(|e| EthereumError::WrappedError(e.to_string().into()))?;
    let mut ctx = Ctx::default();
    let _contract_typechecked = contract_micheline
        .typecheck_script(&mut ctx)
        .map_err(|e| EthereumError::WrappedError(e.to_string().into()))?;

    let encoded_storage = parsed_storage.encode();
    let encoded_contract = contract_micheline.encode();

    deployed_account.set_code(handler.borrow_host(), &encoded_contract)?;
    deployed_account.set_michelson(handler.borrow_host())?;
    deployed_account.set_michelson_storage(handler.borrow_host(), &encoded_storage)?;

    assert!(deployed_account.is_michelson(handler.borrow_host())?);
    assert!(michelson_storage_precompile(
        handler,
        &deployed_address.as_bytes(),
        context,
        false,
        None
    )
    .map(|outcome| outcome.output == encoded_storage)
    .unwrap_or(false));

    Ok(PrecompileOutcome {
        exit_status: ExitReason::Succeed(ExitSucceed::Returned),
        output: deployed_address.as_bytes().to_vec(),
        withdrawals: vec![],
        estimated_ticks: 0,
    })
}

pub fn michelson_storage_precompile<Host: Runtime>(
    handler: &mut EvmHandler<Host>,
    input: &[u8],
    _context: &Context,
    _is_static: bool,
    _transfer: Option<Transfer>,
) -> Result<PrecompileOutcome, EthereumError> {
    let address = H160::from_slice(&input);
    let account = handler
        .get_account(address)?
        .ok_or(EthereumError::WrappedError(Cow::from("Account not found")))?;
    if account.is_michelson(handler.borrow_host())? {
        let storage = account
            .get_michelson_storage(handler.borrow_host())
            .map_err(EthereumError::from)?;
        log!(
            handler.borrow_host(),
            Debug,
            "Michelson storage value: {:?}",
            storage
        );
        Ok(PrecompileOutcome {
            exit_status: ExitReason::Succeed(ExitSucceed::Returned),
            output: storage,
            withdrawals: vec![],
            estimated_ticks: 0,
        })
    } else {
        Err(EthereumError::WrappedError(Cow::from(
            "Account not michelson",
        )))
    }
}

#[cfg(test)]
mod tests {
    use crate::precompiles::test_helpers::execute_precompiled;
    use mir::ast::{IntoMicheline, Micheline, TypedValue};
    use mir::parser::Parser;
    use num_bigint::BigInt;
    use primitive_types::H160;
    use std::str::FromStr;

    #[test]
    fn call_abs_add() {
        let code = String::from(
            r#"parameter int;
            storage nat;
            code {
                UNPAIR;
                ABS;
                ADD;
                NIL operation ;
                PAIR
            }"#,
        );

        let address = H160::from_str("ff00000000000000000000000000000000000002").unwrap();

        let parser = Parser::new();
        let initial_storage =
            Micheline::decode_raw(&parser.arena, &[0x00, 0x00]).unwrap();
        let parameter_1 = "10";
        let expected_result_1 = TypedValue::Int(BigInt::from(10))
            .into_micheline_optimized_legacy(&parser.arena);
        let parameter_2 = "-20";
        let expected_result_2 = TypedValue::Int(BigInt::from(30))
            .into_micheline_optimized_legacy(&parser.arena);

        let serial_initial_storage = Micheline::encode(&initial_storage);
        let serial_parameter_1 = parameter_1.as_bytes();
        let serial_parameter_2 = parameter_2.as_bytes();

        let entrypoint = "";
        let serial_entrypoint = entrypoint.as_bytes();

        let input_1 = [
            &u32::try_from(serial_entrypoint.len())
                .unwrap()
                .to_be_bytes()[..],
            serial_entrypoint,
            &u32::try_from(serial_parameter_1.len())
                .unwrap()
                .to_be_bytes()[..],
            serial_parameter_1,
            &u32::try_from(code.len()).unwrap().to_be_bytes()[..],
            code.as_bytes(),
            &u32::try_from(serial_initial_storage.len())
                .unwrap()
                .to_be_bytes()[..],
            &serial_initial_storage,
        ]
        .concat();

        let result_1 = execute_precompiled(address, &input_1, None, None);
        let result_1_value = result_1.unwrap();
        let new_storage = result_1_value.result.unwrap();
        assert!(result_1_value.is_success);
        assert_eq!(result_1_value.withdrawals.len(), 0);
        assert_eq!(
            expected_result_1,
            Micheline::decode_raw(&parser.arena, &new_storage).unwrap()
        );

        let input_2 = [
            &u32::try_from(serial_entrypoint.len())
                .unwrap()
                .to_be_bytes()[..],
            serial_entrypoint,
            &u32::try_from(serial_parameter_2.len())
                .unwrap()
                .to_be_bytes()[..],
            serial_parameter_2,
            &u32::try_from(code.len()).unwrap().to_be_bytes()[..],
            code.as_bytes(),
            &u32::try_from(serial_initial_storage.len())
                .unwrap()
                .to_be_bytes()[..],
            &new_storage,
        ]
        .concat();

        let result_2 = execute_precompiled(address, &input_2, None, None);
        let result_2_value = result_2.unwrap();
        let final_storage = result_2_value.result.unwrap();
        assert!(result_2_value.is_success);
        assert_eq!(result_2_value.withdrawals.len(), 0);
        assert_eq!(
            expected_result_2,
            Micheline::decode_raw(&parser.arena, &final_storage).unwrap()
        );
    }

    #[test]
    fn call_counter() {
        let code = String::from(
            r#"parameter (or (int %decrement) (int %increment));
            storage int;
            code {
                DUP ;
                CDR ; 
                SWAP ; 
                CAR ; 
                IF_LEFT { SWAP ; SUB } { ADD } ;
                NIL operation ; 
                PAIR }"#,
        );

        let address = H160::from_str("ff00000000000000000000000000000000000002").unwrap();

        let parser = Parser::new();
        let initial_storage = TypedValue::Int(BigInt::from(7))
            .into_micheline_optimized_legacy(&parser.arena);
        let parameter_inc = "8";
        let expected_result_inc = TypedValue::Int(BigInt::from(15))
            .into_micheline_optimized_legacy(&parser.arena);
        let parameter_dec = "10";
        let expected_result_dec = TypedValue::Int(BigInt::from(5))
            .into_micheline_optimized_legacy(&parser.arena);

        let serial_initial_storage = Micheline::encode(&initial_storage);
        let serial_parameter_inc = parameter_inc.as_bytes();
        let serial_parameter_dec = parameter_dec.as_bytes();

        let entrypoint_inc = "increment";
        let serial_entrypoint_inc = entrypoint_inc.as_bytes();
        let entrypoint_dec = "decrement";
        let serial_entrypoint_dec = entrypoint_dec.as_bytes();

        let input_inc = [
            &u32::try_from(serial_entrypoint_inc.len())
                .unwrap()
                .to_be_bytes()[..],
            serial_entrypoint_inc,
            &u32::try_from(serial_parameter_inc.len())
                .unwrap()
                .to_be_bytes()[..],
            serial_parameter_inc,
            &u32::try_from(code.len()).unwrap().to_be_bytes()[..],
            code.as_bytes(),
            &u32::try_from(serial_initial_storage.len())
                .unwrap()
                .to_be_bytes()[..],
            &serial_initial_storage,
        ]
        .concat();

        let result_inc = execute_precompiled(address, &input_inc, None, None);
        let result_inc_value = result_inc.unwrap();
        let new_storage = result_inc_value.result.unwrap();
        assert!(result_inc_value.is_success);
        assert_eq!(result_inc_value.withdrawals.len(), 0);
        assert_eq!(
            expected_result_inc,
            Micheline::decode_raw(&parser.arena, &new_storage).unwrap()
        );

        let input_dec = [
            &u32::try_from(serial_entrypoint_dec.len())
                .unwrap()
                .to_be_bytes()[..],
            serial_entrypoint_dec,
            &u32::try_from(serial_parameter_dec.len())
                .unwrap()
                .to_be_bytes()[..],
            serial_parameter_dec,
            &u32::try_from(code.len()).unwrap().to_be_bytes()[..],
            code.as_bytes(),
            &u32::try_from(serial_initial_storage.len())
                .unwrap()
                .to_be_bytes()[..],
            &new_storage,
        ]
        .concat();

        let result_dec = execute_precompiled(address, &input_dec, None, None);
        let result_dec_value = result_dec.unwrap();
        let final_storage = result_dec_value.result.unwrap();
        assert!(result_dec_value.is_success);
        assert_eq!(result_dec_value.withdrawals.len(), 0);
        assert_eq!(
            expected_result_dec,
            Micheline::decode_raw(&parser.arena, &final_storage).unwrap()
        );
    }
}
