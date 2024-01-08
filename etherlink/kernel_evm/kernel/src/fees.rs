// SPDX-FileCopyrightText: 2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

//! Adjustments & calculation of fees, over-and-above the execution gas fee.
//!
//! Users submit transactions which contain three values related to fees:
//! - `gas_limit`
//! - `max_fee_per_gas`
//! - `max_priority_fee_per_gas`
//!
//! We ignore `tx.max_priority_fee_per_gas` completely. For every transaction, we act as if the
//! user set `tx.max_priority_fee_per_gas = 0`. We therefore only care about `tx.gas_limit` and
//! `tx.max_fee_per_gas`.

pub struct FeeUpdates {
    pub overall_gas_price: U256,
    pub overall_gas_used: U256,
    pub burn_amount: U256,
    pub charge_user_amount: U256,
    pub compensate_sequencer_amount: U256,
}

/// Returns overall_gas_price of the transaction.
///
/// *NB* this is not the gas price used _for execution_, but rather the gas price that
/// should be reported in the transaction receipt.
///
/// Returns:
/// - overall gas price
/// - overall gas used
/// - flat fee charge (should be burned)
/// - da fee to subtract from caller (TODO)
/// - total fee to send to the sequencer
pub fn overall_gas_price(
    tx: &EthereumTransactionCommon,
    block_fees: &BlockFees,
    execution_gas_used: U256,
) -> Result<(U256, U256, U256, U256), anyhow::Error> {
    let initial_added_fees = block_fees.flat_fee();
    let initial_total_fees =
        initial_added_fees + execution_gas_used * block_fees.base_fee_per_gas();

    // first, we find the price of gas (with all fees), for the given gas used
    let mut gas_price = match initial_added_fees.div_mod(execution_gas_used) {
        (price, rem) if rem.is_zero() => price + block_fees.base_fee_per_gas(),
        (price, _) => price + block_fees.base_fee_per_gas() + 1,
    };

    let gas_used = if gas_price > self.max_fee_per_gas {
        // We can't charge more than `max_fee_per_gas`, so bump the gas limit too.
        // added_gas = initial_total_fee / mgp - execution_gas
        gas_price = self.max_fee_per_gas;
        match initial_total_fees.div_mod(gas_price) {
            (total, rem) if rem.is_zero() => total,
            (total, _) => total + 1,
        }
    } else {
        execution_gas_used
    };

    let total_fees = gas_price * gas_used;

    // Due to rounding, we may have a small amount of unaccounted-for gas.
    // Assign this to the flat fee (to be burned).
    let flat_fee = block_fees.flat_fee() + total_fees - initial_total_fees;
    let sequencer_compensation = total_fees - flat_fee;

    Ok(FeeUpdates {
        overall_gas_price: gas_price,
        overall_gas_used: gas_used,
        burn_amount: flat_fee,
        charge_user_amount: total_fees
            - execution_gas_used * block_fees.base_fee_per_gas(),
        compensate_sequencer_amount: sequencer_compenstation,
    })
}
