// SPDX-FileCopyrightText: 2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

//! Slashing precompile is a simple contract that allows to "insure" a set of transactions.
//! In simple words, whoever calls this precompile agrees to cover for the essential fees
//! of a specified set of transactions in the worst case (when they are not valid for some reason).
//!
//! This signed commitment can then be presented to block proposers/builders to convence them to
//! include certain transactions even if they are not sure about their validity.
//!
//! The way it works is pretty straightforward:
//! - Slashing precompile call has to go strictly AFTER all the assosiated transactions in the blueprint
//! - First of all, the entire gas limit is fully spent as if we are hitting the worst case scenario
//! - Slashing precompile expects that at the very least the validation costs (mostly signature check) are
//!   covered for each "insured" transaction
//! - Then the precompile goes through the list of transaction hashes (encoded in calldata) and tries to
//!   find the according transaction object in the kernel store
//! - If there is one (which means the transaction is at least valid) then the proportionate amount of gas
//!   is repayed
//!
//! NOTE that upon validation, the call to the slashing precompile would only account for validation and not
//! DA fees (because it cannot know the size of the insured transactions).
//! In order to address that, use **bundled** transaction type, which takes into consideration the bundled
//! payload size in addition to the calldata.

use std::borrow::Cow;

use evm::{Context, ExitError, ExitReason, ExitSucceed, Handler, Transfer};
use host::runtime::Runtime;
use tezos_ethereum::transaction::TRANSACTION_HASH_SIZE;

use crate::{handler::EvmHandler, EthereumError};

use super::PrecompileOutcome;

pub const INPUT_IS_INVALID: &str =
    "Input has to be divisible by 32 (since it's a concatenation of tx hashes)";

/// The number of ticks used for querying transactions is overapproximated by
/// an affine function of the size of the transaction
pub const TX_OBJ_TICKS_COEF: u64 = 880;
pub const TX_OBJ_TICKS_INTERCEPT: u64 = 900_000;

pub const SLASHING_PRECOMPILE_BASE_TICKS: u64 = 1000;

pub fn slashing_precompile<Host: Runtime>(
    handler: &mut EvmHandler<Host>,
    input: &[u8],
    _context: &Context,
    _is_static: bool,
    _transfer: Option<Transfer>,
) -> Result<PrecompileOutcome, EthereumError> {
    let mut estimated_ticks = 0;
    let exit_status =
        match execute_slashing_precompile(handler, input, &mut estimated_ticks) {
            Ok(()) => ExitReason::Succeed(ExitSucceed::Stopped),
            Err(err) => ExitReason::Error(err),
        };

    Ok(PrecompileOutcome {
        exit_status,
        output: vec![],
        withdrawals: vec![],
        estimated_ticks,
    })
}

fn execute_slashing_precompile<Host: Runtime>(
    handler: &mut EvmHandler<Host>,
    input: &[u8],
    estimated_ticks: &mut u64,
) -> Result<(), ExitError> {
    // TODO: check that this is a direct call to precompile + no value attached
    *estimated_ticks += SLASHING_PRECOMPILE_BASE_TICKS;

    if input.len() % TRANSACTION_HASH_SIZE != 0 {
        return Err(ExitError::Other(Cow::Owned(INPUT_IS_INVALID.into())));
    }

    let gas_reimbursed = 0u64;
    for _ in input.chunks_exact(TRANSACTION_HASH_SIZE) {
        // TODO: query /evm/world_state/transaction_objects/<tx_hash>
        // This feels a bit hacky though in terms of separation of concerns, we are in the evm_execution
        // crate that technically does not know about transaction objects.

        // *estimated_ticks += obj_size
        //    .saturating_mul(TX_OBJ_TICKS_COEF)
        //    .saturating_add(TX_OBJ_TICKS_INTERCEPT);

        // Reimburse the gas if tx object if found
        // gas_reimbursed += base_tx_costs
    }

    // Charge all the remaining gas except for the reimbursements
    handler.record_cost(handler.gas_remaining() - gas_reimbursed)?;

    Ok(())
}
