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

/// Amount used to calculate the multi-scalar-multiplication discount
const MSM_MULTIPLIER: u64 = 1000;

/// Implements the gas schedule for G1/G2 Multiscalar-multiplication assuming 30
/// MGas/second, see also: <https://eips.ethereum.org/EIPS/eip-2537#g1g2-multiexponentiation>
#[inline]
fn msm_required_gas(k: usize, discount_table: &[u16], multiplication_cost: u64) -> u64 {
    if k == 0 {
        return 0;
    }

    let index = core::cmp::min(k - 1, discount_table.len() - 1);
    let discount = discount_table[index] as u64;

    (k as u64 * discount * multiplication_cost) / MSM_MULTIPLIER
}

pub mod g1 {
    use super::*;
    use crate::precompiles::g1;
    use crate::precompiles::utils::{extract_scalar_input, NBITS, SCALAR_LENGTH};
    use blst::{
        blst_p1, blst_p1_add_or_double_affine, blst_p1_affine, blst_p1_from_affine,
        blst_p1_to_affine, p1_affines,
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

    /// Base gas fee for BLS12-381 g1_mul operation.
    pub const MSM_BASE_GAS_FEE: u64 = 12000;

    /// Input length of g1_mul operation.
    pub const MSM_INPUT_LENGTH: usize = 160;

    /// Discounts table for G1 MSM as a vector of pairs `[k, discount]`.
    pub static DISCOUNT_TABLE: [u16; 128] = [
        1000, 949, 848, 797, 764, 750, 738, 728, 719, 712, 705, 698, 692, 687, 682, 677,
        673, 669, 665, 661, 658, 654, 651, 648, 645, 642, 640, 637, 635, 632, 630, 627,
        625, 623, 621, 619, 617, 615, 613, 611, 609, 608, 606, 604, 603, 601, 599, 598,
        596, 595, 593, 592, 591, 589, 588, 586, 585, 584, 582, 581, 580, 579, 577, 576,
        575, 574, 573, 572, 570, 569, 568, 567, 566, 565, 564, 563, 562, 561, 560, 559,
        558, 557, 556, 555, 554, 553, 552, 551, 550, 549, 548, 547, 547, 546, 545, 544,
        543, 542, 541, 540, 540, 539, 538, 537, 536, 536, 535, 534, 533, 532, 532, 531,
        530, 529, 528, 528, 527, 526, 525, 525, 524, 523, 522, 522, 521, 520, 520, 519,
    ];

    /// Implements EIP-2537 G1MSM precompile.
    /// G1 multi-scalar-multiplication call expects `160*k` bytes as an input that is interpreted
    /// as byte concatenation of `k` slices each of them being a byte concatenation
    /// of encoding of G1 point (`128` bytes) and encoding of a scalar value (`32`
    /// bytes).
    /// Output is an encoding of multi-scalar-multiplication operation result - single G1
    /// point (`128` bytes).
    /// See also: <https://eips.ethereum.org/EIPS/eip-2537#abi-for-g1-multiexponentiation>
    pub fn msm<Host: Runtime>(
        handler: &mut EvmHandler<Host>,
        input: &[u8],
        _context: &Context,
        _is_static: bool,
        _transfer: Option<Transfer>,
    ) -> Result<PrecompileOutcome, EthereumError> {
        let input_len = input.len();
        if input_len == 0 || input_len % MSM_INPUT_LENGTH != 0 {
            return Ok(precompile_error(format!(
                "G1MSM input length should be multiple of {}, was {}",
                MSM_INPUT_LENGTH, input_len
            )));
        }

        let k = input_len / MSM_INPUT_LENGTH;
        let required_gas = msm_required_gas(k, &DISCOUNT_TABLE, MSM_BASE_GAS_FEE);

        if let Err(err) = handler.record_cost(required_gas) {
            return Ok(PrecompileOutcome {
                exit_status: ExitReason::Error(err),
                output: vec![],
                withdrawals: vec![],
                estimated_ticks: 0,
            });
        }

        let mut g1_points: Vec<blst_p1> = Vec::with_capacity(k);
        let mut scalars: Vec<u8> = Vec::with_capacity(k * SCALAR_LENGTH);
        for i in 0..k {
            let slice =
                &input[i * MSM_INPUT_LENGTH..i * MSM_INPUT_LENGTH + G1_INPUT_ITEM_LENGTH];

            // BLST batch API for p1_affines blows up when you pass it a point at infinity, so we must
            // filter points at infinity (and their corresponding scalars) from the input.
            if slice.iter().all(|i| *i == 0) {
                continue;
            }

            // NB: Scalar multiplications, MSMs and pairings MUST perform a subgroup check.
            //
            // So we set the subgroup_check flag to `true`
            let p0_aff = match extract_g1_input(slice, true) {
                Ok(p0_aff) => p0_aff,
                Err(outcome) => return Ok(outcome),
            };

            let mut p0 = blst_p1::default();
            // SAFETY: `p0` and `p0_aff` are blst values.
            unsafe { blst_p1_from_affine(&mut p0, &p0_aff) };
            g1_points.push(p0);

            let scalar_input = match extract_scalar_input(
                &input[i * MSM_INPUT_LENGTH + G1_INPUT_ITEM_LENGTH
                    ..i * MSM_INPUT_LENGTH + G1_INPUT_ITEM_LENGTH + SCALAR_LENGTH],
            ) {
                Ok(scalar_input) => scalar_input,
                Err(outcome) => return Ok(outcome),
            };

            scalars.extend_from_slice(&scalar_input.b);
        }

        // Return infinity point if all points are infinity
        if g1_points.is_empty() {
            return Ok(PrecompileOutcome {
                exit_status: ExitReason::Succeed(ExitSucceed::Returned),
                output: [0; 128].into(),
                withdrawals: vec![],
                estimated_ticks: 0,
            });
        }

        let points = p1_affines::from(&g1_points);
        let multiexp = points.mult(&scalars, NBITS);

        let mut multiexp_aff = blst_p1_affine::default();
        // SAFETY: `multiexp_aff` and `multiexp` are blst values.
        unsafe { blst_p1_to_affine(&mut multiexp_aff, &multiexp) };

        let output = encode_g1_point(&multiexp_aff);

        Ok(PrecompileOutcome {
            exit_status: ExitReason::Succeed(ExitSucceed::Returned),
            output,
            withdrawals: vec![],
            estimated_ticks: 0,
        })
    }
}

pub mod g2 {
    use super::*;
    use crate::precompiles::g2::{
        encode_g2_point, extract_g2_input, G2_INPUT_ITEM_LENGTH,
    };
    use crate::precompiles::utils::{extract_scalar_input, NBITS, SCALAR_LENGTH};
    use blst::{
        blst_p2, blst_p2_add_or_double_affine, blst_p2_affine, blst_p2_from_affine,
        blst_p2_to_affine, p2_affines,
    };

    /// Base gas fee for BLS12-381 g2_add operation.
    const ADD_BASE_GAS_FEE: u64 = 600;

    /// Input length of g2_add operation.
    const ADD_INPUT_LENGTH: usize = 512;

    /// G2 addition call expects `512` bytes as an input that is interpreted as byte
    /// concatenation of two G2 points (`256` bytes each).
    ///
    /// Output is an encoding of addition operation result - single G2 point (`256`
    /// bytes).
    /// See also <https://eips.ethereum.org/EIPS/eip-2537#abi-for-g2-addition>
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
                "G2ADD input should be {ADD_INPUT_LENGTH} bytes, was {}",
                input.len()
            )));
        }

        // NB: There is no subgroup check for the G2 addition precompile.
        //
        // So we set the subgroup checks here to `false`
        let a_aff = match extract_g2_input(&input[..G2_INPUT_ITEM_LENGTH], false) {
            Ok(a_aff) => a_aff,
            Err(outcome) => return Ok(outcome),
        };
        let b_aff = match extract_g2_input(&input[G2_INPUT_ITEM_LENGTH..], false) {
            Ok(b_aff) => b_aff,
            Err(outcome) => return Ok(outcome),
        };

        let mut b = blst_p2::default();
        // SAFETY: `b` and `b_aff` are blst values.
        unsafe { blst_p2_from_affine(&mut b, &b_aff) };

        let mut p = blst_p2::default();
        // SAFETY: `p`, `b` and `a_aff` are blst values.
        unsafe { blst_p2_add_or_double_affine(&mut p, &b, &a_aff) };

        let mut p_aff = blst_p2_affine::default();
        // SAFETY: `p_aff` and `p` are blst values.
        unsafe { blst_p2_to_affine(&mut p_aff, &p) };

        let output = encode_g2_point(&p_aff);

        Ok(PrecompileOutcome {
            exit_status: ExitReason::Succeed(ExitSucceed::Returned),
            output,
            withdrawals: vec![],
            estimated_ticks: 0,
        })
    }

    /// Base gas fee for BLS12-381 g2_mul operation.
    pub const MSM_BASE_GAS_FEE: u64 = 22500;

    /// Input length of g2_mul operation.
    pub const MSM_INPUT_LENGTH: usize = 288;

    // Discounts table for G2 MSM as a vector of pairs `[k, discount]`:
    pub static DISCOUNT_TABLE: [u16; 128] = [
        1000, 1000, 923, 884, 855, 832, 812, 796, 782, 770, 759, 749, 740, 732, 724, 717,
        711, 704, 699, 693, 688, 683, 679, 674, 670, 666, 663, 659, 655, 652, 649, 646,
        643, 640, 637, 634, 632, 629, 627, 624, 622, 620, 618, 615, 613, 611, 609, 607,
        606, 604, 602, 600, 598, 597, 595, 593, 592, 590, 589, 587, 586, 584, 583, 582,
        580, 579, 578, 576, 575, 574, 573, 571, 570, 569, 568, 567, 566, 565, 563, 562,
        561, 560, 559, 558, 557, 556, 555, 554, 553, 552, 552, 551, 550, 549, 548, 547,
        546, 545, 545, 544, 543, 542, 541, 541, 540, 539, 538, 537, 537, 536, 535, 535,
        534, 533, 532, 532, 531, 530, 530, 529, 528, 528, 527, 526, 526, 525, 524, 524,
    ];

    /// Implements EIP-2537 G2MSM precompile.
    /// G2 multi-scalar-multiplication call expects `288*k` bytes as an input that is interpreted
    /// as byte concatenation of `k` slices each of them being a byte concatenation
    /// of encoding of G2 point (`256` bytes) and encoding of a scalar value (`32`
    /// bytes).
    /// Output is an encoding of multi-scalar-multiplication operation result - single G2
    /// point (`256` bytes).
    /// See also: <https://eips.ethereum.org/EIPS/eip-2537#abi-for-g2-multiexponentiation>
    pub fn msm<Host: Runtime>(
        handler: &mut EvmHandler<Host>,
        input: &[u8],
        _context: &Context,
        _is_static: bool,
        _transfer: Option<Transfer>,
    ) -> Result<PrecompileOutcome, EthereumError> {
        let input_len = input.len();
        if input_len == 0 || input_len % MSM_INPUT_LENGTH != 0 {
            return Ok(precompile_error(format!(
                "G2MSM input length should be multiple of {}, was {}",
                MSM_INPUT_LENGTH, input_len
            )));
        }

        let k = input_len / MSM_INPUT_LENGTH;
        let required_gas = msm_required_gas(k, &DISCOUNT_TABLE, MSM_BASE_GAS_FEE);

        if let Err(err) = handler.record_cost(required_gas) {
            return Ok(PrecompileOutcome {
                exit_status: ExitReason::Error(err),
                output: vec![],
                withdrawals: vec![],
                estimated_ticks: 0,
            });
        }

        let mut g2_points: Vec<blst_p2> = Vec::with_capacity(k);
        let mut scalars: Vec<u8> = Vec::with_capacity(k * SCALAR_LENGTH);
        for i in 0..k {
            let slice =
                &input[i * MSM_INPUT_LENGTH..i * MSM_INPUT_LENGTH + G2_INPUT_ITEM_LENGTH];
            // BLST batch API for p2_affines blows up when you pass it a point at infinity, so we must
            // filter points at infinity (and their corresponding scalars) from the input.
            if slice.iter().all(|i| *i == 0) {
                continue;
            }

            // NB: Scalar multiplications, MSMs and pairings MUST perform a subgroup check.
            //
            // So we set the subgroup_check flag to `true`
            let p0_aff = match extract_g2_input(slice, true) {
                Ok(p0_aff) => p0_aff,
                Err(outcome) => return Ok(outcome),
            };

            let mut p0 = blst_p2::default();
            // SAFETY: `p0` and `p0_aff` are blst values.
            unsafe { blst_p2_from_affine(&mut p0, &p0_aff) };

            g2_points.push(p0);

            let scalar_input = match extract_scalar_input(
                &input[i * MSM_INPUT_LENGTH + G2_INPUT_ITEM_LENGTH
                    ..i * MSM_INPUT_LENGTH + G2_INPUT_ITEM_LENGTH + SCALAR_LENGTH],
            ) {
                Ok(scalar_input) => scalar_input,
                Err(outcome) => return Ok(outcome),
            };

            scalars.extend_from_slice(&scalar_input.b);
        }

        // Return infinity point if all points are infinity
        if g2_points.is_empty() {
            return Ok(PrecompileOutcome {
                exit_status: ExitReason::Succeed(ExitSucceed::Returned),
                output: [0; 256].into(),
                withdrawals: vec![],
                estimated_ticks: 0,
            });
        }

        let points = p2_affines::from(&g2_points);
        let multiexp = points.mult(&scalars, NBITS);

        let mut multiexp_aff = blst_p2_affine::default();
        // SAFETY: `multiexp_aff` and `multiexp` are blst values.
        unsafe { blst_p2_to_affine(&mut multiexp_aff, &multiexp) };

        let output = encode_g2_point(&multiexp_aff);

        Ok(PrecompileOutcome {
            exit_status: ExitReason::Succeed(ExitSucceed::Returned),
            output,
            withdrawals: vec![],
            estimated_ticks: 0,
        })
    }
}

pub mod pairing {
    use super::*;
    use crate::precompiles::{
        g1::{extract_g1_input, G1_INPUT_ITEM_LENGTH},
        g2::{extract_g2_input, G2_INPUT_ITEM_LENGTH},
        utils::h256_with_last_byte,
    };
    use blst::{
        blst_final_exp, blst_fp12, blst_fp12_is_one, blst_fp12_mul, blst_miller_loop,
    };

    /// Multiplier gas fee for BLS12-381 pairing operation.
    const PAIRING_MULTIPLIER_BASE: u64 = 32600;

    /// Offset gas fee for BLS12-381 pairing operation.
    const PAIRING_OFFSET_BASE: u64 = 37700;

    /// Input length of pairing operation.
    const INPUT_LENGTH: usize = 384;

    /// Pairing call expects 384*k (k being a positive integer) bytes as an inputs
    /// that is interpreted as byte concatenation of k slices. Each slice has the
    /// following structure:
    ///    * 128 bytes of G1 point encoding
    ///    * 256 bytes of G2 point encoding
    ///
    /// Each point is expected to be in the subgroup of order q.
    /// Output is 32 bytes where first 31 bytes are equal to 0x00 and the last byte
    /// is 0x01 if pairing result is equal to the multiplicative identity in a pairing
    /// target field and 0x00 otherwise.
    ///
    /// See also: <https://eips.ethereum.org/EIPS/eip-2537#abi-for-pairing>
    pub fn pairing<Host: Runtime>(
        handler: &mut EvmHandler<Host>,
        input: &[u8],
        _context: &Context,
        _is_static: bool,
        _transfer: Option<Transfer>,
    ) -> Result<PrecompileOutcome, EthereumError> {
        let input_len = input.len();
        if input_len == 0 || input_len % INPUT_LENGTH != 0 {
            return Ok(precompile_error(format!(
                "Pairing input length should be multiple of {INPUT_LENGTH}, was {input_len}"
            )));
        }

        let k = input_len / INPUT_LENGTH;
        let required_gas: u64 = PAIRING_MULTIPLIER_BASE * k as u64 + PAIRING_OFFSET_BASE;

        if let Err(err) = handler.record_cost(required_gas) {
            return Ok(PrecompileOutcome {
                exit_status: ExitReason::Error(err),
                output: vec![],
                withdrawals: vec![],
                estimated_ticks: 0,
            });
        }

        // Accumulator for the fp12 multiplications of the miller loops.
        let mut acc = blst_fp12::default();
        for i in 0..k {
            // NB: Scalar multiplications, MSMs and pairings MUST perform a subgroup check.
            //
            // So we set the subgroup_check flag to `true`
            let p1_aff = match extract_g1_input(
                &input[i * INPUT_LENGTH..i * INPUT_LENGTH + G1_INPUT_ITEM_LENGTH],
                true,
            ) {
                Ok(p1_aff) => p1_aff,
                Err(outcome) => return Ok(outcome),
            };

            // NB: Scalar multiplications, MSMs and pairings MUST perform a subgroup check.
            //
            // So we set the subgroup_check flag to `true`
            let p2_aff = match extract_g2_input(
                &input[i * INPUT_LENGTH + G1_INPUT_ITEM_LENGTH
                    ..i * INPUT_LENGTH + G1_INPUT_ITEM_LENGTH + G2_INPUT_ITEM_LENGTH],
                true,
            ) {
                Ok(p2_aff) => p2_aff,
                Err(outcome) => return Ok(outcome),
            };

            if i > 0 {
                // After the first slice (i>0) we use cur_ml to store the current
                // miller loop and accumulate with the previous results using a fp12
                // multiplication.
                let mut cur_ml = blst_fp12::default();
                let mut res = blst_fp12::default();
                // SAFETY: `res`, `acc`, `cur_ml`, `p1_aff` and `p2_aff` are blst values.
                unsafe {
                    blst_miller_loop(&mut cur_ml, &p2_aff, &p1_aff);
                    blst_fp12_mul(&mut res, &acc, &cur_ml);
                }
                acc = res;
            } else {
                // On the first slice (i==0) there is no previous results and no need
                // to accumulate.
                // SAFETY: `acc`, `p1_aff` and `p2_aff` are blst values.
                unsafe {
                    blst_miller_loop(&mut acc, &p2_aff, &p1_aff);
                }
            }
        }

        // SAFETY: `ret` and `acc` are blst values.
        let mut ret = blst_fp12::default();
        unsafe {
            blst_final_exp(&mut ret, &acc);
        }

        let mut result: u8 = 0;
        // SAFETY: `ret` is a blst value.
        unsafe {
            if blst_fp12_is_one(&ret) {
                result = 1;
            }
        }

        let output = h256_with_last_byte(result).as_bytes().to_vec();

        Ok(PrecompileOutcome {
            exit_status: ExitReason::Succeed(ExitSucceed::Returned),
            output,
            withdrawals: vec![],
            estimated_ticks: 0,
        })
    }
}

pub mod map {
    use super::*;
    use crate::precompiles::{
        g1::encode_g1_point,
        g2::{check_canonical_fp2, encode_g2_point},
        utils::{fp_from_bendian, remove_padding, PADDED_FP2_LENGTH, PADDED_FP_LENGTH},
    };
    use blst::{
        blst_map_to_g1, blst_map_to_g2, blst_p1, blst_p1_affine, blst_p1_to_affine,
        blst_p2, blst_p2_affine, blst_p2_to_affine,
    };

    /// Base gas fee for BLS12-381 map_fp_to_g1 operation.
    const MAP_FP_TO_G1_BASE: u64 = 5500;

    /// Field-to-curve call expects 64 bytes as an input that is interpreted as an
    /// element of Fp. Output of this call is 128 bytes and is an encoded G1 point.
    /// See also: <https://eips.ethereum.org/EIPS/eip-2537#abi-for-mapping-fp-element-to-g1-point>
    pub fn fp_to_g1<Host: Runtime>(
        handler: &mut EvmHandler<Host>,
        input: &[u8],
        _context: &Context,
        _is_static: bool,
        _transfer: Option<Transfer>,
    ) -> Result<PrecompileOutcome, EthereumError> {
        if let Err(err) = handler.record_cost(MAP_FP_TO_G1_BASE) {
            return Ok(PrecompileOutcome {
                exit_status: ExitReason::Error(err),
                output: vec![],
                withdrawals: vec![],
                estimated_ticks: 0,
            });
        }

        if input.len() != PADDED_FP_LENGTH {
            return Ok(precompile_error(format!(
                "MAP_FP_TO_G1 input should be {PADDED_FP_LENGTH} bytes, was {}",
                input.len()
            )));
        }

        let input_p0 = match remove_padding(input) {
            Ok(input_p0) => input_p0,
            Err(outcome) => return Ok(outcome),
        };
        let fp = match fp_from_bendian(input_p0) {
            Ok(fp) => fp,
            Err(outcome) => return Ok(outcome),
        };

        let mut p = blst_p1::default();
        // SAFETY: `p` and `fp` are blst values.
        // Third argument is unused if null.
        unsafe { blst_map_to_g1(&mut p, &fp, core::ptr::null()) };

        let mut p_aff = blst_p1_affine::default();
        // SAFETY: `p_aff` and `p` are blst values.
        unsafe { blst_p1_to_affine(&mut p_aff, &p) };

        let output = encode_g1_point(&p_aff);

        Ok(PrecompileOutcome {
            exit_status: ExitReason::Succeed(ExitSucceed::Returned),
            output,
            withdrawals: vec![],
            estimated_ticks: 0,
        })
    }

    /// Base gas fee for BLS12-381 map_fp2_to_g2 operation.
    const MAP_FP2_TO_G2_BASE: u64 = 23800;

    /// Field-to-curve call expects 128 bytes as an input that is interpreted as
    /// an element of Fp2. Output of this call is 256 bytes and is an encoded G2
    /// point.
    /// See also: <https://eips.ethereum.org/EIPS/eip-2537#abi-for-mapping-fp2-element-to-g2-point>
    pub fn fp2_to_g2<Host: Runtime>(
        handler: &mut EvmHandler<Host>,
        input: &[u8],
        _context: &Context,
        _is_static: bool,
        _transfer: Option<Transfer>,
    ) -> Result<PrecompileOutcome, EthereumError> {
        if let Err(err) = handler.record_cost(MAP_FP2_TO_G2_BASE) {
            return Ok(PrecompileOutcome {
                exit_status: ExitReason::Error(err),
                output: vec![],
                withdrawals: vec![],
                estimated_ticks: 0,
            });
        }

        if input.len() != PADDED_FP2_LENGTH {
            return Ok(precompile_error(format!(
                "MAP_FP2_TO_G2 input should be {PADDED_FP2_LENGTH} bytes, was {}",
                input.len()
            )));
        }

        let input_p0_x = match remove_padding(&input[..PADDED_FP_LENGTH]) {
            Ok(input_p0_x) => input_p0_x,
            Err(outcome) => return Ok(outcome),
        };
        let input_p0_y = match remove_padding(&input[PADDED_FP_LENGTH..PADDED_FP2_LENGTH])
        {
            Ok(input_p0_y) => input_p0_y,
            Err(outcome) => return Ok(outcome),
        };
        let fp2 = match check_canonical_fp2(input_p0_x, input_p0_y) {
            Ok(fp2) => fp2,
            Err(outcome) => return Ok(outcome),
        };

        let mut p = blst_p2::default();
        // SAFETY: `p` and `fp2` are blst values.
        // Third argument is unused if null.
        unsafe { blst_map_to_g2(&mut p, &fp2, core::ptr::null()) };

        let mut p_aff = blst_p2_affine::default();
        // SAFETY: `p_aff` and `p` are blst values.
        unsafe { blst_p2_to_affine(&mut p_aff, &p) };

        let output = encode_g2_point(&p_aff);

        Ok(PrecompileOutcome {
            exit_status: ExitReason::Succeed(ExitSucceed::Returned),
            output,
            withdrawals: vec![],
            estimated_ticks: 0,
        })
    }

    #[cfg(test)]
    mod test {
        use super::*;
        use crate::{
            account_storage::init_account_storage, configuration::EVMVersion,
            precompiles::precompile_set, transaction_layer_data::CallContext,
        };
        use primitive_types::{H160, U256};
        use tezos_ethereum::{
            access_list::empty_access_list,
            block::{BlockConstants, BlockFees},
        };
        use tezos_evm_runtime::runtime::MockKernelHost;

        fn dummy_first_block() -> BlockConstants {
            let block_fees = BlockFees::new(
                U256::one(),
                U256::from(12345),
                U256::from(2_000_000_000_000u64),
            );
            BlockConstants::first_block(
                U256::zero(),
                U256::one(),
                block_fees,
                u64::MAX,
                H160::zero(),
            )
        }

        #[test]
        fn sanity_test() {
            let mut mock_runtime = MockKernelHost::default();
            let block = dummy_first_block();
            let config = EVMVersion::current_test_config();
            let precompiles = precompile_set(false, config.bls12_381_enabled);
            let mut evm_account_storage = init_account_storage().unwrap();

            let mut handler = EvmHandler::new(
                &mut mock_runtime,
                &mut evm_account_storage,
                H160::zero(),
                &block,
                &config,
                &precompiles,
                U256::zero(),
                None,
                empty_access_list(),
            );

            handler
                .begin_initial_transaction(
                    CallContext {
                        is_static: false,
                        is_creation: false,
                    },
                    None,
                )
                .unwrap();

            let input = hex::decode("000000000000000000000000000000006900000000000000636f6e7472616374595a603f343061cd305a03f40239f5ffff31818185c136bc2595f2aa18e08f17").unwrap();
            let fail = map::fp_to_g1(
                &mut handler,
                &input,
                &Context {
                    address: H160::zero(),
                    caller: H160::zero(),
                    apparent_value: U256::zero(),
                },
                false,
                None,
            );

            assert_eq!(
                fail,
                Ok(precompile_error("non-canonical fp value".to_string()))
            );
        }
    }
}
