// SPDX-FileCopyrightText: 2023-2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

use std::borrow::Cow;

use evm::{ExitError, ExitReason, ExitSucceed};
use evm_execution::{
    account_storage::{account_path, EthereumAccountStorage},
    handler::{ExecutionOutcome, ExtendedExitReason},
    EthereumError,
};
use primitive_types::{H160, H256, U256};
use tezos_ethereum::{
    transaction::TransactionHash, tx_common::EthereumTransactionCommon,
};
use tezos_evm_logging::{log, Level::Info};
use tezos_smart_rollup_host::runtime::Runtime;

use crate::{
    bundle::TpkeBundle,
    crypto::{chacha20_apply, combine_decryption_shares_unverified, keccak256},
    decryption_shares::TpkeCombinator,
    error::TpkeFatalError,
    resource_meter::ResourceMeter,
    store::{load_committee, load_decryption_shares, load_pre_combined_key},
};

pub const DECRYPTION_TICKS: u64 = 30_000_000;
pub const DECRYPTION_GAS: u64 = 300_000;

pub const COMBINATION_TICKS: u64 = 1_000_000;
pub const COMBINATION_GAS: u64 = 100_000;

#[derive(Debug, thiserror::Error)]
pub enum DecryptionError {
    #[error(transparent)]
    Fatal(#[from] TpkeFatalError),
    #[error("Out of ticks")]
    OutOfTicks,
    #[error("None of the decryption shares combination matches provided key hash")]
    OutOfCombinations,
    #[error("Failed to decode inner transaction: unparsable")]
    TransactionDecode,
    #[error("Transaction hash does not match the one provided in the bundle")]
    TransactionHashMismatch,
    #[error("Failed to decrypt transaction: probably incorrect ChaCha key")]
    TransactionDecryption,
}

#[derive(Debug)]
pub struct DecryptionResult {
    pub execution_outcome: ExecutionOutcome,
    pub inner_transaction: Option<(TransactionHash, EthereumTransactionCommon)>,
}

impl DecryptionResult {
    pub fn out_of_ticks(gas_used: u64, estimated_ticks_used: u64) -> Self {
        Self {
            execution_outcome: ExecutionOutcome {
                gas_used,
                estimated_ticks_used,
                is_success: false,
                reason: ExtendedExitReason::OutOfTicks,
                new_address: None,
                logs: vec![],
                result: None,
                withdrawals: vec![],
            },
            inner_transaction: None,
        }
    }

    pub fn failed_to_decrypt(
        gas_used: u64,
        estimated_ticks_used: u64,
        reason: String,
    ) -> Self {
        Self {
            execution_outcome: ExecutionOutcome {
                gas_used,
                estimated_ticks_used,
                is_success: false,
                reason: ExtendedExitReason::Exit(ExitReason::Error(ExitError::Other(
                    Cow::from(reason),
                ))),
                new_address: None,
                logs: vec![],
                result: None,
                withdrawals: vec![],
            },
            inner_transaction: None,
        }
    }

    pub fn yield_transaction(
        gas_used: u64,
        estimated_ticks_used: u64,
        tx_hash: TransactionHash,
        inner_tx: EthereumTransactionCommon,
    ) -> Self {
        Self {
            execution_outcome: ExecutionOutcome {
                gas_used,
                estimated_ticks_used,
                is_success: false,
                reason: ExtendedExitReason::Exit(ExitReason::Succeed(
                    ExitSucceed::Returned,
                )),
                new_address: None,
                logs: vec![],
                result: Some(tx_hash.to_vec()),
                withdrawals: vec![],
            },
            inner_transaction: Some((tx_hash, inner_tx)),
        }
    }
}

fn decrypt_key(
    host: &mut impl Runtime,
    bundle: &TpkeBundle,
    bundle_hash: &H256,
    meter: &mut ResourceMeter,
) -> Result<Vec<u8>, DecryptionError> {
    log!(host, Info, "Key hash does not match pre-combined key");

    let committee = load_committee(host, 0)?;
    let decryption_shares =
        load_decryption_shares(host, bundle_hash)?.unwrap_or_default();

    let mut combinator =
        TpkeCombinator::new(decryption_shares, committee.decryption_threshold as usize);

    loop {
        meter.try_allocate_ticks(COMBINATION_TICKS)?;
        match combinator.next() {
            // Either there's not enough shares (key holders deemed the tx invalid)
            // or bundler provided invalid key hash and we run out of combinations.
            // Bundler has to pay anyways.
            None => return Err(DecryptionError::OutOfCombinations),
            Some(subset) => {
                let combined_key = combine_decryption_shares_unverified(
                    &subset,
                    &bundle.encrypted_key.v,
                );
                if keccak256(&combined_key) == bundle.key_hash {
                    // Sequencer provided incorrect pre-combined key, so we repay gas spent
                    return Ok(combined_key);
                } else {
                    meter.consume_gas(COMBINATION_GAS);
                }
            }
        }
    }
}

fn decrypt_transaction(
    host: &mut impl Runtime,
    bundle: &TpkeBundle,
    bundle_hash: H256,
    meter: &mut ResourceMeter,
) -> Result<(TransactionHash, EthereumTransactionCommon), DecryptionError> {
    meter.try_allocate_ticks(DECRYPTION_TICKS)?;
    meter.consume_gas(DECRYPTION_GAS);

    let pre_combined_key = load_pre_combined_key(host, &bundle_hash)?.unwrap_or_default();
    let key = if keccak256(&pre_combined_key) == bundle.key_hash {
        pre_combined_key
    } else {
        decrypt_key(host, bundle, &bundle_hash, meter)?
    };

    if let Ok(tx_bytes) = chacha20_apply(&bundle.encrypted_tx, &key) {
        if keccak256(&tx_bytes) == bundle.tx_hash {
            if let Ok(transaction) = EthereumTransactionCommon::from_bytes(&tx_bytes) {
                Ok((bundle.tx_hash.0, transaction))
            } else {
                Err(DecryptionError::TransactionDecode)
            }
        } else {
            Err(DecryptionError::TransactionHashMismatch)
        }
    } else {
        Err(DecryptionError::TransactionDecryption)
    }
}

pub fn decrypt_bundle(
    host: &mut impl Runtime,
    evm_account_storage: &mut EthereumAccountStorage,
    effective_gas_price: U256,
    bundle: &TpkeBundle,
    bundle_hash: H256,
    bundler: H160,
    allocated_ticks: u64,
) -> Result<DecryptionResult, TpkeFatalError> {
    let mut meter = ResourceMeter::new(allocated_ticks);
    let res = match decrypt_transaction(host, bundle, bundle_hash, &mut meter) {
        Err(DecryptionError::Fatal(err)) => return Err(err),
        Err(DecryptionError::OutOfTicks) => {
            return Ok(DecryptionResult::out_of_ticks(
                meter.gas_used,
                meter.estimated_ticks_used,
            ))
        }
        Err(err) => DecryptionResult::failed_to_decrypt(
            meter.gas_used,
            meter.estimated_ticks_used,
            err.to_string(),
        ),
        Ok((tx_hash, inner_tx)) => DecryptionResult::yield_transaction(
            meter.gas_used,
            meter.estimated_ticks_used,
            tx_hash,
            inner_tx,
        ),
    };

    if let Some(mut payer) = evm_account_storage.get(host, &account_path(&bundler)?)? {
        let amount = U256::from(res.execution_outcome.gas_used)
            .checked_mul(effective_gas_price)
            .ok_or(EthereumError::GasPaymentOverflow)?;

        if payer.balance_remove(host, amount)? {
            payer.increment_nonce(host)?;
            return Ok(res);
        }
    }

    // This should not happen unless the validation bypassed this bundle for some reason.
    Err(TpkeFatalError::NotEnoughFunds)
}
