// SPDX-FileCopyrightText: 2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

use evm::ExitReason;
use evm_execution::{
    account_storage::EthereumAccountStorage,
    handler::{ExecutionOutcome, ExtendedExitReason},
};
use libsecp256k1::Message;
use primitive_types::{H160, H256, U256};
use rlp::{RlpDecodable, RlpEncodable};
use tezos_ethereum::{
    transaction::TransactionHash, tx_common::{EthereumTransactionCommon, SigError}, tx_signature::TxSignature,
};
use tezos_evm_logging::log;
use tezos_evm_logging::Level::Info;
use tezos_smart_rollup_host::runtime::Runtime;

use crate::{
    committee::TpkeCommittee,
    crypto::{chacha20_apply, combine_decryption_shares_unverified, keccak256},
    decryption_shares::TpkeCombinator,
    error::TpkeFatalError,
    store::{load_committee, load_decryption_shares, load_pre_combined_key},
};

/// Overapproximation of a good case when there's no dispute between Bundler
/// and Sequencer. For a single encrypted transaction.
pub const FAST_PATH_TICKS: u64 = 2_210_000;
/// Overapproximation of a bad case when there is a dispute between Bundler
/// and Sequencer. For a single encrypted transaction.
pub const SLOW_PATH_TICKS: u64 = 1_024_000_000;

#[derive(Debug, PartialEq, Clone, RlpEncodable, RlpDecodable)]
pub struct TpkeBundle {
    pub encrypted_tx: Vec<u8>,
    pub encrypted_key: TpkeCiphertext,
    pub tx_hash: H256,
    pub key_hash: H256,
    pub signature: Option<TxSignature>,
}

/// Ciphertext (U, V, W)
#[derive(Debug, PartialEq, Clone, RlpEncodable, RlpDecodable)]
pub struct TpkeCiphertext {
    /// U: G1, compressed form
    pub u: Vec<u8>,
    /// V: encrypted payload
    pub v: Vec<u8>,
    /// W: G2, compressed form
    pub w: Vec<u8>,
}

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
    let mut payer_signature = bundle.signature.clone();

    let committee = load_committee(host, 0)?;
    let pre_combined_key = load_pre_combined_key(host, &bundle_hash)?.unwrap_or_default();

    let key = if keccak256(&pre_combined_key) == bundle.key_hash {
        estimated_ticks_used = FAST_PATH_TICKS;
        pre_combined_key
    } else {
        log!(host, Info, "Key hash does not match pre-combined key");
        let decryption_shares =
            load_decryption_shares(host, &bundle_hash)?.unwrap_or_default();
        let mut combinator = TpkeCombinator::new(
            decryption_shares,
            committee.decryption_threshold as usize,
        );
        loop {
            match combinator.next() {
                // Either there's not enough shares (key holders deemed the tx invalid)
                // or bundler provided invalid key hash and we run out of combinations.
                // Bundler has to pay anyways.
                None => {
                    log!(host, Info, "No suitable decryption shares combinations");
                    return Ok(UnbundleResult::failed_to_decrypt(
                        settle(host, evm_account_storage, payer_signature, committee)?,
                        gas_used,
                        estimated_ticks_used,
                    ));
                }
                Some(subset) => {
                    let combined_key = combine_decryption_shares_unverified(
                        &subset,
                        &bundle.encrypted_key.v,
                    );
                    if keccak256(&combined_key) == bundle.key_hash {
                        // Sequencer provided incorrect pre-combined key, so it pays all the fees now
                        payer_signature = None;
                        break combined_key;
                    }
                }
            }
        }
    };

    if let Ok(tx_bytes) = chacha20_apply(&bundle.encrypted_tx, &key) {
        if keccak256(&tx_bytes) == bundle.tx_hash {
            if let Ok(transaction) = EthereumTransactionCommon::from_bytes(&tx_bytes) {
                return Ok(UnbundleResult::yield_transaction(
                    settle(host, evm_account_storage, payer_signature, committee)?,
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

    Ok(UnbundleResult::failed_to_decrypt(
        settle(host, evm_account_storage, payer_signature, committee)?,
        gas_used,
        estimated_ticks_used,
    ))
}

impl UnbundleResult {
    pub fn failed_to_decrypt(
        settlement_outcome: ExecutionOutcome,
        gas_used: U256,
        estimated_ticks_used: u64,
    ) -> Self {
        UnbundleResult {
            caller: H160::zero(),
            transaction: None,
            gas_used: gas_used + settlement_outcome.gas_used,
            estimated_ticks_used: estimated_ticks_used
                + settlement_outcome.estimated_ticks_used,
            settlement_outcome,
        }
    }

    pub fn yield_transaction(
        settlement_outcome: ExecutionOutcome,
        tx_hash: H256,
        transaction: EthereumTransactionCommon,
        gas_used: U256,
        estimated_ticks_used: u64,
    ) -> Self {
        UnbundleResult {
            caller: H160::zero(),
            transaction: Some((tx_hash.0, transaction)),
            gas_used: gas_used + settlement_outcome.gas_used,
            estimated_ticks_used: estimated_ticks_used
                + settlement_outcome.estimated_ticks_used,
            settlement_outcome,
        }
    }
}

fn settle(
    host: &mut impl Runtime,
    evm_account_storage: &mut EthereumAccountStorage,
    payer_signature: Option<TxSignature>,
    committee: TpkeCommittee,
) -> Result<ExecutionOutcome, TpkeFatalError> {
    // TODO:
    // 1. If payer is specified, check the signature
    // 2. If signature invalid or payer's balance is not sufficient, reset payer
    // 3. If payer is unspecified, it's sequencer
    // 4. If sequencer's balance is not sufficient raise fatal error
    // 5. Payer sends tokens to all key holders and (if payer is not sequencer) to sequencer
    Ok(ExecutionOutcome {
        gas_used: 0,
        is_success: true,
        reason: ExtendedExitReason::Exit(ExitReason::Succeed(evm::ExitSucceed::Stopped)),
        new_address: None,
        logs: vec![],
        result: None,
        withdrawals: vec![],
        estimated_ticks_used: 0,
    })
}

impl TpkeBundle {
    pub fn sign(&self, string_sk: String) -> Result<Self, SigError> {
        let to_sign = Self {
            signature: None,
            ..self.clone()
        };

        let msg = Message::parse(&to_sign.hash().0);
        let signature = TxSignature::sign(&msg, string_sk)?;

        Ok(Self {
            signature: Some(signature),
            ..self.clone()
        })
    }

    pub fn hash(&self) -> H256 {
        keccak256(rlp::encode(self).to_vec().as_slice())
    }
}
