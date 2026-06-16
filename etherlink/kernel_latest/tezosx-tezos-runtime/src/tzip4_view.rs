// SPDX-FileCopyrightText: 2026 Functori <contact@functori.com>
//
// SPDX-License-Identifier: MIT

//! Standalone execution of TZIP-4 "view entrypoints".
//!
//! Unlike TZIP-18 on-chain views (see [`crate::view`]), a TZIP-4 view is a
//! regular contract entrypoint of type `pair <input> (contract <result>)`:
//! the contract computes a value and forwards it to the caller-supplied
//! callback via `TRANSFER_TOKENS`. To simulate one, we call the
//! entrypoint with `Pair input <sink>` — where `<sink>` is a sentinel
//! `contract <result>` value built directly (so it need not exist
//! on-chain) — run the contract code, and read the value off the
//! `TRANSFER_TOKENS` operation that targets the sentinel.
//!
//! This mirrors L1's `run_tzip4_view` RPC (`View_helpers.make_view_parameter`
//! + `extract_parameter_from_operations`). Storage writes are discarded.

use std::collections::BTreeMap;
use std::rc::Rc;

use mir::ast::big_map::BigMapId;
use mir::ast::{
    Address, AddressHash, Direction, Entrypoint, FieldAnnotation, IntoMicheline,
    Micheline, Operation, Or, Type, TypedValue,
};
use mir::context::{CtxTrait, TypecheckingCtx};
use mir::gas::OutOfGas;
use mir::parser::Parser;
use mir::stk;
use mir::typechecker::typecheck_value;
use tezos_crypto_rs::hash::{ContractKt1Hash, OperationHash};
use tezos_data_encoding::types::{Narith, Zarith};
use tezos_execution::account_storage::{
    Code, TezlinkAccount, TezlinkOriginatedAccount, TezosOriginatedAccount,
};
use tezos_execution::context::Context;
use tezos_execution::mir_ctx::{Ctx, ExecCtx, InterpretContext, OperationCtx, TcCtx};
use tezos_execution::{OriginationNonce, TezlinkOperationGas};
use tezos_smart_rollup::types::{PublicKeyHash, Timestamp};
use tezos_smart_rollup_host::storage::StorageV1;
use tezos_tezlink::enc_wrappers::BlockNumber;
use tezosx_interfaces::{Registry, TezosXRuntimeError};
use tezosx_journal::TezosXJournal;

use crate::context::TezosRuntimeContext;
use crate::view::{classify_interpret_error, classify_tc_error};
use crate::{NULL_PKH, TEZ_TEZ_ACCOUNTS_SAFE_STORAGE_ROOT_PATH};

/// Sentinel KT1 used as the callback destination. The contract's
/// `TRANSFER_TOKENS` to this address carries the view result; we never
/// dispatch the operation, only read its parameter back.
const SINK_KT1: &str = "KT18amZmM5W7qDWVt2pH6uj7sCEd3kbzLrHT";

fn custom(msg: impl std::fmt::Display) -> TezosXRuntimeError {
    TezosXRuntimeError::Custom(msg.to_string())
}

/// Move the value out of an `Rc`, cloning only if it is shared.
fn deref_rc(rc: Rc<TypedValue<'_>>) -> TypedValue<'_> {
    Rc::try_unwrap(rc).unwrap_or_else(|rc| (*rc).clone())
}

/// Execute a TZIP-4 view entrypoint and return its Micheline-encoded result.
///
/// `entrypoint_name` is the view-entrypoint of `destination_kt1`; its type
/// must be `pair <input> (contract <result>)`. `input_mich` is the input
/// value (Micheline bytes). `gas_milligas` bounds execution.
#[allow(clippy::too_many_arguments)]
pub fn execute_tzip4_view_call<Host>(
    chain_id: &tezos_crypto_rs::hash::ChainId,
    registry: &impl Registry,
    host: &mut Host,
    journal: &mut TezosXJournal,
    destination_kt1: &ContractKt1Hash,
    entrypoint_name: &str,
    input_bytes: &[u8],
    gas_milligas: u64,
    block_number: u32,
    timestamp: i64,
) -> Result<Vec<u8>, TezosXRuntimeError>
where
    Host: StorageV1,
{
    let block_number = BlockNumber::from(block_number);
    let now = Timestamp::from(timestamp);
    let sink = ContractKt1Hash::from_base58_check(SINK_KT1)
        .map_err(|e| custom(format!("invalid sink address: {e}")))?;
    let sink_hash = AddressHash::Kt1(sink);

    let context =
        TezosRuntimeContext::from_root(&TEZ_TEZ_ACCOUNTS_SAFE_STORAGE_ROOT_PATH)?;
    let dest_account = context.originated_from_kt1(destination_kt1).map_err(|e| {
        TezosXRuntimeError::NotFound(format!(
            "destination contract {destination_kt1:?} not found: {e:?}"
        ))
    })?;
    if !dest_account
        .exists(host)
        .map_err(|e| custom(format!("failed to probe destination: {e:?}")))?
    {
        return Err(TezosXRuntimeError::NotFound(format!(
            "contract {destination_kt1:?} does not exist"
        )));
    }

    // Read the contract's code, storage and balance before borrowing the
    // host mutably through the typechecking context.
    let code_bytes = match dest_account
        .code(host)
        .map_err(|e| custom(format!("failed to read contract code: {e:?}")))?
    {
        Code::Code(bytes) => bytes,
        Code::Enshrined(_) => {
            return Err(TezosXRuntimeError::NotFound(
                "enshrined contracts have no TZIP-4 views".into(),
            ))
        }
    };
    let storage_bytes = dest_account
        .storage(host)
        .map_err(|e| custom(format!("failed to read storage: {e:?}")))?;
    let balance_narith = dest_account
        .balance(host)
        .map_err(|e| custom(format!("failed to read balance: {e:?}")))?;
    let balance: i64 = balance_narith.0.try_into().map_err(|_| {
        TezosXRuntimeError::BadRequest("destination balance overflows i64".into())
    })?;

    let source_pkh = PublicKeyHash::from_b58check(NULL_PKH)
        .map_err(|e| TezosXRuntimeError::ConversionError(e.to_string()))?;
    let source_account = context
        .implicit_from_public_key_hash(&source_pkh)
        .map_err(|e| custom(format!("failed to fetch source account: {e:?}")))?;

    let mut gas = TezlinkOperationGas::start_milligas(gas_milligas)
        .map_err(|e| TezosXRuntimeError::BadRequest(e.to_string()))?;
    let mut next_temp_id = BigMapId {
        value: Zarith(0.into()),
    };
    let mut tc_ctx = TcCtx {
        host,
        context: &context,
        operation_gas: &mut gas,
        big_map_diff: BTreeMap::new(),
        interpret_context: InterpretContext::new(),
        next_temporary_id: &mut next_temp_id,
    };
    let mut nonce = OriginationNonce::initial(OperationHash::default());
    let mut counter = 0u128;
    let mut operation_ctx = OperationCtx {
        source: &source_account,
        origination_nonce: &mut nonce,
        counter: &mut counter,
        level: &block_number,
        now: &now,
        chain_id,
        source_public_key: &[],
        crac_chain_depth: 0,
        crac_origin: None,
        delegated_storage_cost: 0,
    };

    let parser = Parser::new();
    let exec_ctx = ExecCtx {
        sender: AddressHash::Implicit(source_pkh),
        amount: 0,
        self_address: AddressHash::Kt1(destination_kt1.clone()),
        balance,
        contract_account: TezlinkOriginatedAccount {
            path: dest_account.path().clone(),
            kt1: dest_account.kt1().clone(),
        },
    };
    let mut mir_ctx = Ctx {
        tc_ctx: &mut tc_ctx,
        exec_ctx,
        operation_ctx: &mut operation_ctx,
        journal: &mut *journal,
        registry,
    };

    // Typecheck the full contract script.
    let decoded = Micheline::decode_raw(&parser.arena, &code_bytes, mir_ctx.gas())
        .map_err(|OutOfGas| TezosXRuntimeError::OutOfGas)?
        .map_err(|e| custom(format!("failed to decode contract code: {e:?}")))?;
    let script = decoded
        .split_script()
        .map_err(|e| custom(format!("invalid contract script: {e:?}")))?
        .typecheck_script(mir_ctx.gas(), true, false)
        .map_err(classify_tc_error)?;

    // Locate the view entrypoint and its `pair <input> (contract <result>)`
    // annotation type. The right component must be a `contract`, otherwise
    // the entrypoint is not a TZIP-4 view (mirrors L1's
    // [View_helpers.extract_view_output_type]).
    let annotation = FieldAnnotation::from_string(entrypoint_name.to_string());
    let (path, annotation_ty) = script.annotations.get(&annotation).ok_or_else(|| {
        TezosXRuntimeError::NotFound(format!(
            "no entrypoint {entrypoint_name:?} on contract {destination_kt1:?}"
        ))
    })?;
    let input_ty = match annotation_ty {
        Type::Pair(pb) if matches!(pb.as_ref().1, Type::Contract(_)) => {
            pb.as_ref().0.clone()
        }
        _ => {
            return Err(TezosXRuntimeError::BadRequest(format!(
                "entrypoint {entrypoint_name:?} is not a TZIP-4 view \
                 (expected pair <input> (contract <result>))"
            )))
        }
    };
    let path = path.clone();

    // Typecheck the input against the entrypoint's input type, build the
    // sentinel callback value directly (no on-chain existence check), and
    // pair them.
    let input_mich = if input_bytes.is_empty() {
        Micheline::from(())
    } else {
        Micheline::decode_raw(&parser.arena, input_bytes, mir_ctx.gas())
            .map_err(|OutOfGas| TezosXRuntimeError::OutOfGas)?
            .map_err(|e| {
                TezosXRuntimeError::BadRequest(format!(
                    "failed to decode view input: {e:?}"
                ))
            })?
    };
    let input_tv = typecheck_value(&input_mich, &mut mir_ctx, &input_ty)
        .map_err(classify_tc_error)?;
    let callback_tv = TypedValue::Contract(Address {
        hash: sink_hash.clone(),
        entrypoint: Entrypoint::default(),
    });
    let mut wrapped = TypedValue::new_pair(input_tv, callback_tv);
    // Wrap into the contract's parameter `or`-tree, mirroring
    // `ContractScript::wrap_parameter` (directions applied in reverse).
    for direction in path.iter().rev() {
        wrapped = match direction {
            Direction::Left => TypedValue::new_or(Or::Left(wrapped)),
            Direction::Right => TypedValue::new_or(Or::Right(wrapped)),
        };
    }

    let storage_mich =
        Micheline::decode_raw(&parser.arena, &storage_bytes, mir_ctx.gas())
            .map_err(|OutOfGas| TezosXRuntimeError::OutOfGas)?
            .map_err(|e| custom(format!("failed to decode storage: {e:?}")))?;
    let storage_tv = typecheck_value(&storage_mich, &mut mir_ctx, &script.storage)
        .map_err(classify_tc_error)?;

    // Run the contract code: `pair <parameter> <storage>` -> `pair (list
    // operation) <storage>`.
    let mut stack = stk![TypedValue::new_pair(wrapped, storage_tv)];
    script
        .code
        .interpret(&mut mir_ctx, &parser.arena, &mut stack)
        .map_err(classify_interpret_error)?;

    let result = deref_rc(
        stack
            .pop()
            .ok_or_else(|| custom("view execution left an empty stack"))?,
    );
    let operations = match result {
        TypedValue::Pair(ops, _storage) => deref_rc(ops),
        _ => return Err(custom("contract did not return (operations, storage)")),
    };
    let operations = match operations {
        TypedValue::List(ops) => ops,
        _ => return Err(custom("contract did not return an operation list")),
    };

    // A well-formed TZIP-4 view produces exactly one operation: the
    // TRANSFER_TOKENS to the callback carrying the result. Mirror L1's
    // [View_helpers.extract_parameter_from_operations]: reject an empty
    // list (never returns) or extra operations (unexpected).
    let mut ops = operations.into_iter();
    let view_result = match (ops.next(), ops.next()) {
        (Some(op), None) => match deref_rc(op) {
            TypedValue::Operation(op_info) => match op_info.operation {
                Operation::TransferTokens(tt)
                    if tt.destination_address.hash == sink_hash =>
                {
                    tt.param
                }
                _ => {
                    return Err(TezosXRuntimeError::BadRequest(
                        "TZIP-4 view did not transfer to the callback".into(),
                    ))
                }
            },
            _ => return Err(custom("operation list element is not an operation")),
        },
        (None, _) => {
            return Err(TezosXRuntimeError::BadRequest(
                "TZIP-4 view never returns (produced no operation)".into(),
            ))
        }
        (Some(_), Some(_)) => {
            return Err(TezosXRuntimeError::BadRequest(
                "TZIP-4 view returned unexpected extra operations".into(),
            ))
        }
    };

    view_result
        .into_micheline_optimized_legacy(&parser.arena, mir_ctx.gas())
        .map_err(|OutOfGas| TezosXRuntimeError::OutOfGas)?
        .encode(mir_ctx.gas())
        .map_err(|OutOfGas| TezosXRuntimeError::OutOfGas)?
        .map_err(|e| custom(format!("failed to encode view result: {e}")))
}
