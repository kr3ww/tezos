// SPDX-FileCopyrightText: 2022-2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

//! TPKE precompiled contract.
//!
//! Decrypts, validates, and yields bundled transactions.

use std::{
    borrow::Cow,
    collections::BTreeMap,
    ops::{AddAssign, Div, Mul, Sub},
};

use blsttc::{G1Affine, G2Affine, G1Projective, Fr};
use chacha20::{
    cipher::{errors::LoopError, NewCipher, StreamCipher},
    ChaCha20, Key, Nonce,
};
use evm::{
    executor::stack::PrecompileFailure, Context, ExitError, ExitFatal, ExitReason,
    ExitRevert, ExitSucceed, Transfer,
};
use tezos_smart_rollup_host::{
    path::{concat, OwnedPath, PathError, RefPath},
    runtime::{Runtime, RuntimeError},
};
use primitive_types::H256;
use rlp::DecoderError;
use sha3::{Digest, Keccak256};
use tezos_crypto_rs::blake2b::Blake2bError;
use tezos_ethereum::tx_common::EthereumTransactionCommon;
use tezos_evm_logging::log;
use tezos_evm_logging::Level::{Error, Info};

use evm_execution::{
    abi::bytes_parameter, fail_if_too_much, handler::EvmHandler,
    precompiles::PrecompileOutcome, EthereumError,
};

/// TPKE precompiled contract address
pub const TPKE_PRECOMPILE_ADDRESS: &str = "ff00000000000000000000000000000000000002";
/// Overapproximation of a good case when there's no dispute between Bundler
/// and Sequencer. For a single encrypted transaction.
pub const FAST_PATH_TICKS: u64 = 2_210_000;
/// Overapproximation of a bad case when there is a dispute between Bundler
/// and Sequencer. For a single encrypted transaction.
pub const SLOW_PATH_TICKS: u64 = 1_024_000_000;
/// Method signature for `unbundle(bytes)`
pub const UNBUNDLE_SHORT_METHOD_SIG: [u8; 4] = [85, 61, 81, 177];

/// ABI decode precompile call: unbundle(bytes,bytes,u256)
pub(crate) fn abi_decode_bundled_tx(
    input: &[u8],
) -> Result<BundledTransaction, TpkeError> {
    if input.len() < 4 {
        return Err(TpkeError::AbiDecode("method sig"));
    }

    let bundle_hash = keccak256(input);
    let (method_sig, input_data) = input.split_at(4);

    match method_sig {
        _ if method_sig == &UNBUNDLE_SHORT_METHOD_SIG => {
            let encrypted_tx =
                bytes_parameter(input_data, 0).ok_or(TpkeError::AbiDecode("encrypted tx"))?;
            let encrypted_key =
                bytes_parameter(input_data, 1).ok_or(TpkeError::AbiDecode("encrypted key"))?;
            if encrypted_key.len() != TPKE_CIPHERTEXT_LEN {
                return Err(TpkeError::InvalidEncryptedSymKeyLen(encrypted_key.len()));
            }
            let key_hash = h256_parameter(input_data, 3).ok_or(TpkeError::AbiDecode("key hash"))?;
            Ok(BundledTransaction {
                bundle_hash,
                encrypted_tx: encrypted_tx.to_vec(),
                encrypted_key: encrypted_key.to_vec(),
                key_hash,
            })
        }
        _ => Err(TpkeError::AbiDecode("unsupported")),
    }
}

/// Precompile business logic
pub(crate) fn unbundle_transaction(
    host: &impl Runtime,
    input: &[u8],
    estimated_ticks: &mut u64,
) -> Result<Vec<u8>, TpkeError> {
    log!(
        host,
        Info,
        "1. ABI decode bundled transaction from calldata ..."
    );
    let BundledTransaction {
        bundle_hash,
        encrypted_tx,
        encrypted_key,
        key_hash,
    } = abi_decode_bundled_tx(input)?;

    log!(host, Info, "2. Try to get a pre-combined key ...");
    let sym_key = match read_pre_combined_key(host, &bundle_hash) {
        Ok(pre_combined_key) => {
            if keccak256(&pre_combined_key) == key_hash {
                log!(host, Info, "3a. Key hash matches pre-combined key!");
                *estimated_ticks = FAST_PATH_TICKS;
                pre_combined_key
            } else {
                log!(
                    host,
                    Info,
                    "3b. Key hash mismatch, re-combining to decide who's gonna pay ..."
                );
                let decryption_shares = read_decryption_shares(host, &bundle_hash)?;
                let combined_key = combine_decryption_shares(host, decryption_shares, &encrypted_key)?;
                if pre_combined_key == combined_key {
                    log!(host, Info, "Sequencer provided valid key, bundler pays");
                    // handler.record_cost(combine cost)
                } else if keccak256(&combined_key) == key_hash {
                    log!(
                        host,
                        Info,
                        "Bundler provided valid key hash, sequencer pays"
                    );
                } else {
                    log!(
                        host,
                        Info,
                        "Neither party provided valid data (?), both pay"
                    );
                    // handler.record_cost(combine / 2)
                }
                combined_key
            }
        }
        Err(TpkeError::NoPreCombinedKey(_)) => {
            log!(
                host,
                Info,
                "3c. No pre-combined key provided, combining (sequencer pays) ..."
            );
            let decryption_shares = read_decryption_shares(host, &bundle_hash)?;
            combine_decryption_shares(host, decryption_shares, &encrypted_key)?
        }
        Err(err) => return Err(err),
    };

    log!(
        host,
        Info,
        "4. Decrypt transaction using combined key and user-provided nonce ..."
    );
    let tx_bytes = chacha20_apply(&encrypted_tx, &sym_key, &nonce)?;

    log!(
        host,
        Info,
        "5. Ensure we can parse Ethereum transaction from the decrypted bytes ..."
    );
    let _ = EthereumTransactionCommon::from_bytes(&tx_bytes)
        .map_err(TpkeError::BundledTransactionDecode)?;

    Ok(tx_bytes)
}

pub fn tpke_precompile<Host: Runtime>(
    handler: &mut EvmHandler<Host>,
    input: &[u8],
    _context: &Context,
    _is_static: bool,
    _transfer: Option<Transfer>,
) -> Result<PrecompileOutcome, EthereumError> {
    log!(handler.borrow_host(), Info, "Calling TPKE precompile");
    let mut estimated_ticks = fail_if_too_much!(SLOW_PATH_TICKS, handler);

    match unbundle_transaction(handler.borrow_host(), input, &mut estimated_ticks) {
        // TODO(benchmark): handler.record_cost(general cost)
        Ok(output) => Ok(PrecompileOutcome {
            estimated_ticks,
            exit_status: ExitReason::Succeed(ExitSucceed::Returned),
            output,
            withdrawals: vec![],
        }),
        Err(err) => {
            if err.is_bundler_fault() {
                // TODO(benchmark): handler.record_cost(general cost)
                log!(
                    handler.borrow_host(),
                    Info,
                    "TPKE execution failed (bundler's fault): {}",
                    err
                );
                Ok(PrecompileOutcome {
                    estimated_ticks,
                    exit_status: ExitReason::Error(ExitError::Other(Cow::from(
                        err.to_string(),
                    ))),
                    output: vec![],
                    withdrawals: vec![],
                })
            } else if err.is_sequencer_fault() {
                log!(
                    handler.borrow_host(),
                    Info,
                    "TPKE execution reverted (sequencer's fault): {}",
                    err
                );
                Ok(PrecompileOutcome {
                    estimated_ticks,
                    exit_status: ExitReason::Revert(ExitRevert::Reverted),
                    output: vec![],
                    withdrawals: vec![],
                })
            } else {
                log!(
                    handler.borrow_host(),
                    Error,
                    "TPKE precompile failed: {}",
                    err
                );
                Err(EthereumError::PrecompileFailed(PrecompileFailure::Fatal {
                    exit_status: ExitFatal::Other(Cow::from(err.to_string())),
                }))
            }
        }
    }
}
