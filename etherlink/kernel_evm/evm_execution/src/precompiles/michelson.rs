// SPDX-FileCopyrightText: 2023 Nomadic Labs <contact@nomadic-labs.com>
// SPDX-License-Identifier: MIT

use crate::{handler::EvmHandler, precompiles::PrecompileOutcome, EthereumError};
use evm::{Context, CreateScheme, ExitReason, ExitSucceed, Transfer};
use host::runtime::Runtime;
use mir::context::Ctx;
use mir::parser::Parser;
use primitive_types::{H160, H256};
use sha2::Digest;
use sha3::Keccak256;
use std::borrow::Cow;
use tezos_evm_logging::{log, Level::*};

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

    let code_hash = H256::from_slice(Keccak256::digest(&serial_code).as_slice());

    // Get caller's nonce and use it as salt
    let nonce = handler.get_nonce(context.caller)?;
    // Pad nonce and take hash
    let salt = H256::from_slice(Keccak256::digest(nonce.to_be_bytes()).as_slice());

    let deployed_address = handler.create_address(CreateScheme::Create2 {
        caller: context.caller,
        code_hash,
        salt,
    })?;

    let mut deployed_account = handler.get_or_create_account(deployed_address)?;
    // let mut caller_account = handler.get_or_create_account(context.caller)?;
    // caller_account.increment_nonce(handler.borrow_host())?;

    let code = std::str::from_utf8(&serial_code)
        .map_err(|e| EthereumError::WrappedError(e.to_string().into()))?;
    let initial_storage = std::str::from_utf8(serial_storage)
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
        deployed_address.as_bytes(),
        context,
        false,
        None
    )
    .map(|outcome| outcome.output == encoded_storage)
    .unwrap_or(false));

    log!(
        handler.borrow_host(),
        Info,
        "New Michelson contract deployed in address {:?}",
        deployed_address.clone()
    );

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
    let address = H160::from_slice(input);
    let account = handler
        .get_account(address)?
        .ok_or(EthereumError::WrappedError(Cow::from(format!(
            "Account {:?} not found",
            address
        ))))?;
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
