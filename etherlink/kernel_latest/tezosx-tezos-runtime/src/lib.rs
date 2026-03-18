// SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>
//
// SPDX-License-Identifier: MIT

use http::StatusCode;
use mir::ast::big_map::BigMapId;
use primitive_types::U256;
use std::collections::BTreeMap;
use tezos_crypto_rs::{
    blake2b,
    hash::{ChainId, ContractKt1Hash, HashTrait, OperationHash, UnknownSignature},
};
// UnknownSignature has a private constructor; use try_from to build one.
const ZERO_SIGNATURE: [u8; 64] = [0u8; 64];
use tezos_data_encoding::{
    enc::BinWriter,
    types::{Narith, Zarith},
};
use tezos_evm_logging::Logging;
use tezos_execution::{
    account_storage::TezlinkAccount,
    context::Context,
    cross_runtime_transfer,
    mir_ctx::{OperationCtx, TcCtx},
    OriginationNonce, TezlinkOperationGas,
};
use tezos_protocol::contract::Contract;
use tezos_smart_rollup::types::PublicKeyHash;
use tezos_smart_rollup_host::storage::StorageV1;
// `Parameters` could come from `tezos_protocol::operation`, but we also need
// `tezos_tezlink` for types that live only there (OperationHash, BlockNumber,
// TransferError). To avoid the dependency altogether, those types would need
// to be moved to a shared crate.
use tezos_tezlink::{
    operation::{ManagerOperation, ManagerOperationContent, Parameters, TransferContent},
    operation_result::{
        ContentResult, InternalContentWithMetadata, InternalOperationSum,
        OperationBatchWithMetadata, OperationDataAndMetadata, OperationResult,
        OperationResultSum, OperationWithMetadata, TransferSuccess, TransferTarget,
    },
};
use tezosx_interfaces::{
    CrossRuntimeContext, Registry, RuntimeInterface, TezosXRuntimeError,
    X_TEZOS_GAS_CONSUMED,
};
use tezosx_journal::TezosXJournal;

use tezos_evm_runtime::safe_storage::ETHERLINK_SAFE_STORAGE_ROOT_PATH;
use tezos_execution::account_storage::{Code, TezosOriginatedAccount};

const NULL_PKH: &str = "tz1Ke2h7sDdakHJQh8WX4Z372du1KChsksyU";

/// The implicit account used as SOURCE for CRAC-originated Michelson
/// operations.  Michelson requires SOURCE to be an implicit account
/// (tz1/tz2/tz3), but the alias of an EVM address is a KT1.  This
/// dedicated handler fills that role.
///
/// Byte payload: 0x00..01 (20 bytes, last byte = 1).
/// See RFC: CRAC Derived Block Contents.
pub const MICHELSON_HANDLER_PKH: &str = "tz1Ke2h7sDdakHJQh8WX4Z372du1KCorkCT6";

use crate::{
    account::{get_tezos_account_info_or_init, narith_to_u256, set_tezos_account_info},
    context::TezosRuntimeContext,
};

pub struct TezosRuntime(pub ChainId);

pub mod account;
pub mod context;
pub mod headers;
pub mod url;

/// Build an HTTP response from the result of [`execute_request`].
///
/// Request-level errors are turned into HTTP error responses:
/// - `Ok` → 200
/// - `BadRequest` → 400
/// - `NotFound` → 404
///
/// All other errors propagate as `Err` — they indicate infrastructure
/// problems that cannot be meaningfully represented as HTTP responses.
///
// TODO: Review `Custom` errors in `execute_request` to extract more
// structured variants (and corresponding HTTP status codes) where
// possible.
fn build_response(
    result: Result<TransferSuccess, TezosXRuntimeError>,
) -> Result<http::Response<Vec<u8>>, TezosXRuntimeError> {
    let builder_result = match result {
        Ok(response) => {
            // X-Tezos-Gas-Consumed is in Tezos milligas.
            // The calling runtime is responsible for converting to its own units.
            let consumed_milligas: u64 = response
                .consumed_milligas
                .0
                .clone()
                .try_into()
                .map_err(|_| {
                    TezosXRuntimeError::Custom(
                        "consumed milligas overflows u64".to_string(),
                    )
                })?;
            // TODO: Do something meaningful with the rest of the response
            http::Response::builder()
                .status(StatusCode::OK)
                .header(X_TEZOS_GAS_CONSUMED, &consumed_milligas.to_string())
                .body(response.storage.unwrap_or(vec![]))
        }
        Err(TezosXRuntimeError::BadRequest(msg)) => http::Response::builder()
            .status(StatusCode::BAD_REQUEST)
            .body(msg.into_bytes()),
        Err(TezosXRuntimeError::NotFound(msg)) => http::Response::builder()
            .status(StatusCode::NOT_FOUND)
            .body(msg.into_bytes()),
        Err(e) => return Err(e),
    };
    builder_result.or_else(|_| {
        http::Response::builder()
            .status(StatusCode::INTERNAL_SERVER_ERROR)
            .body(b"internal server error".to_vec())
            .map_err(|e| {
                TezosXRuntimeError::Custom(format!("Failed to build response: {e}"))
            })
    })
}

/// Build a serialized two-step receipt for an incoming CRAC (EVM → Michelson).
///
/// The RFC (CRAC Derived Block Contents) specifies the receipt structure:
///
/// **Top-level**: handler (tz1) → source_alias (alias(E_0)), Applied
///   - **Internal op #0**: sender_alias (alias(E_1)) → target, Applied(transfer result)
///   - **Internal ops 1..N**: further ops from Michelson execution
///
/// `source_contract` is alias(E_0) — the alias of the EVM tx originator
/// (from `X-Tezos-Source`). It is the destination of the top-level op.
///
/// `sender_contract` is alias(E_1) — the alias of the immediate EVM caller
/// (from `X-Tezos-Sender`). It is the sender of the internal op.
///
/// Returns the binary-encoded `OperationDataAndMetadata` that the block
/// builder will later wrap into an `AppliedOperation`.
#[allow(clippy::too_many_arguments)]
fn build_crac_receipt(
    handler_pkh: &PublicKeyHash,
    source_contract: &Contract,
    sender_contract: &Contract,
    amount: &Narith,
    destination: &Contract,
    parameters: &Parameters,
    target: TransferTarget,
    internal_receipts: Vec<InternalOperationSum>,
) -> Result<Vec<u8>, TezosXRuntimeError> {
    // Internal op #0: alias(E_1) → target (the actual transfer)
    let transfer_internal = InternalOperationSum::Transfer(InternalContentWithMetadata {
        sender: sender_contract.clone(),
        nonce: 0,
        content: TransferContent {
            amount: amount.clone(),
            destination: destination.clone(),
            parameters: parameters.clone(),
        },
        result: ContentResult::Applied(target),
    });

    // Combine: [alias(E_1)→target, ...further internal ops from Michelson execution]
    let mut all_internal = vec![transfer_internal];
    all_internal.extend(internal_receipts);

    // Top-level result: handler → alias(E_0) (applied, with all internals nested).
    let top_level_result = OperationResult {
        balance_updates: vec![],
        result: ContentResult::Applied(TransferTarget::from(TransferSuccess::default())),
        internal_operation_results: all_internal,
    };

    let signature =
        UnknownSignature::try_from(ZERO_SIGNATURE.as_slice()).map_err(|e| {
            TezosXRuntimeError::Custom(format!("Failed to build zero signature: {e}"))
        })?;

    let op_data =
        OperationDataAndMetadata::OperationWithMetadata(OperationBatchWithMetadata {
            operations: vec![OperationWithMetadata {
                content: ManagerOperationContent::Transaction(ManagerOperation {
                    source: handler_pkh.clone(),
                    fee: Narith(0u64.into()),
                    counter: Narith(0u64.into()),
                    gas_limit: Narith(0u64.into()),
                    storage_limit: Narith(0u64.into()),
                    operation: TransferContent {
                        amount: amount.clone(),
                        destination: source_contract.clone(),
                        parameters: parameters.clone(),
                    },
                }),
                receipt: OperationResultSum::Transfer(top_level_result),
            }],
            signature,
        });

    op_data.to_bytes().map_err(|e| {
        TezosXRuntimeError::Custom(format!("Failed to serialize CRAC receipt: {e}"))
    })
}

/// Execute a cross-runtime request: parse the URL, extract parameters,
/// and call the Michelson VM. Returns the response body on success.
///
/// This is the core logic behind [`TezosRuntime::serve`], separated so
/// that `serve` only handles the error-to-HTTP-status mapping.
///
/// For cross-runtime calls (detected by the presence of `X-Tezos-Source`),
/// a two-step receipt (handler → alias → target) is serialized and stored
/// in `journal.michelson.pending_crac_receipts` for the block builder.
/// See [`build_crac_receipt`] for the receipt structure.
fn execute_request<Host>(
    registry: &impl Registry,
    host: &mut Host,
    journal: &mut TezosXJournal,
    request: http::Request<Vec<u8>>,
) -> Result<TransferSuccess, TezosXRuntimeError>
where
    Host: StorageV1 + Logging,
{
    let parsed = url::parse_tezos_url(request.uri())?;
    let hdrs = headers::parse_request_headers(request.headers())?;

    let body = request.into_body();
    // An empty body means "no parameters" which defaults to Micheline Unit.
    // This is required for implicit account transfers where the Michelson VM
    // checks that param == Unit.
    let value = if body.is_empty() {
        mir::ast::micheline::Micheline::from(()).encode()
    } else {
        body
    };
    let parameters = Parameters {
        entrypoint: parsed.entrypoint,
        value,
    };

    let context = TezosRuntimeContext::from_root(&ETHERLINK_SAFE_STORAGE_ROOT_PATH)?;

    let sender_account = context.originated_from_kt1(&hdrs.sender).map_err(|e| {
        TezosXRuntimeError::Custom(format!("Failed to fetch sender account: {e:?}"))
    })?;

    // Propagate CRAC ID from incoming header so any outgoing gateway
    // calls within this Michelson execution share the same CRAC ID.
    if let Some(crac_id) = hdrs.crac_id {
        journal.set_crac_id(crac_id);
    }

    // For CRAC-originated requests (cross-runtime calls from EVM),
    // SOURCE must be the dedicated handler implicit account.  Michelson
    // requires SOURCE to be tz1/tz2/tz3, but the caller's alias is a
    // KT1.  See RFC: CRAC Derived Block Contents.
    //
    // When X-Tezos-Source is absent (local HTTP request), fall back to
    // the null PKH placeholder.
    let is_crac = hdrs.crac_origin_contract.is_some();
    let source_pkh = if is_crac {
        PublicKeyHash::from_b58check(MICHELSON_HANDLER_PKH).map_err(|e| {
            TezosXRuntimeError::ConversionError(format!(
                "Failed to parse handler address: {e}"
            ))
        })?
    } else {
        PublicKeyHash::from_b58check(NULL_PKH).map_err(|e| {
            TezosXRuntimeError::ConversionError(format!(
                "Failed to parse null address: {e}"
            ))
        })?
    };
    let source_account =
        context
            .implicit_from_public_key_hash(&source_pkh)
            .map_err(|e| {
                TezosXRuntimeError::Custom(format!(
                    "Failed to fetch source account: {e:?}"
                ))
            })?;

    let mut gas = TezlinkOperationGas::start_milligas(hdrs.gas_limit)
        .map_err(|e| TezosXRuntimeError::Custom(format!("Failed to start gas: {e:?}")))?;
    let mut next_temp_id = BigMapId {
        value: Zarith(0.into()),
    };
    let mut tc_ctx = TcCtx {
        host,
        context: &context,
        operation_gas: &mut gas,
        big_map_diff: BTreeMap::new(),
        next_temporary_id: &mut next_temp_id,
    };
    let chain_id = ChainId::try_from_bytes(&[0u8; 4]).unwrap();
    let mut nonce = OriginationNonce::initial(OperationHash::default());
    let mut counter = 0u128;
    let mut operation_ctx = OperationCtx {
        source: &source_account,
        origination_nonce: &mut nonce,
        counter: &mut counter,
        level: &hdrs.block_number,
        now: &hdrs.timestamp,
        chain_id: &chain_id,
    };
    let parser = mir::parser::Parser::new();

    let result = cross_runtime_transfer(
        &mut tc_ctx,
        &mut operation_ctx,
        registry,
        journal,
        &sender_account,
        &hdrs.amount,
        &parsed.destination,
        &parameters,
        &parser,
    )
    .map_err(|e| TezosXRuntimeError::Custom(format!("{e}")))?;

    // For cross-runtime calls (CRAC), build the two-step receipt
    // structure per RFC: CRAC Derived Block Contents and store it
    // in the journal for the block builder.
    //
    // source_contract = alias(E_0) from X-Tezos-Source (top-level destination)
    // sender_account.contract() = alias(E_1) from X-Tezos-Sender (internal sender)
    if is_crac {
        let source_contract = Contract::Originated(
            hdrs.crac_origin_contract
                .as_ref()
                .expect("is_crac implies source_contract is Some")
                .clone(),
        );
        let receipt = build_crac_receipt(
            &source_pkh,
            &source_contract,
            &sender_account.contract(),
            &hdrs.amount,
            &parsed.destination,
            &parameters,
            result.target,
            result.internal_receipts,
        )?;
        journal.michelson.pending_crac_receipts.push(receipt);
        Ok(TransferSuccess::default())
    } else {
        Ok(result.target.into())
    }
}

impl RuntimeInterface for TezosRuntime {
    fn generate_alias<Host>(
        &self,
        _registry: &impl Registry,
        host: &mut Host,
        _journal: &mut TezosXJournal,
        native_address: &[u8],
        _context: CrossRuntimeContext,
    ) -> Result<Vec<u8>, TezosXRuntimeError>
    where
        Host: StorageV1 + Logging,
    {
        let kt1 = ContractKt1Hash::from(blake2b::digest_160(native_address));
        let contract = Contract::Originated(kt1.clone());

        // Originate a minimal forwarding contract at the alias KT1 address so
        // that alias accounts exist as valid Michelson contracts in storage.
        // This is required for the Michelson VM to accept alias(E_i) as the
        // sender of internal operations in incoming CRACs.
        //
        // The script is:  parameter unit; storage unit; code { CDR; NIL operation; PAIR }
        //
        // Binary Micheline encoding (verified against octez-client binary conversion):
        // - Outer sequence (28 bytes total):
        //     parameter unit  = 05 00 03 6c
        //     storage unit    = 05 01 03 6c
        //     code { CDR; NIL operation; PAIR } = 05 02 02 00000008 03 17 05 3d 03 6d 03 42
        let alias_code: &[u8] = &[
            0x02, 0x00, 0x00, 0x00, 0x17, // sequence, 23 bytes
            0x05, 0x00, 0x03, 0x6c, // parameter unit
            0x05, 0x01, 0x03, 0x6c, // storage unit
            0x05, 0x02, // code (1 arg)
            0x02, 0x00, 0x00, 0x00, 0x08, // inner sequence, 8 bytes
            0x03, 0x17, // CDR
            0x05, 0x3d, 0x03, 0x6d, // NIL operation
            0x03, 0x42, // PAIR
        ];
        // Initial storage: Unit value (binary Micheline: prim tag 0x03, id 0x69 = Unit)
        let alias_storage: &[u8] = &[0x03, 0x69];

        let context = TezosRuntimeContext::from_root(&ETHERLINK_SAFE_STORAGE_ROOT_PATH)
            .map_err(|e| {
            TezosXRuntimeError::Custom(format!(
                "generate_alias: failed to open Tezos context: {e:?}"
            ))
        })?;
        let alias_account = context.originated_from_kt1(&kt1).map_err(|e| {
            TezosXRuntimeError::Custom(format!(
                "generate_alias: failed to get alias account: {e:?}"
            ))
        })?;

        // Only write code if the alias hasn't been initialised yet.
        // `code()` returns Code::Code(vec![]) for uninitialised accounts.
        let existing = alias_account.code(host).ok();
        let needs_init = matches!(existing, Some(Code::Code(ref c)) if c.is_empty());
        if needs_init {
            alias_account
                .init(host, alias_code, alias_storage)
                .map_err(|e| {
                    TezosXRuntimeError::Custom(format!(
                        "generate_alias: failed to initialise alias contract: {e:?}"
                    ))
                })?;
        }

        contract.to_bytes().map_err(|e| {
            TezosXRuntimeError::ConversionError(format!(
                "Failed to encode address to bytes: {e}"
            ))
        })
    }

    fn serve<Host>(
        &self,
        registry: &impl Registry,
        host: &mut Host,
        journal: &mut TezosXJournal,
        request: http::Request<Vec<u8>>,
    ) -> Result<http::Response<Vec<u8>>, TezosXRuntimeError>
    where
        Host: StorageV1 + Logging,
    {
        build_response(execute_request(registry, host, journal, request))
    }

    fn host(&self) -> &'static str {
        "tezos"
    }

    fn address_from_string(
        &self,
        address_str: &str,
    ) -> Result<Vec<u8>, TezosXRuntimeError> {
        let contract = Contract::from_b58check(address_str).map_err(|e| {
            TezosXRuntimeError::ConversionError(format!(
                "Failed to parse address from string: {e}"
            ))
        })?;
        contract.to_bytes().map_err(|e| {
            TezosXRuntimeError::ConversionError(format!(
                "Failed to encode address to bytes: {e}"
            ))
        })
    }

    // Need to implement this only for IDE. Not needed in compilation or tests.
    #[cfg(feature = "testing")]
    fn get_balance(
        &self,
        _host: &mut impl StorageV1,
        _address: &[u8],
    ) -> Result<U256, TezosXRuntimeError> {
        unimplemented!("Use mocks if you are in tests")
    }

    // Need to implement this only for IDE. Not needed in compilation or tests.
    #[cfg(feature = "testing")]
    fn string_from_address(&self, _address: &[u8]) -> Result<String, TezosXRuntimeError> {
        unimplemented!("Use mocks if you are in tests")
    }
}

impl TezosRuntime {
    pub fn new(chain_id: ChainId) -> Self {
        Self(chain_id)
    }

    pub fn add_balance(
        host: &mut impl StorageV1,
        pub_key_hash: &PublicKeyHash,
        amount: U256,
    ) -> Result<(), TezosXRuntimeError> {
        let mut info = get_tezos_account_info_or_init(host, pub_key_hash)?;
        info.balance = info
            .balance
            .checked_add(amount)
            .ok_or(TezosXRuntimeError::Custom("Balance overflow".to_string()))?;
        set_tezos_account_info(host, pub_key_hash, info)
    }

    // Used for debug while we don't have our own originated account implementation.
    pub fn get_originated_account_balance(
        host: &impl StorageV1,
        kt1: &ContractKt1Hash,
    ) -> Result<U256, TezosXRuntimeError> {
        let context = TezosRuntimeContext::from_root(&ETHERLINK_SAFE_STORAGE_ROOT_PATH)?;
        let originated_account = context.originated_from_kt1(kt1)?;
        let balance = originated_account.balance(host)?;
        narith_to_u256(&balance)
    }
}

#[cfg(test)]
mod tests {
    use tezos_data_encoding::types::Narith;

    use super::*;

    fn make_success(storage: Option<Vec<u8>>) -> TransferSuccess {
        make_success_with_milligas(storage, 0)
    }

    fn make_success_with_milligas(
        storage: Option<Vec<u8>>,
        milligas: u64,
    ) -> TransferSuccess {
        TransferSuccess {
            storage,
            balance_updates: vec![],
            ticket_receipt: vec![],
            originated_contracts: vec![],
            consumed_milligas: Narith(milligas.into()),
            storage_size: Zarith(0.into()),
            paid_storage_size_diff: Zarith(0.into()),
            allocated_destination_contract: false,
            lazy_storage_diff: None,
            address_registry_diff: vec![],
        }
    }

    #[test]
    fn build_response_success() {
        let resp = build_response(Ok(make_success(Some(b"hello".to_vec())))).unwrap();
        assert_eq!(resp.status(), StatusCode::OK);
        assert_eq!(resp.body(), b"hello");
    }

    #[test]
    fn build_response_success_empty_body() {
        let resp = build_response(Ok(make_success(None))).unwrap();
        assert_eq!(resp.status(), StatusCode::OK);
        assert!(resp.body().is_empty());
    }

    #[test]
    fn build_response_bad_request() {
        let resp =
            build_response(Err(TezosXRuntimeError::BadRequest("invalid URL".into())))
                .unwrap();
        assert_eq!(resp.status(), StatusCode::BAD_REQUEST);
        assert!(String::from_utf8_lossy(resp.body()).contains("invalid URL"));
    }

    #[test]
    fn build_response_not_found() {
        let resp =
            build_response(Err(TezosXRuntimeError::NotFound("KT1 not found".into())))
                .unwrap();
        assert_eq!(resp.status(), StatusCode::NOT_FOUND);
        assert!(String::from_utf8_lossy(resp.body()).contains("KT1 not found"));
    }

    #[test]
    fn build_response_success_has_gas_consumed_header() {
        // consumed_milligas = 0 → reported as 0
        let resp = build_response(Ok(make_success(None))).unwrap();
        assert_eq!(
            resp.headers()
                .get(X_TEZOS_GAS_CONSUMED)
                .and_then(|v| v.to_str().ok()),
            Some("0")
        );
    }

    #[test]
    fn build_response_gas_consumed_reports_milligas() {
        // 5000 milligas → reported as 5000
        let resp = build_response(Ok(make_success_with_milligas(None, 5000))).unwrap();
        assert_eq!(
            resp.headers()
                .get(X_TEZOS_GAS_CONSUMED)
                .and_then(|v| v.to_str().ok()),
            Some("5000")
        );
    }

    #[test]
    fn build_response_error_has_no_gas_consumed_header() {
        let resp =
            build_response(Err(TezosXRuntimeError::BadRequest("err".into()))).unwrap();
        assert!(resp.headers().get(X_TEZOS_GAS_CONSUMED).is_none());
    }

    // ── RFC Example 2: EVM → Michelson (incoming CRAC receipt) ──────────
    //
    // When a CRAC enters Michelson, the Michelson block shows:
    //
    //   Top-level:
    //     source: tz1<Handler_M>
    //     destination: KT1<alias(E_0)>
    //     Internal op #0:
    //       sender: KT1<alias(E_1)>
    //       destination: KT1<M_1>
    //       amount: 50 tez
    //       entrypoint: swap
    //
    // `build_crac_receipt` constructs this structure and serialises it.
    // This test verifies the round-trip and the key structural properties.

    #[test]
    fn build_crac_receipt_top_level_source_is_handler() {
        use tezos_data_encoding::nom::NomReader;

        let handler_pkh = PublicKeyHash::from_b58check(MICHELSON_HANDLER_PKH).unwrap();
        // alias(E_0) — container destination of the top-level op
        let source_contract = Contract::Originated(
            ContractKt1Hash::from_b58check("KT18amZmM5W7qDWVt2pH6uj7sCEd3kbzLrHT")
                .unwrap(),
        );
        // alias(E_1) — sender of the first internal op
        let sender_contract = Contract::Originated(
            ContractKt1Hash::from_b58check("KT1GRAN26ni19mgd6xpL6tsH52LNnhKSQzP2")
                .unwrap(),
        );
        // M_1 — target Michelson contract
        let destination = Contract::Originated(
            ContractKt1Hash::from_b58check("KT18oDJJKXMKhfE1bSuAPGp92pYcwVDiqsPw")
                .unwrap(),
        );
        let amount = Narith(50_000_000u64.into()); // 50 tez in mutez
        let parameters = Parameters {
            entrypoint: mir::ast::Entrypoint::from_string_unchecked("swap".into()),
            value: mir::ast::micheline::Micheline::from(()).encode(),
        };
        let target = TransferTarget::from(TransferSuccess::default());

        let bytes = build_crac_receipt(
            &handler_pkh,
            &source_contract,
            &sender_contract,
            &amount,
            &destination,
            &parameters,
            target,
            vec![],
        )
        .expect("build_crac_receipt should succeed");

        assert!(!bytes.is_empty(), "receipt bytes must be non-empty");

        // Deserialise and verify the structure.
        let (remaining, decoded) =
            OperationDataAndMetadata::nom_read(&bytes).expect("deserialisation failed");
        assert!(remaining.is_empty(), "all bytes should be consumed");

        let OperationDataAndMetadata::OperationWithMetadata(batch) = decoded;
        assert_eq!(batch.operations.len(), 1, "one top-level operation");

        let op = &batch.operations[0];

        // Top-level source must be the handler implicit account.
        let ManagerOperationContent::Transaction(ref mgr_op) = op.content else {
            panic!("expected Transaction content");
        };
        assert_eq!(
            mgr_op.source, handler_pkh,
            "top-level source must be Handler_M"
        );

        // Top-level destination must be alias(E_0).
        assert_eq!(
            mgr_op.operation.destination, source_contract,
            "top-level destination must be alias(E_0)"
        );

        // Internal op #0: alias(E_1) → M_1
        let OperationResultSum::Transfer(ref result) = op.receipt else {
            panic!("expected Transfer receipt");
        };
        assert_eq!(
            result.internal_operation_results.len(),
            1,
            "one internal operation"
        );
        let InternalOperationSum::Transfer(ref internal) =
            result.internal_operation_results[0]
        else {
            panic!("expected internal Transfer");
        };
        assert_eq!(
            internal.sender, sender_contract,
            "internal sender must be alias(E_1)"
        );
        assert_eq!(
            internal.content.destination, destination,
            "internal destination must be M_1"
        );
        assert_eq!(
            internal.content.amount, amount,
            "internal amount must match"
        );
    }

    /// RFC Example 2 variant: when alias(E_0) == alias(E_1) (direct call,
    /// no intermediary), the container and caller are the same alias.
    #[test]
    fn build_crac_receipt_direct_caller_alias_equals_source() {
        let handler_pkh = PublicKeyHash::from_b58check(MICHELSON_HANDLER_PKH).unwrap();
        // E_0 calls gateway directly: alias(E_0) == alias(E_1)
        let alias = Contract::Originated(
            ContractKt1Hash::from_b58check("KT18amZmM5W7qDWVt2pH6uj7sCEd3kbzLrHT")
                .unwrap(),
        );
        let destination = Contract::Originated(
            ContractKt1Hash::from_b58check("KT18oDJJKXMKhfE1bSuAPGp92pYcwVDiqsPw")
                .unwrap(),
        );
        let amount = Narith(100_000_000u64.into());
        let parameters = Parameters {
            entrypoint: mir::ast::Entrypoint::default(),
            value: mir::ast::micheline::Micheline::from(()).encode(),
        };
        let target = TransferTarget::from(TransferSuccess::default());

        let bytes = build_crac_receipt(
            &handler_pkh,
            &alias, // source_contract = alias(E_0)
            &alias, // sender_contract = alias(E_1) = alias(E_0) when direct call
            &amount,
            &destination,
            &parameters,
            target,
            vec![],
        )
        .expect("build_crac_receipt should succeed");

        assert!(!bytes.is_empty());
    }
}
