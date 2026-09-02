// SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>
//
// SPDX-License-Identifier: MIT

//! Fee storage of the EVM ledger.

use revm::primitives::U256;
use tezos_smart_rollup_host::{path::RefPath, storage::StorageV1};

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

#[cfg(test)]
mod tests {
    use tezos_evm_runtime::runtime::MockKernelHost;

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
}
