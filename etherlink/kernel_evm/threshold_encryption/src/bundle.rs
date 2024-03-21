// SPDX-FileCopyrightText: 2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

use evm_execution::{account_storage::EthereumAccountStorage, handler::ExecutionOutcome};
use primitive_types::{H160, H256, U256};
use tezos_ethereum::{
    transaction::TransactionHash, tx_common::EthereumTransactionCommon,
};
use tezos_evm_logging::log;
use tezos_evm_logging::Level::Info;
use tezos_smart_rollup_host::runtime::Runtime;

use crate::{
    crypto::{chacha20_apply, combine_decryption_shares_unverified, keccak256},
    error::TpkeFatalError,
    store::{load_decryption_shares, load_pre_combined_key},
    TpkeBundle,
};

/// Overapproximation of a good case when there's no dispute between Bundler
/// and Sequencer. For a single encrypted transaction.
pub const FAST_PATH_TICKS: u64 = 2_210_000;
/// Overapproximation of a bad case when there is a dispute between Bundler
/// and Sequencer. For a single encrypted transaction.
pub const SLOW_PATH_TICKS: u64 = 1_024_000_000;

pub struct UnbundleResult {
    pub caller: H160,
    pub settlement_outcome: ExecutionOutcome,
    pub transaction: Option<(TransactionHash, EthereumTransactionCommon)>,
    pub gas_used: U256,
    pub estimated_ticks_used: u64,
}

pub fn unbundle<Host: Runtime>(
    host: &mut Host,
    evm_account_storage: &mut EthereumAccountStorage,
    bundle: &TpkeBundle,
    bundle_hash: H256,
) -> Result<UnbundleResult, TpkeFatalError> {
    let mut gas_used = U256::zero();
    let mut estimated_ticks_used = SLOW_PATH_TICKS;
    let mut payer_signature = Some(bundle.signature.clone());
    let pre_combined_key = load_pre_combined_key(host, &bundle_hash)?.unwrap_or_default();

    let key = if keccak256(&pre_combined_key) == bundle.key_hash {
        estimated_ticks_used = FAST_PATH_TICKS;
        pre_combined_key
    } else {
        log!(host, Info, "Key hash does not match pre-combined key");
        let decryption_shares = match load_decryption_shares(host, &bundle_hash)? {
            Some(dsh) => dsh.parse(),
            None => {
                let settlement_outcome = settle(host, evm_account_storage, None)?;
                return Ok(failure(settlement_outcome, gas_used, estimated_ticks_used));
            }
        };
        let combined_key = combine_decryption_shares_unverified(
            &decryption_shares,
            &bundle.encrypted_key.v,
        );
        if combined_key != pre_combined_key {
            payer_signature = None;
        }
        combined_key
    };

    if let Ok(tx_bytes) = chacha20_apply(&bundle.encrypted_tx, &key) {
        if keccak256(&tx_bytes) == bundle.tx_hash {
            if let Ok(transaction) = EthereumTransactionCommon::from_bytes(&tx_bytes) {
                let settlement_outcome =
                    settle(host, evm_account_storage, payer_signature)?;
                return Ok(success(
                    settlement_outcome,
                    bundle.tx_hash,
                    transaction,
                    gas_used,
                    estimated_ticks_used,
                ));
            } else {
                log!(host, Info, "Failed to parse Ethereum transaction");
            }
        } else {
            log!(host, Info, "Transaction hash mismatch");
        }
    } else {
        log!(host, Info, "Transaction decryption failed");
    }

    let settlement_outcome = settle(host, evm_account_storage, payer_signature)?;
    Ok(failure(settlement_outcome, gas_used, estimated_ticks_used))
}

fn failure(
    settlement_outcome: ExecutionOutcome,
    gas_used: U256,
    estimated_ticks_used: u64,
) -> UnbundleResult {
    UnbundleResult {
        caller: H160::zero(),
        settlement_outcome,
        transaction: None,
        gas_used,
        estimated_ticks_used,
    }
}

fn success(
    settlement_outcome: ExecutionOutcome,
    tx_hash: H256,
    transaction: EthereumTransactionCommon,
    gas_used: U256,
    estimated_ticks_used: u64,
) -> UnbundleResult {
    UnbundleResult {
        caller: H160::zero(),
        transaction: Some((tx_hash.0, transaction)),
        gas_used: gas_used + settlement_outcome.gas_used,
        estimated_ticks_used: estimated_ticks_used
            + settlement_outcome.estimated_ticks_used,
        settlement_outcome,
    }
}

fn settle(
    host: &mut impl Runtime,
    evm_account_storage: &mut EthereumAccountStorage,
    payer_signature: Option<Vec<u8>>,
) -> Result<ExecutionOutcome, TpkeFatalError> {
    // 1. If payer is specified, check the signature
    // 2. If signature invalid or payer's balance is not sufficient, reset payer
    // 3. If payer is unspecified, it's sequencer
    // 4. If sequencer's balance is not sufficient raise fatal error
    // 5. Payer sends tokens to all key holders and (if payer is not sequencer) to sequencer
    todo!()
}
