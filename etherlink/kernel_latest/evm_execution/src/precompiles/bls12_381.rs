// SPDX-FileCopyrightText: 2025 Functori <contact@functori.com>
// SPDX-FileCopyrightText: 2025 draganrakita
//
// SPDX-License-Identifier: MIT

use crate::handler::EvmHandler;
use crate::precompiles::utils::precompile_error;
use crate::precompiles::PrecompileOutcome;
use crate::EthereumError;
use evm::{Context, ExitReason, ExitSucceed, Transfer};
use tezos_evm_runtime::runtime::Runtime;

pub mod g1 {
    use super::*;
    use crate::precompiles::g1;
    use blst::{
        blst_p1, blst_p1_add_or_double_affine, blst_p1_affine, blst_p1_from_affine,
        blst_p1_to_affine,
    };
    use g1::{encode_g1_point, extract_g1_input, G1_INPUT_ITEM_LENGTH};

    /// Base gas fee for BLS12-381 g1_add operation.
    const ADD_BASE_GAS_FEE: u64 = 375;

    /// Input length of g1_add operation.
    const ADD_INPUT_LENGTH: usize = 256;

    /// G1 addition call expects `256` bytes as an input that is interpreted as byte
    /// concatenation of two G1 points (`128` bytes each).
    /// Output is an encoding of addition operation result - single G1 point (`128`
    /// bytes).
    /// See also: <https://eips.ethereum.org/EIPS/eip-2537#abi-for-g1-addition>
    pub fn add<Host: Runtime>(
        handler: &mut EvmHandler<Host>,
        input: &[u8],
        _context: &Context,
        _is_static: bool,
        _transfer: Option<Transfer>,
    ) -> Result<PrecompileOutcome, EthereumError> {
        if let Err(err) = handler.record_cost(ADD_BASE_GAS_FEE) {
            return Ok(PrecompileOutcome {
                exit_status: ExitReason::Error(err),
                output: vec![],
                withdrawals: vec![],
                estimated_ticks: 0,
            });
        }

        if input.len() != ADD_INPUT_LENGTH {
            return Ok(precompile_error(format!(
                "G1ADD input should be {ADD_INPUT_LENGTH} bytes, was {}",
                input.len()
            )));
        }

        // NB: There is no subgroup check for the G1 addition precompile.
        //
        // So we set the subgroup checks here to `false`
        let a_aff = match extract_g1_input(&input[..G1_INPUT_ITEM_LENGTH], false) {
            Ok(a_aff) => a_aff,
            Err(outcome) => return Ok(outcome),
        };
        let b_aff = match extract_g1_input(&input[G1_INPUT_ITEM_LENGTH..], false) {
            Ok(b_aff) => b_aff,
            Err(outcome) => return Ok(outcome),
        };

        let mut b = blst_p1::default();
        // SAFETY: `b` and `b_aff` are blst values.
        unsafe { blst_p1_from_affine(&mut b, &b_aff) };

        let mut p = blst_p1::default();
        // SAFETY: `p`, `b` and `a_aff` are blst values.
        unsafe { blst_p1_add_or_double_affine(&mut p, &b, &a_aff) };

        let mut p_aff = blst_p1_affine::default();
        // SAFETY: `p_aff` and `p`` are blst values.
        unsafe { blst_p1_to_affine(&mut p_aff, &p) };

        let output = encode_g1_point(&p_aff);

        Ok(PrecompileOutcome {
            exit_status: ExitReason::Succeed(ExitSucceed::Returned),
            output,
            withdrawals: vec![],
            estimated_ticks: 0,
        })
    }
}
