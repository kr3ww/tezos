// SPDX-FileCopyrightText: 2023-2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

use std::borrow::Cow;

use evm::{ExitError, ExitReason, ExitSucceed};
use evm_execution::handler::{ExecutionOutcome, ExtendedExitReason};
use tezos_ethereum::{
    transaction::TransactionHash, tx_common::EthereumTransactionCommon,
};

use crate::error::TpkeFatalError;

#[derive(Debug, thiserror::Error)]
pub enum DecryptionError {
    #[error(transparent)]
    Fatal(#[from] TpkeFatalError),
    #[error("Out of ticks")]
    OutOfTicks,
    #[error("None of the decryption shares combination matches provided key hash")]
    OutOfCombinations,
    #[error("No key shares provided, ciphertext is likely to be invalid")]
    CiphertextInvalid,
    #[error("Failed to decode inner transaction: unparsable")]
    TransactionDecode,
    #[error("Transaction hash does not match the one provided in the bundle")]
    TransactionHashMismatch,
    #[error("Failed to decrypt transaction: probably incorrect ChaCha key")]
    TransactionDecryption,
    #[error("Failed to load committee for epoch {0}")]
    CommitteeUndefined(u32),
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

    pub fn success(
        gas_used: u64,
        estimated_ticks_used: u64,
        tx_hash: TransactionHash,
        inner_tx: EthereumTransactionCommon,
    ) -> Self {
        Self {
            execution_outcome: ExecutionOutcome {
                gas_used,
                estimated_ticks_used,
                is_success: true,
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
