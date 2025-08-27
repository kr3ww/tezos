// SPDX-FileCopyrightText: 2025 Nomadic Labs <contact@nomadic-labs.com>
//
// SPDX-License-Identifier: MIT

use alloy_sol_types::{sol, SolEvent, SolValue};
use primitive_types::U256;
use revm::{
    context::{ContextTr, JournalEntryTr},
    interpreter::{Gas, InputsImpl, InstructionResult, InterpreterResult},
    primitives::{alloy_primitives::IntoLogData, Address, Bytes, Log},
    Journal,
};

use crate::{
    database::PrecompileDatabase,
    helpers::legacy::{h160_to_alloy, u256_to_alloy},
    precompiles::{
        constants::{
            FA_WITHDRAWAL_SOL_ADDR, TABLE_PRECOMPILE_ADDRESS, TICKET_TABLE_BASE_COST,
        },
        provider::revert,
    },
};

sol! {
    event TicketTableInput (
        uint256 ticket_hash,
        address owner,
        uint256 amount,
    );
}

sol! {
    event TicketTableChange (
        uint256 ticket_hash,
        address owner,
        uint256 cumulated_amount,
    );
}

sol! {
    event DepositTableInput (
        uint256 deposit_id
    );
}

sol! {
    struct SolFaDepositWithProxy {
        uint256 amount;
        address receiver;
        address proxy;
        uint256 ticket_hash;
        uint256 inbox_level;
        uint256 inbox_msg_id;
    }
}

fn get_ticket_balance<DB, ENTRY, CTX>(
    ticket_hash: &revm::primitives::U256,
    owner: &Address,
    context: &mut CTX,
) -> Result<revm::primitives::U256, String>
where
    ENTRY: JournalEntryTr,
    CTX: ContextTr<Journal = Journal<DB, ENTRY>>,
    CTX::Db: PrecompileDatabase,
{
    let logs = &context.journal().logs;

    let mut cache = None;
    for log in logs.iter().rev() {
        if log.address == TABLE_PRECOMPILE_ADDRESS {
            let ticket = TicketTableChange::decode_log_data(&log.data).unwrap();
            if &ticket.owner == owner && &ticket.ticket_hash == ticket_hash {
                cache = Some(ticket.cumulated_amount);
                break;
            }
        }
    }

    Ok(cache.unwrap_or_else(|| {
        context
            .db()
            .read_ticket_balance(ticket_hash, &owner)
            .unwrap()
    }))
}

fn register_ticket_balance<DB, ENTRY, CTX>(
    ticket_hash: revm::primitives::U256,
    owner: Address,
    cumulated_amount: revm::primitives::U256,
    context: &mut CTX,
) -> Result<(), String>
where
    ENTRY: JournalEntryTr,
    CTX: ContextTr<Journal = Journal<DB, ENTRY>>,
    CTX::Db: PrecompileDatabase,
{
    let data = TicketTableChange {
        owner,
        ticket_hash,
        cumulated_amount,
    }
    .into_log_data();

    let log = Log {
        address: TABLE_PRECOMPILE_ADDRESS,
        data,
    };

    context.journal_mut().log(log);
    Ok(())
}

pub(crate) fn table_precompile<DB, ENTRY, CTX>(
    input: &[u8],
    context: &mut CTX,
    is_static: bool,
    transfer: &InputsImpl,
    gas_limit: u64,
) -> Result<InterpreterResult, String>
where
    ENTRY: JournalEntryTr,
    CTX: ContextTr<Journal = Journal<DB, ENTRY>>,
    CTX::Db: PrecompileDatabase,
{
    if transfer.target_address != TABLE_PRECOMPILE_ADDRESS {
        return Ok(revert("invalid transfer target address"));
    }

    if is_static {
        return Ok(revert("static calls are not allowed"));
    }

    if transfer.caller_address != FA_WITHDRAWAL_SOL_ADDR {
        return Ok(revert("unauthorized caller"));
    }

    match input {
        // "0xf9d70f69" is the function selector for `ticket_balance_add(uint256,address,uint256)`
        [0xf9, 0xd7, 0x0f, 0x69, input_data @ ..] => {
            let (ticket_hash, owner, amount) =
                TicketTableInput::abi_decode_data(input_data)
                    .map_err(|e| e.to_string())?;

            let value = get_ticket_balance(&ticket_hash, &owner, context).unwrap();
            let cumulated_amount = value.checked_add(amount).unwrap();
            register_ticket_balance(ticket_hash, owner, cumulated_amount, context)?;

            let result = InterpreterResult {
                result: InstructionResult::Return,
                gas: Gas::new(gas_limit - TICKET_TABLE_BASE_COST),
                output: Bytes::new(),
            };
            Ok(result)
        }
        // "0xd93ad063" is the function selector for `ticket_balance_remove(uint256,address,uint256)`
        [0xd9, 0x3a, 0xd0, 0x63, input_data @ ..] => {
            let (ticket_hash, owner, amount) =
                TicketTableInput::abi_decode_data(input_data)
                    .map_err(|e| e.to_string())?;

            let value = get_ticket_balance(&ticket_hash, &owner, context).unwrap();
            let cumulated_amount = value.checked_sub(amount).unwrap();
            register_ticket_balance(ticket_hash, owner, cumulated_amount, context)?;

            let result = InterpreterResult {
                result: InstructionResult::Return,
                gas: Gas::new(gas_limit - TICKET_TABLE_BASE_COST),
                output: Bytes::new(),
            };
            Ok(result)
        }
        // "0x15b0773a" is the function selector for `find_deposit(uint256)`
        [0x15, 0xb0, 0x77, 0x3a, input_data @ ..] => {
            let (deposit_id,) = DepositTableInput::abi_decode_data(input_data)
                .map_err(|e| e.to_string())?;

            // HERE READ FROM LOGS
            let Some(deposit) = context
                .db()
                .read_deposit_from_queue(&deposit_id)
                .map_err(|e| e.to_string())?
            else {
                return Ok(revert(&format!(
                    "fetching deposit with id {deposit_id} failed"
                )));
            };

            let sol_deposit = SolFaDepositWithProxy {
                amount: u256_to_alloy(&deposit.amount).unwrap_or_default(),
                receiver: h160_to_alloy(&deposit.receiver),
                proxy: h160_to_alloy(&deposit.proxy),
                inbox_level: u256_to_alloy(&U256::from(deposit.inbox_level))
                    .unwrap_or_default(),
                inbox_msg_id: u256_to_alloy(&U256::from(deposit.inbox_msg_id))
                    .unwrap_or_default(),
                ticket_hash: u256_to_alloy(&U256::from_big_endian(
                    deposit.ticket_hash.as_bytes(),
                ))
                .unwrap_or_default(),
            };

            let output = Bytes::copy_from_slice(&sol_deposit.abi_encode_params());

            let result = InterpreterResult {
                result: InstructionResult::Return,
                gas: Gas::new(gas_limit - TICKET_TABLE_BASE_COST),
                output,
            };
            Ok(result)
        }
        // "0x14db7b18" is the function selector for `remove_deposit(uint256)`
        [0x14, 0xdb, 0x7b, 0x18, input_data @ ..] => {
            let (deposit_id,) = DepositTableInput::abi_decode_data(input_data)
                .map_err(|e| e.to_string())?;

            let data = DepositTableInput { deposit_id }.into_log_data();
            let log = Log {
                address: TABLE_PRECOMPILE_ADDRESS,
                data,
            };
            context.journal_mut().log(log);

            let result = InterpreterResult {
                result: InstructionResult::Return,
                gas: Gas::new(gas_limit - TICKET_TABLE_BASE_COST),
                output: Bytes::new(),
            };
            Ok(result)
        }
        _ => Ok(revert("unknown selector")),
    }
}
