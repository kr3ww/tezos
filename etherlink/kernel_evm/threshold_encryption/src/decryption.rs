// SPDX-FileCopyrightText: 2023-2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

use evm_execution::{
    account_storage::{account_path, EthereumAccountStorage},
    EthereumError,
};
use itertools::Itertools;
use primitive_types::{H160, H256, U256};
use tezos_ethereum::{
    transaction::TransactionHash, tx_common::EthereumTransactionCommon,
};
use tezos_smart_rollup_host::runtime::Runtime;

use crate::{
    bundle::TpkeBundle,
    crypto::{chacha20_apply, combine_decryption_shares_unverified, keccak256},
    decryption_result::{DecryptionError, DecryptionResult},
    error::TpkeFatalError,
    store::{load_committee, load_decryption_shares, load_pre_combined_key},
};

/// Overapproximation of ticks for decrypting bundled transaction.
///
/// This is the optimistic scenario where sequencer provides correct
/// pre-combined key that matches the key hash provided by the bundler.
pub const TX_DECRYPTION_TICKS: u64 = 2_000_000;
pub const TX_DECRYPTION_GAS: u64 = 1;

/// Overapproximation of ticks for the fast dispute resolution.
///
/// This is the scenario where sequencer does not provide pre-combined key
/// and key holders do not provide decryption shares either.
/// That means the ciphertext is invalid or there is an attack we cannot
/// tolerate, be cannot know for sure.
pub const KEY_DECRYPTION_TICKS: u64 = 1_000_000;
pub const KEY_DECRYPTION_GAS: u64 = 1;

/// Overapproximation of ticks for a single dispute resolution iteration.
///
/// This is the scenario where sequencer provides invalid pre-combined key
/// while key holders provide enough decryption shares. During the dispute
/// resolution we try to decrypt the key using different combinations of
/// decryption shares.
pub const COMBINATION_TICKS: u64 = 1_000_000;
pub const COMBINATION_GAS: u64 = 1;

#[derive(Debug)]
pub struct ResourceMeter {
    pub allocated_ticks: u64,
    pub estimated_ticks_used: u64,
    pub gas_used: u64,
}

impl ResourceMeter {
    pub fn new(allocated_ticks: u64) -> Self {
        Self {
            allocated_ticks,
            estimated_ticks_used: 0,
            gas_used: 0,
        }
    }
}

impl ResourceMeter {
    pub fn try_allocate_ticks(&mut self, amount: u64) -> Result<(), DecryptionError> {
        if self.estimated_ticks_used + amount >= self.allocated_ticks {
            Err(DecryptionError::OutOfTicks)
        } else {
            self.estimated_ticks_used += amount;
            Ok(())
        }
    }

    pub fn consume_gas(&mut self, amount: u64) {
        self.gas_used += amount;
    }
}

fn decrypt_key(
    host: &impl Runtime,
    bundle: &TpkeBundle,
    bundle_hash: &H256,
    meter: &mut ResourceMeter,
) -> Result<Vec<u8>, DecryptionError> {
    meter.try_allocate_ticks(KEY_DECRYPTION_TICKS)?;

    let committee = load_committee(host, 0)?;
    let decryption_shares =
        load_decryption_shares(host, bundle_hash)?.unwrap_or_default();

    let mut combinations = decryption_shares
        .into_iter()
        .combinations(committee.decryption_threshold as usize);

    loop {
        match combinations.next() {
            // Either there's not enough shares (key holders deemed the tx invalid)
            // or bundler provided invalid key hash and we run out of combinations.
            // Bundler has to pay anyways.
            None => {
                meter.consume_gas(KEY_DECRYPTION_GAS);
                return Err(DecryptionError::OutOfCombinations);
            }
            Some(subset) => {
                meter.try_allocate_ticks(COMBINATION_TICKS)?;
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
    host: &impl Runtime,
    bundle: &TpkeBundle,
    bundle_hash: &H256,
    meter: &mut ResourceMeter,
) -> Result<(TransactionHash, EthereumTransactionCommon), DecryptionError> {
    meter.try_allocate_ticks(TX_DECRYPTION_TICKS)?;
    meter.consume_gas(TX_DECRYPTION_GAS);

    let pre_combined_key = load_pre_combined_key(host, bundle_hash)?.unwrap_or_default();
    let key = if keccak256(&pre_combined_key) == bundle.key_hash {
        pre_combined_key
    } else {
        decrypt_key(host, bundle, bundle_hash, meter)?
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
    bundle_hash: &H256,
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
        Ok((tx_hash, inner_tx)) => DecryptionResult::success(
            meter.gas_used,
            meter.estimated_ticks_used,
            tx_hash,
            inner_tx,
        ),
    };

    // At this point bundler has to have enough funds to cover gas costs of the worst scenario.
    if let Some(mut payer) = evm_account_storage.get(host, &account_path(&bundler)?)? {
        let amount = U256::from(res.execution_outcome.gas_used)
            .checked_mul(effective_gas_price)
            .ok_or(EthereumError::GasPaymentOverflow)?;

        if payer.balance_remove(host, amount)? {
            return Ok(res);
        }
    }

    // This should not happen unless the validation bypassed this bundle for some reason.
    Err(TpkeFatalError::NotEnoughFunds)
}

#[cfg(test)]
mod tests {
    use primitive_types::H256;
    use tezos_smart_rollup_mock::MockHost;

    use crate::{
        decryption::{COMBINATION_TICKS, KEY_DECRYPTION_TICKS, TX_DECRYPTION_TICKS},
        store::{save_committee, save_decryption_shares, save_pre_combined_key},
        test_utils::{bundle_transaction, decrypt_shares, dummy_transaction, keygen},
    };

    use super::{decrypt_key, decrypt_transaction, ResourceMeter};

    #[test]
    fn test_decrypt_key() {
        let mut host = MockHost::default();
        let chacha_key = [2u8; 32];
        let bundle_hash = H256([0u8; 32]);

        // Generate committee and keys
        let (committee, sks) = keygen(4, 7);
        save_committee(&mut host, 0, &committee).unwrap();

        // Create bundle
        let mpk = sks.public_keys().public_key();
        let tx = dummy_transaction();
        let (bundle, ciphertext) = bundle_transaction(tx, &mpk, &chacha_key, false);

        // Decrypt & save shares
        let (decryption_shares, _) = decrypt_shares(&ciphertext, &sks, committee.size());
        save_decryption_shares(&mut host, &bundle_hash, decryption_shares).unwrap();

        // Decrypt the key
        let mut meter = ResourceMeter::new(11_000_000_000);
        let key = decrypt_key(&mut host, &bundle, &bundle_hash, &mut meter).unwrap();

        // Expect dummy key
        assert_eq!(key, chacha_key.to_vec());
        assert_eq!(
            meter.estimated_ticks_used,
            KEY_DECRYPTION_TICKS + COMBINATION_TICKS
        )
    }

    #[test]
    fn test_decrypt_transaction() {
        let mut host = MockHost::default();
        let chacha_key = [2u8; 32];

        // Generate committee and keys
        let (committee, sks) = keygen(4, 7);
        save_committee(&mut host, 0, &committee).unwrap();

        // Create bundle
        let mpk = sks.public_keys().public_key();
        let tx = dummy_transaction();
        let (bundle, _) = bundle_transaction(tx.clone(), &mpk, &chacha_key, false);

        // Save pre-combined key
        save_pre_combined_key(&mut host, &bundle.hash(), &chacha_key).unwrap();

        // Decrypt transaction
        let mut meter = ResourceMeter::new(11_000_000_000);
        let (_, res) =
            decrypt_transaction(&host, &bundle, &bundle.hash(), &mut meter).unwrap();

        // Expect dummy tx
        assert_eq!(tx, res);
        assert_eq!(meter.estimated_ticks_used, TX_DECRYPTION_TICKS);
    }
}
