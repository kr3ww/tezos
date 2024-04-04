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
use tezos_evm_logging::{log, Level::Debug};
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

/// Overapproximation of ticks for checking that a single decryption
/// share belongs to G1 group.
///
/// This is the scenario where sequencer does not provide pre-combined key
/// and key holders do not provide decryption shares either.
/// That means the ciphertext is invalid or there is an attack we cannot
/// tolerate, be cannot know for sure.
pub const G1_POINT_CHECK_TICKS: u64 = 60_000_000;
pub const G1_POINT_CHECK_GAS: u64 = 1;

/// Overapproximation of ticks for a single multiply-add step in
/// Lagrange interpolation.
///
/// This is the scenario where sequencer provides invalid pre-combined key
/// while key holders provide enough decryption shares. During the dispute
/// resolution we try to decrypt the key using different combinations of
/// decryption shares.
pub const G1_MULT_ADD_TICKS: u64 = 100_000_000;
pub const G1_MULT_ADD_GAS: u64 = 1;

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

    pub fn repay_gas(&mut self, amount: u64) {
        self.gas_used -= amount;
    }
}

fn decrypt_key(
    host: &impl Runtime,
    bundle: &TpkeBundle,
    bundle_hash: &H256,
    meter: &mut ResourceMeter,
) -> Result<Vec<u8>, DecryptionError> {
    log!(
        host,
        Debug,
        "Decrypt key: {} (resolving dispute)",
        bundle.key_hash
    );
    let committee =
        load_committee(host, 0)?.ok_or_else(|| DecryptionError::CommitteeUndefined(0))?;
    let decryption_shares =
        load_decryption_shares(host, bundle_hash)?.unwrap_or_default();
    if decryption_shares.len() < committee.decryption_threshold as usize {
        return Err(DecryptionError::CiphertextInvalid);
    }

    let num_shares = decryption_shares.len() as u64;
    meter.try_allocate_ticks(G1_POINT_CHECK_TICKS * num_shares)?;
    log!(
        host,
        Debug,
        "Decrypt key: checking that decryption shares belong to G1"
    );

    let num_poly_terms = committee.decryption_threshold as u64;
    let mut combinations = decryption_shares
        .into_iter()
        .combinations(num_poly_terms as usize)
        .enumerate();

    loop {
        match combinations.next() {
            // Either there's not enough shares (key holders deemed the tx invalid)
            // or bundler provided invalid key hash and we run out of combinations.
            // Bundler has to pay anyways.
            None => {
                meter.consume_gas(G1_POINT_CHECK_GAS * num_shares);
                return Err(DecryptionError::OutOfCombinations);
            }
            Some((i, subset)) => {
                log!(host, Debug, "Decrypt key: trying combination #{}", i);
                meter.try_allocate_ticks(G1_MULT_ADD_TICKS * num_poly_terms)?;
                let combined_key = combine_decryption_shares_unverified(
                    &subset,
                    &bundle.encrypted_key.v,
                );
                if keccak256(&combined_key) == bundle.key_hash {
                    log!(
                        host,
                        Debug,
                        "Decrypt key: combination #{} matches the key hash",
                        i
                    );
                    // Sequencer provided incorrect pre-combined key, so we repay gas spent
                    meter.repay_gas((i as u64) * G1_MULT_ADD_GAS * num_poly_terms);
                    return Ok(combined_key);
                } else {
                    meter.consume_gas(G1_MULT_ADD_GAS * num_poly_terms);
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
    log!(host, Debug, "Decrypt transaction: {}", bundle.tx_hash);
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
    log!(host, Debug, "Decrypt bundle: {}", bundle_hash);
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
        decryption::{G1_MULT_ADD_TICKS, G1_POINT_CHECK_TICKS, TX_DECRYPTION_TICKS},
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
        let (committee, sks) = keygen(4, 5, 7);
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
            G1_POINT_CHECK_TICKS + G1_MULT_ADD_TICKS
        )
    }

    #[test]
    fn test_decrypt_transaction() {
        let mut host = MockHost::default();
        let chacha_key = [2u8; 32];

        // Generate committee and keys
        let (committee, sks) = keygen(4, 5, 7);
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
