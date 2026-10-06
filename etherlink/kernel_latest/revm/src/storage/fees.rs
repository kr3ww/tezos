// SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>
//
// SPDX-License-Identifier: MIT

//! Fee storage of the EVM ledger.

use revm::primitives::U256;
use tezos_smart_rollup_host::{path::RefPath, storage::StorageV1};
use tezos_smart_rollup_keyspace::{Key, KeySpace};

use crate::{
    error::EvmDbError,
    helpers::storage::{read_u256_le_default, write_u256_le},
};

/// Path of the running total of fees burned on the EVM side.
pub const EVM_BURNED_FEES: RefPath =
    RefPath::assert_from(b"/evm/world_state/fees/burned");

/// Add `burned_fee` to the burned-fees total.
pub fn update_burned_fees(
    host: &mut impl StorageV1,
    burned_fee: U256,
) -> Result<(), EvmDbError> {
    let new = read_burned_fees(host).saturating_add(burned_fee);
    Ok(write_u256_le(host, &EVM_BURNED_FEES, new)?)
}

/// The burned-fees total, zero until the first burn is recorded.
pub fn read_burned_fees(host: &impl StorageV1) -> U256 {
    read_u256_le_default(host, &EVM_BURNED_FEES, U256::ZERO).unwrap_or(U256::ZERO)
}

/// Key of the DA-fee pot, in the accounts keyspace.
///
/// Not an account, and unable to be mistaken for one: an account's
/// subtree is `/` followed by the 40 hex digits of its address, so no
/// address can produce this key. Living in the accounts keyspace is the
/// point — the pot lives in the same storage mirror as the balances it
/// is filled from, so whatever takes back the payer's debit takes the pot
/// back with it.
///
/// A drained pot holds no key: an absent cell reads as zero, so the
/// writer removes the key rather than store one, and the keyspace hash
/// that feeds `state_root` is the same as if the pot had never been
/// used.
pub(crate) const DA_FEES_POT: Key = Key::from_static(b"/da_fees");

/// The wei the DA-fee pot holds.
///
/// An absent cell is an empty pot, so zero — whether it was never
/// filled or has been drained. A cell that is present but not 32 bytes
/// long is corruption, and is reported: read as zero, it would silently
/// reset the pot on the next credit and mint the difference on the next
/// drain.
pub fn read_da_fees_pot(eth_accounts: &impl KeySpace) -> Result<U256, EvmDbError> {
    match eth_accounts.get(&DA_FEES_POT) {
        None => Ok(U256::ZERO),
        Some(bytes) if bytes.len() == U256::BYTES => Ok(U256::from_le_slice(&bytes)),
        Some(bytes) => Err(EvmDbError::UnexpectedBytesLength {
            expected: U256::BYTES,
            actual: bytes.len(),
        }),
    }
}

#[cfg(test)]
mod tests {
    #![allow(clippy::disallowed_methods)]

    use tezos_evm_runtime::runtime::MockKernelHost;
    use tezos_evm_runtime::runtime_keyspaces::MockRuntimeKeyspaces;

    use super::*;

    #[test]
    fn update_burned_fees_accumulates() {
        // Arrange
        let mut host = MockKernelHost::default();

        let fst = U256::from(17);
        let snd = U256::from(19);

        // Act
        let result_fst = super::update_burned_fees(&mut host, fst);
        let result_snd = super::update_burned_fees(&mut host, snd);

        // Assert
        assert!(result_fst.is_ok());
        assert!(result_snd.is_ok());

        let burned = super::read_burned_fees(&host);
        assert_eq!(fst + snd, burned);
    }

    #[test]
    fn an_unfilled_pot_holds_nothing() {
        let mut host = MockKernelHost::default();
        let rk = MockRuntimeKeyspaces::init(&mut host).unwrap();
        assert_eq!(read_da_fees_pot(rk.eth_accounts()).unwrap(), U256::ZERO);
    }

    #[test]
    fn malformed_pot_cell_errors_not_zero() {
        let mut host = MockKernelHost::default();
        let mut rk = MockRuntimeKeyspaces::init(&mut host).unwrap();
        let eth_accounts = rk.eth_accounts_mut();

        eth_accounts.set(&DA_FEES_POT, [0u8; 8]).unwrap();

        assert!(matches!(
            read_da_fees_pot(eth_accounts),
            Err(EvmDbError::UnexpectedBytesLength {
                expected: 32,
                actual: 8
            })
        ));
    }
}
