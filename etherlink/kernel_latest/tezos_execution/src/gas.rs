// SPDX-FileCopyrightText: 2025 Nomadic Labs <contact@nomadic-labs.com>
//
// SPDX-License-Identifier: MIT

//! Gas management for Tezlink operations.
//!
//! `TezlinkOperationGas.remaining` and `mir::gas::Gas` share the same
//! underlying counter (via `Ctx::gas()`). MIR debits it for every
//! Michelson instruction and typecheck step; the kernel debits it for
//! every Micheline encode/decode at storage / RPC boundaries via
//! `consume_micheline_{de,}serialization_milligas` below.
use mir::ast::{BinWriter, IntoMicheline, Micheline};
use mir::gas;
use tezos_crypto_rs::CryptoError;
use tezos_data_encoding::types::Narith;
use tezos_smart_rollup::types::PublicKey;
use thiserror::Error;
use typed_arena::Arena;

/// Charge gas for *decoding* `bytes_len` bytes into a Micheline value.
///
/// Use this *before* calling `Micheline::decode_raw(...)` so an attacker
/// cannot allocate the parser arena before being charged.
///
/// Delegates the formula to [`mir::gas::interpret_cost::micheline_decoding_bytes`],
/// the canonical L1 mirror of `cost_DECODING_MICHELINE_bytes` = `max(10, 20 * size)`.
pub fn consume_micheline_deserialization_milligas(
    operation_gas: &mut TezlinkOperationGas,
    bytes_len: usize,
) -> Result<(), gas::OutOfGas> {
    let cost = gas::interpret_cost::micheline_decoding_bytes(bytes_len)?;
    operation_gas.remaining.consume(cost)
}

/// Charge gas for *serializing* an in-memory Micheline value.
///
/// Delegates the formula to [`mir::gas::interpret_cost::micheline_encoding`],
/// the canonical L1 mirror of `cost_ENCODING_MICHELINE` =
/// `100 * nodes + 25 * zariths + 10 * str_bytes`.
pub fn consume_micheline_serialization_milligas(
    operation_gas: &mut TezlinkOperationGas,
    micheline: &Micheline<'_>,
) -> Result<(), gas::OutOfGas> {
    let cost = gas::interpret_cost::micheline_encoding(micheline)?;
    operation_gas.remaining.consume(cost)
}

/// Materialize `value` as `Micheline`, charge serialization gas, then
/// encode to bytes. Returns both the `Micheline` (for callers that
/// reuse it) and its encoded bytes.
///
/// **Precondition**: `value`'s in-memory footprint must already be
/// bounded by upstream metering. In practice `V` is a `TypedValue`
/// produced by the interpreter (bounded by MIR gas) or a `Type` that
/// was typechecked (bounded by typecheck gas). `into_micheline_optimized_legacy`
/// allocates in the arena *before* the size charge below; this is
/// safe only because the upstream gas already capped the size.
pub fn encode_with_gas<'a, V: IntoMicheline<'a>>(
    value: V,
    arena: &'a Arena<Micheline<'a>>,
    operation_gas: &mut TezlinkOperationGas,
) -> Result<(Micheline<'a>, Vec<u8>), gas::OutOfGas> {
    let micheline = value.into_micheline_optimized_legacy(arena);
    let bytes = encode_micheline_with_gas(&micheline, operation_gas)?;
    Ok((micheline, bytes))
}

/// Charge serialization gas for `micheline`, then encode to bytes.
/// For callers that already hold a `Micheline` (e.g. an `Or` branch
/// that didn't go through `into_micheline_optimized_legacy`).
pub fn encode_micheline_with_gas(
    micheline: &Micheline<'_>,
    operation_gas: &mut TezlinkOperationGas,
) -> Result<Vec<u8>, gas::OutOfGas> {
    consume_micheline_serialization_milligas(operation_gas, micheline)?;
    Ok(micheline.encode())
}

/// Tracks gas consumption during the execution of a single manager
/// operation, including all its internal sub-operations.
pub struct TezlinkOperationGas {
    /// The gas budget set at construction, in milligas. **Never modified.**
    /// Used by [`total_milligas_consumed`](Self::total_milligas_consumed) to
    /// compute the total gas consumed since the start of the operation.
    initial_limit: u32,
    /// A movable baseline, in milligas, used by
    /// [`get_and_reset_milligas_consumed`](Self::get_and_reset_milligas_consumed)
    /// to measure gas consumed by individual sub-steps (e.g. a single internal
    /// transfer). Reset to `remaining` after each measurement.
    current_limit: u32,
    /// The actual gas left for the current operation, only decreased by
    /// [`consume`](Self::consume). Never artificially reset.
    pub remaining: gas::Gas,
}

/// Every error should express the gas in unit (1 gas unit = 1000 milligas).
#[derive(Debug, Error)]
pub enum GasLimitError {
    #[error(
        "The gas limit provided is too high the limit is {0} gas units but {1} gas units were given"
    )]
    GasLimitTooHigh(u32, num_bigint::BigUint),
    #[error("Failed gas limit conversion: {0}")]
    CannotConvertToU32(num_bigint::TryFromBigIntError<num_bigint::BigUint>),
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
    /// Maximum gas (in milligas) for a single Tezos operation in Tezos X.
    ///
    /// Derived from the EVM per-transaction cap to keep the two runtimes
    /// on the same gas-budget envelope: a cross-runtime call originating
    /// on the EVM side can carry up to
    /// [`tezosx_constants::EVM_MAX_GAS_PER_TRANSACTION`] of remaining
    /// gas, which the runtime gateway forwards as
    /// `X-Tezos-Gas-Limit = remaining_evm_gas * EVM_GAS_TO_MILLIGAS`.
    /// Capping the Michelson side at the same product makes the
    /// translation lossless and avoids the spurious rejections that
    /// motivated L2-1295.
    ///
    /// 30_000_000 EVM gas × 100 milligas/gas = 3_000_000_000 milligas.
    /// The Tezlink parametric constants override
    /// `hard_gas_limit_per_operation` to the gas-unit equivalent
    /// (3_000_000) — see
    /// `etherlink/bin_node/lib_dev/tezlink/tezlink_constants.ml`.
    ///
    /// Typed as `u64` to match the upstream constant and leave headroom
    /// for raising the cap above `u32::MAX`. `mir::gas::Gas` itself is
    /// `u32`-backed; we narrow at the boundary via `try_into` so a
    /// future bump never silently truncates.
    pub const MAX_LIMIT: u64 = tezosx_constants::MICHELSON_MAX_MILLIGAS_PER_OPERATION;

    /// Initializes operation gas from the provided limit (in gas units) and
    /// validates it against the per-operation hard limit.
    pub fn start(
        limit_in_gas_unit: &tezos_data_encoding::types::Narith,
    ) -> Result<Self, GasLimitError> {
        let limit_in_milligas = &limit_in_gas_unit.0 * 1000u32;
        if limit_in_milligas > num_bigint::BigUint::from(Self::MAX_LIMIT) {
            return Err(GasLimitError::GasLimitTooHigh(
                (Self::MAX_LIMIT / 1000) as u32,
                limit_in_milligas / 1000u32,
            ));
        }

        // Should never fail because of the previous check
        let limit = limit_in_milligas
            .try_into()
            .map_err(GasLimitError::CannotConvertToU32)?;

        Ok(Self {
            initial_limit: limit,
            current_limit: limit,
            remaining: gas::Gas::new(limit),
        })
    }

    /// Initializes operation gas from a limit already expressed in milligas.
    ///
    /// This is used by the cross-runtime protocol where `X-Tezos-Gas-Limit`
    /// carries milligas directly, avoiding a redundant milligas↔gas round-trip.
    pub fn start_milligas(limit_in_milligas: u64) -> Result<Self, GasLimitError> {
        if limit_in_milligas > Self::MAX_LIMIT {
            return Err(GasLimitError::GasLimitTooHigh(
                (Self::MAX_LIMIT / 1000) as u32,
                num_bigint::BigUint::from(limit_in_milligas / 1000),
            ));
        }
        // The MAX_LIMIT check above guarantees the value fits in u32 as
        // long as `MAX_LIMIT <= u32::MAX`.
        let limit: u32 = limit_in_milligas.try_into().map_err(|_| {
            GasLimitError::GasLimitTooHigh(
                (Self::MAX_LIMIT / 1000) as u32,
                num_bigint::BigUint::from(limit_in_milligas / 1000),
            )
        })?;
        Ok(Self {
            initial_limit: limit,
            current_limit: limit,
            remaining: gas::Gas::new(limit),
        })
    }

    /// Returns the milligas consumed since the last reset and resets the
    /// baseline for the next measurement.
    ///
    /// The consumed amount is `current_limit - remaining`. After reading it,
    /// `current_limit` is reset to `remaining` so that the next call only
    /// measures gas spent by the following sub-operation.
    ///
    /// Returns [`OutOfGas`](mir::gas::OutOfGas) if gas has been exhausted
    /// (`current_limit` is still reset to 0 before returning the error).
    ///
    /// See [`total_milligas_consumed`](Self::total_milligas_consumed) for the
    /// cumulative total across all resets.
    ///
    /// # Example
    ///
    /// ```ignore
    /// # use num_bigint::BigUint;
    /// # use tezos_data_encoding::types::Narith;
    /// # use tezos_execution_latest::gas::TezlinkOperationGas;
    /// let limit = Narith(BigUint::from(1000u32));
    /// let mut gas = TezlinkOperationGas::start(&limit).unwrap();
    ///
    /// // Simulate some gas consumption here
    /// // gas.consume(...);
    ///
    /// match gas.get_and_reset_milligas_consumed() {
    ///     Ok(consumed) => println!("Operation consumed {:?} milligas", consumed),
    ///     Err(_) => println!("Gas exhausted"),
    /// }
    /// ```
    pub fn get_and_reset_milligas_consumed(&mut self) -> Result<Narith, gas::OutOfGas> {
        match self.remaining.milligas() {
            Some(remaining) => {
                let consumed = self.current_limit - remaining;
                self.current_limit = remaining;
                Ok(Narith::from(consumed as u64))
            }
            None => {
                self.current_limit = 0;
                Err(gas::OutOfGas)
            }
        }
    }

    /// Returns the total milligas consumed since this tracker was created.
    ///
    /// Unlike [`get_and_reset_milligas_consumed`](Self::get_and_reset_milligas_consumed), this is immune
    /// to baseline resets performed by
    /// [`get_and_reset_milligas_consumed`](Self::get_and_reset_milligas_consumed).
    ///
    /// If gas has been exhausted, returns `initial_limit` (all gas was consumed).
    ///
    /// Cannot overflow: both `initial_limit` and `remaining` are `u32`,
    /// and `remaining <= initial_limit` is maintained by [`consume`](Self::consume).
    pub fn total_milligas_consumed(&self) -> u32 {
        match self.remaining.milligas() {
            Some(remaining) => self.initial_limit - remaining,
            None => self.initial_limit,
        }
    }

    /// Consumes the provided cost from the operation gas tracker.
    pub fn consume(&mut self, cost: Cost) -> Result<(), gas::OutOfGas> {
        self.remaining.consume(cost.0)
    }

    /// Consumes a raw milligas amount from the operation gas tracker.
    /// L2-1044: Avoid unnecessary cast by using a better suited type for gas in MIR
    pub fn cast_and_consume_milligas(
        &mut self,
        milligas: u64,
    ) -> Result<(), gas::OutOfGas> {
        let milligas: u32 = milligas.try_into().map_err(|_| gas::OutOfGas)?;
        self.remaining.consume(milligas)
    }
}

#[cfg(test)]
impl Default for TezlinkOperationGas {
    /// Constructs [Gas] with [MAX_LIMIT] gas remaining.
    fn default() -> Self {
        // MAX_LIMIT is u64 to leave headroom; the underlying mir gas
        // counter is u32-backed. The narrowing here is safe as long as
        // `MAX_LIMIT <= u32::MAX` (3_000_000_000 ≤ 4_294_967_295). If
        // the cap is ever raised above `u32::MAX`, the `try_into` will
        // catch it loudly rather than silently truncating.
        let limit: u32 = Self::MAX_LIMIT
            .try_into()
            .expect("TezlinkOperationGas::MAX_LIMIT must fit in u32");
        Self {
            initial_limit: limit,
            current_limit: limit,
            remaining: gas::Gas::new(limit),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use mir::ast::Micheline;

    /// Decoding `n` bytes consumes the cost computed by MIR's
    /// `micheline_decoding_bytes` helper (= `max(10, 20 * n)`).
    #[test]
    fn deserialization_milligas_scales_linearly_in_bytes() {
        let mut gas = TezlinkOperationGas::default();
        let before = gas.total_milligas_consumed();
        consume_micheline_deserialization_milligas(&mut gas, 1024).unwrap();
        let consumed = gas.total_milligas_consumed() - before;
        let expected = mir::gas::interpret_cost::micheline_decoding_bytes(1024).unwrap();
        assert_eq!(consumed, expected);
    }

    /// The decode floor applies even at zero bytes, so an empty payload
    /// still costs gas.
    #[test]
    fn deserialization_milligas_has_floor() {
        let mut gas = TezlinkOperationGas::default();
        consume_micheline_deserialization_milligas(&mut gas, 0).unwrap();
        let expected = mir::gas::interpret_cost::micheline_decoding_bytes(0).unwrap();
        assert_eq!(gas.total_milligas_consumed(), expected);
    }

    /// Size-based serialization charges per node, with the per-node
    /// constant matching MIR's `interpret_cost::micheline_encoding` (100
    /// milligas/node, 25 milligas/zarith byte, 10 milligas/string byte).
    #[test]
    fn serialization_size_based_uses_mir_formula() {
        // Three string leaves nested in a Seq: 4 nodes total, plus the
        // bytes of "abc". `mir::gas::interpret_cost::micheline_encoding`
        // returns the canonical cost; the helper must match it exactly.
        let s1: Micheline = Micheline::String("a".to_string());
        let s2: Micheline = Micheline::String("b".to_string());
        let s3: Micheline = Micheline::String("c".to_string());
        let leaves = [s1, s2, s3];
        let seq = Micheline::Seq(&leaves);

        let expected = mir::gas::interpret_cost::micheline_encoding(&seq).unwrap();

        let mut gas = TezlinkOperationGas::default();
        consume_micheline_serialization_milligas(&mut gas, &seq).unwrap();
        assert_eq!(gas.total_milligas_consumed(), expected);
    }

    /// Charging more than the operation's remaining budget surfaces
    /// [`gas::OutOfGas`] and leaves the counter exhausted.
    #[test]
    fn deserialization_out_of_gas_when_too_large() {
        // Build a gas tracker with a tiny budget (1000 milligas).
        use num_bigint::BigUint;
        use tezos_data_encoding::types::Narith;
        let limit = Narith(BigUint::from(1u32));
        let mut gas = TezlinkOperationGas::start(&limit).unwrap();
        // 100 bytes × 20 = 2000 milligas, larger than the 1000 milligas
        // budget so this must error.
        let res = consume_micheline_deserialization_milligas(&mut gas, 100);
        assert!(res.is_err());
    }
}
