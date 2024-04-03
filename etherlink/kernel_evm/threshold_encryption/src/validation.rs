// SPDX-FileCopyrightText: 2023-2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

use evm_execution::{
    account_storage::{account_path, EthereumAccountStorage},
    EthereumError,
};
use libsecp256k1::PublicKey;
use primitive_types::{H160, U256};
use sha2::Digest;
use sha3::Keccak256;
use tezos_evm_logging::{log, Level::Debug};
use tezos_smart_rollup_host::runtime::Runtime;

use crate::{
    bundle::TpkeBundle,
    decryption::{G1_MULT_ADD_GAS, G1_POINT_CHECK_GAS, TX_DECRYPTION_GAS},
    error::TpkeFatalError,
    store::load_committee,
};

pub const MAX_BUNDLES_PER_ACCOUNT_PER_BLOCK: usize = 100;

/// Partially validate encrypted bundle.
///
/// This check is only to prevent spam attacks, we do not verify ciphertext
/// as it is very costly, at least in the runtime (can do during the simulation).
///
/// Here we validate the signature and make sure the bundler has enough funds
/// to pay for the decryption. Note that during the simulation an ephemeral state
/// is used hence it's not possible to know how many bundled transactions are there
/// in total. For regular transactions a "single operation per block" limitation is
/// used to mitigate this. In our case we do an overapproximation, that is, ensure
/// that bundler has enough funds to pay for N bundles instead of a single one.
pub fn validate_bundle(
    host: &impl Runtime,
    evm_account_storage: &mut EthereumAccountStorage,
    effective_gas_price: U256,
    bundle: &TpkeBundle,
    is_simulation: bool,
) -> Result<Option<H160>, TpkeFatalError> {
    log!(host, Debug, "Validate bundle: check if transaction signature is valid and recover the account address");
    let address = match bundle.verify_recover() {
        Ok(public_key) => public_key_to_h160(public_key),
        Err(err) => {
            log!(host, Debug, "Invalid bundle signature: {}", err);
            return Ok(None);
        }
    };

    log!(host, Debug, "Validate bundle: check if account exists and there are enough funds to cover for the fees");
    if let Some(account) = evm_account_storage.get(host, &account_path(&address)?)? {
        let Some(committee) = load_committee(host, 0)? else {
            log!(host, Debug, "Failed to load committee for epoch: {}", 0);
            return Ok(None);
        };

        let max_gas_per_bundle = TX_DECRYPTION_GAS
            + G1_POINT_CHECK_GAS
            + committee.num_dsh_combinations() * G1_MULT_ADD_GAS;
        let mut required_balance = effective_gas_price
            .checked_mul(max_gas_per_bundle.into())
            .ok_or(EthereumError::GasPaymentOverflow)?;

        if is_simulation {
            log!(host, Debug, "Validate bundle: simulation mode");
            required_balance = required_balance
                .checked_mul(MAX_BUNDLES_PER_ACCOUNT_PER_BLOCK.into())
                .ok_or(EthereumError::GasPaymentOverflow)?;
        }

        let balance = account.balance(host)?;
        if balance < required_balance {
            log!(
                host,
                Debug,
                "Bundler's balance is not sufficient: {} < {}",
                balance,
                required_balance
            );
            return Ok(None);
        }
    } else {
        log!(host, Debug, "Bundler's account does not exist: {}", address);
        return Ok(None);
    }

    Ok(Some(address))
}

pub fn public_key_to_h160(public_key: PublicKey) -> H160 {
    let pk_bytes = &public_key.serialize()[1..];
    let pk_digest = Keccak256::digest(pk_bytes);
    let value: [u8; 20] = pk_digest.as_slice()[12..]
        .try_into()
        .expect("Keccak256 output must be 32 bytes");
    H160(value)
}
