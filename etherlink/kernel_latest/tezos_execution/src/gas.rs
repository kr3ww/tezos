// SPDX-FileCopyrightText: 2025 Nomadic Labs <contact@nomadic-labs.com>
//
// SPDX-License-Identifier: MIT

// Gas management for Tezlink operations.
/// This module defines a structure to manage gas consumption for Tezlink operations.
/// It provides functionality to initialize gas limits, track current gas usage,
/// and calculate gas consumed by operations.
///
/// Every Gas Related Function or Constant should be defined here.
use mir::gas::{self, OutOfGas};
use tezos_crypto_rs::CryptoError;
use tezos_data_encoding::types::Narith;
use tezos_smart_rollup::types::PublicKey;
use thiserror::Error;

#[cfg_attr(test, derive(Eq, PartialEq, Debug))]
pub struct TezlinkOperationGas {
    limit: u32,
    pub current: gas::Gas,
}

/// Every error should express the gas in unit (1 gas unit = 1000 milligas).
#[cfg_attr(test, derive(Eq, PartialEq))]
#[derive(Debug, Error)]
pub enum GasLimitError {
    #[error(
        "The gas limit provided is too high the limit is {0} gas units but {1} gas units were given"
    )]
    GasLimitTooHigh(u32, num_bigint::BigUint),
    #[error("Failed gas limit conversion: {0}")]
    CannotConvertToU32(num_bigint::TryFromBigIntError<num_bigint::BigUint>),
    #[error("Operation cannot fit in block: operation gas limit ({1}) exceeds remaining block gas ({0})")]
    OperationCannotFitInBlock(u32, u32),
}

pub struct Cost(u32);
impl Cost {
    /// This corresponds to the defaults costs in gas.
    /// Currently can be found in Tezos source code at: src/proto_023_PtSeouLo/lib_protocol/michelson_v1_gas.ml
    const GAS_COST_MANAGER_OPERATION: u32 = 100_000;
    const GAS_COST_TRANSACTION: u32 = 2_000_000;

    /// Cost for a manager operation in gas units.
    pub fn manager_operation() -> Self {
        Cost(Self::GAS_COST_MANAGER_OPERATION)
    }

    /// Cost for a transaction in gas units.
    pub fn transaction() -> Self {
        Cost(Self::GAS_COST_TRANSACTION)
    }

    /// Returns the gas cost of checking a signature for the given payload.
    pub fn check_signature(k: &PublicKey, msg: &[u8]) -> Result<Self, CryptoError> {
        mir::gas::interpret_cost::check_signature(k, msg).map(Cost)
    }
}

impl TezlinkOperationGas {
    /// This corresponds to the default value of the `hard_gas_limit_per_operation` parametric constant.
    /// Currently can be found in Tezos source code at: src/proto_023_PtSeouLo/lib_parameters/default_parameter.ml
    pub const MAX_LIMIT: u32 = 1_040_000_000;

    /// Initializes operation gas from the provided limit and validates it
    /// against the per-operation and remaining block limits.
    pub fn start(
        limit_in_gas_unit: &tezos_data_encoding::types::Narith,
        block_gas: &TezlinkBlockGas,
    ) -> Result<Self, GasLimitError> {
        let limit_in_milligas = &limit_in_gas_unit.0 * 1000u32;
        if limit_in_milligas > num_bigint::BigUint::from(Self::MAX_LIMIT) {
            return Err(GasLimitError::GasLimitTooHigh(
                Self::MAX_LIMIT / 1000,
                limit_in_milligas / 1000u32,
            ));
        }

        // Should never fail because of the previous check
        let limit = limit_in_milligas
            .try_into()
            .map_err(GasLimitError::CannotConvertToU32)?;

        let operation_gas = Self {
            limit,
            current: gas::Gas::new(limit),
        };

        block_gas.check_operation_gas_limit_fits(&operation_gas)?;
        Ok(operation_gas)
    }

    /// Resets the internal limit to the current remaining milligas.
    fn start_internal(&mut self) {
        self.limit = self.current.milligas();
    }

    /// Calculates the amount of milligas consumed by the current operation and resets the gas tracker.
    ///
    /// This method computes the difference between the initial gas limit and the remaining gas,
    /// representing the total milligas consumed during the operation. After calculating the
    /// consumed amount, it automatically restarts the gas tracking with the remaining gas as
    /// the new limit for subsequent operations.
    ///
    /// # Returns
    ///
    /// The number of milligas consumed by the operation as a `u64`.
    ///
    /// # Side Effects
    ///
    /// This method mutates the internal state by calling [`start_internal`](Self::start_internal), which:
    /// - Reinitializes the gas tracker with the new limit
    ///
    /// # Example
    ///
    /// ```rust
    /// # use num_bigint::BigUint;
    /// # use tezos_data_encoding::types::Narith;
    /// # use tezos_execution_latest::gas::{TezlinkBlockGas, TezlinkOperationGas};
    /// # let block_gas = TezlinkBlockGas::reset();
    /// let limit = Narith(BigUint::from(1000u32));
    /// let mut gas = TezlinkOperationGas::start(&limit, &block_gas).unwrap();
    ///
    /// // Simulate some gas consumption here
    /// // gas.current_gas.consume(...);
    ///
    /// let consumed = gas.milligas_consumed_by_operation();
    /// println!("Operation consumed {:?} milligas", consumed);
    /// ```
    pub fn milligas_consumed_by_operation(&mut self) -> Narith {
        let consumed = self.limit - self.current.milligas();
        self.start_internal();
        Narith::from(consumed as u64)
    }

    /// Consumes the provided cost from the operation gas tracker.
    pub fn consume(&mut self, cost: Cost) -> Result<(), gas::OutOfGas> {
        self.current.consume(cost.0)
    }
}

#[cfg(test)]
impl Default for TezlinkOperationGas {
    /// Constructs [Gas] with [MAX_LIMIT] gas remaining.
    fn default() -> Self {
        Self {
            limit: Self::MAX_LIMIT,
            current: gas::Gas::new(Self::MAX_LIMIT),
        }
    }
}

/// Manages gas consumption at the block level for Tezlink operations.
///
/// This structure tracks the remaining gas available for the current block
/// and enforces per-operation gas reservation.
///
/// ## Gas model
/// Tezlink follows the Tezos gas model:
/// - Each operation declares a `gas_limit`.
/// - At the start of execution, the full `gas_limit` is **reserved** from the
///   block gas budget.
/// - The actual gas used during execution may be lower, but the unused portion
///   is not returned to the block.
#[cfg_attr(test, derive(Eq, PartialEq, Debug))]
pub struct TezlinkBlockGas {
    remaining: gas::Gas,
}

impl TezlinkBlockGas {
    /// This corresponds to the default value of the `hard_gas_limit_per_block` parametric constant.
    /// Currently can be found in Tezos source code at: src/proto_023_PtSeouLo/lib_parameters/default_parameter.ml
    pub const MAX_LIMIT: u32 = 1_386_666_000;

    /// Resets the block gas tracker to the full block limit.
    pub fn reset() -> Self {
        Self {
            remaining: gas::Gas::new(Self::MAX_LIMIT),
        }
    }

    /// Ensures the operation declared gas can fit in the remaining block gas.
    fn check_operation_gas_limit_fits(
        &self,
        operation_gas: &TezlinkOperationGas,
    ) -> Result<(), GasLimitError> {
        if operation_gas.limit > self.remaining.milligas() {
            return Err(GasLimitError::OperationCannotFitInBlock(
                self.remaining.milligas() / 1000,
                operation_gas.limit / 1000,
            ));
        }
        Ok(())
    }

    /// Reserves the operation gas limit from the remaining block gas.
    pub fn consume_limit_in_block(
        &mut self,
        operation_gas: &TezlinkOperationGas,
    ) -> Result<(), OutOfGas> {
        self.remaining.consume(operation_gas.limit)
    }

    #[cfg(test)]
    pub fn start(remaining: u32) -> Self {
        Self {
            remaining: gas::Gas::new(remaining),
        }
    }

    #[cfg(test)]
    pub fn remaining_gas(&self) -> u32 {
        self.remaining.milligas()
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use num_bigint::BigUint;

    #[test]
    fn start_allows_operation_that_fits_block() {
        let block_gas = TezlinkBlockGas::reset();
        let operation_limit = Narith::from(1u64);

        let operation_gas =
            TezlinkOperationGas::start(&operation_limit, &block_gas).unwrap();

        assert_eq!(operation_gas.limit, 1_000);
        assert_eq!(block_gas.remaining.milligas(), TezlinkBlockGas::MAX_LIMIT);
    }

    #[test]
    fn start_rejects_too_high_limit() {
        let block_gas = TezlinkBlockGas::reset();
        let limit = Narith::from((TezlinkOperationGas::MAX_LIMIT / 1000 + 1) as u64);

        let err = TezlinkOperationGas::start(&limit, &block_gas).unwrap_err();

        assert_eq!(
            err,
            GasLimitError::GasLimitTooHigh(
                TezlinkOperationGas::MAX_LIMIT / 1000,
                BigUint::from(TezlinkOperationGas::MAX_LIMIT / 1000 + 1),
            )
        );
    }

    #[test]
    fn start_rejects_operation_cannot_fit_in_block() {
        let block_gas = TezlinkBlockGas {
            remaining: gas::Gas::new(1_000),
        };
        let limit = Narith::from(2u64);

        let err = TezlinkOperationGas::start(&limit, &block_gas).unwrap_err();

        assert_eq!(err, GasLimitError::OperationCannotFitInBlock(1, 2));
    }

    #[test]
    fn consume_limit_in_block_reduces_remaining() {
        let mut block_gas = TezlinkBlockGas::reset();
        let operation_limit = Narith::from(2u64);
        let operation_gas =
            TezlinkOperationGas::start(&operation_limit, &block_gas).unwrap();

        block_gas.consume_limit_in_block(&operation_gas).unwrap();

        assert_eq!(
            block_gas.remaining.milligas(),
            TezlinkBlockGas::MAX_LIMIT - 2_000
        );
    }

    #[test]
    fn consume_limit_in_block_returns_out_of_gas() {
        let mut block_gas = TezlinkBlockGas {
            remaining: gas::Gas::new(1_000),
        };
        let operation_limit = Narith::from(1u64);
        let operation_gas =
            TezlinkOperationGas::start(&operation_limit, &block_gas).unwrap();

        block_gas.remaining.consume(600).unwrap();

        let consume_result = block_gas.consume_limit_in_block(&operation_gas);
        assert_eq!(consume_result, Err(OutOfGas));
    }

    #[test]
    fn milligas_consumed_by_operation_resets_limit() {
        let block_gas = TezlinkBlockGas::reset();
        let operation_limit = Narith::from(3u64);
        let mut operation_gas =
            TezlinkOperationGas::start(&operation_limit, &block_gas).unwrap();

        operation_gas.consume(Cost(1_000)).unwrap();

        let consumed = operation_gas.milligas_consumed_by_operation();
        assert_eq!(consumed, Narith::from(1_000u64));
        assert_eq!(operation_gas.limit, 2_000);

        let consumed_again = operation_gas.milligas_consumed_by_operation();
        assert_eq!(consumed_again, Narith::from(0u64));
        assert_eq!(operation_gas.limit, 2_000);
    }

    #[test]
    fn consume_returns_out_of_gas() {
        let block_gas = TezlinkBlockGas::reset();
        let operation_limit = Narith::from(1u64);
        let mut operation_gas =
            TezlinkOperationGas::start(&operation_limit, &block_gas).unwrap();

        let consume_result = operation_gas.consume(Cost(2_000));
        assert_eq!(consume_result, Err(OutOfGas));
    }
}
