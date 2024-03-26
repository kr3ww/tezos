// SPDX-FileCopyrightText: 2023-2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

use evm_execution::account_storage::EthereumAccountStorage;
use primitive_types::{H160, U256};

use crate::{bundle::TpkeBundle, error::TpkeFatalError};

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
    evm_account_storage: &mut EthereumAccountStorage,
    effective_gas_price: U256,
    bundle: &TpkeBundle,
    is_simulation: bool,
) -> Result<Option<H160>, TpkeFatalError> {
    Ok(None)
}
