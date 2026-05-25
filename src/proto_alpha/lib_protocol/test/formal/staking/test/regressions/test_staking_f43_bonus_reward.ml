(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Finding F-43 — per-block bonus reward to block_producer not
    modelled (lens-1 second-pass top-5).

    Closure scope: this regression PINS the spec's bonus formula
    (already implemented in Phase 6.6.6, 2026-05-01) against
    proto's [bonus_per_slot * slots_attested].  The lens-3 verdict
    that "bonus omitted on the empirical finding that under
    consensus_threshold_size = 0 the bonus reward sums to zero per
    block" was based on PRE-Phase-6.6.6 state and does not reflect
    current spec.  Per DIVERGENCE_POLICY §Verification-absorption
    pattern, F-43 closure is "verified during Phase 6.6.6 walk +
    Phase 7 walk".  This regression makes the closure observable.

    Spec formula (Phase 6.6.6, [theories/RewardFormula.v]):
    \[
      \mathsf{per\_block\_proposer\_reward} = \mathsf{per\_block\_fixed\_reward}
                                            + \mathsf{per\_block\_bonus\_reward}
    \]
    where [per_block_bonus_reward = (full / committee_size) * slots_attested]
    matches proto's [Apply.apply_manager_operations] credit of
    [bonus_per_slot * slots_attested] per-slot-floored.

    Three cases:

    - **Bonus zero under consensus_threshold_size = 0**: with
      [slots_attested = 0] (default test_constants regime), bonus
      = 0 → per_block_proposer_reward = per_block_fixed_reward only.
      Pre-Phase-6.6.6 behavior preserved as a degenerate case.

    - **Bonus positive at full attestation**: with [slots_attested
      = committee_size > 0], bonus = full × 1 = full bonus weight
      (modulo per-slot rounding).  Surfaces the F-43 gap: pre-Phase-
      6.6.6 spec returned 0; post-closure spec returns positive.

    - **Per-slot rounding precision**: spec floors [full /
      committee_size] ONCE per slot, then multiplies.  Mirrors
      proto's [bonus_per_slot * slots_attested] to bit-exactness.

    Status: GREEN expected.  On RED: re-open F-43 (likely the
    Phase-6.6.6 bonus formula regressed). *)

(* -------------------------------------------------------------------------- *)
(*  Bonus zero when no slots attested                                         *)
(* -------------------------------------------------------------------------- *)

let weights : StakingModel.issuance_weights =
  {
    iw_base_total_issued_per_minute = StakingModel.Mutez.of_int 85_007_812;
    iw_baking_reward_fixed_portion_weight = 5_120;
    iw_baking_reward_bonus_weight = 5_120;
    iw_attesting_reward_weight = 10_240;
    iw_other_weights_sum = 0;
  }

let block_delay_seconds = 8

let ai_coeff_num = 1

let ai_coeff_den = 1

let tc_bonus_zero_at_zero_slots () =
  let bonus =
    StakingModel.per_block_bonus_reward
      weights
      block_delay_seconds
      ~ai_coeff_num
      ~ai_coeff_den
      ~slots_attested:0
      ~committee_size:7000
  in
  Alcotest.(check int)
    "bonus = 0 when no slots attested (degenerate consensus_threshold_size = 0 \
     regime)"
    0
    (StakingModel.Mutez.to_int bonus)

(* -------------------------------------------------------------------------- *)
(*  Bonus positive at full attestation                                        *)
(* -------------------------------------------------------------------------- *)

let tc_bonus_positive_at_full_attestation () =
  let committee_size = 7000 in
  let bonus_full =
    StakingModel.per_block_bonus_reward
      weights
      block_delay_seconds
      ~ai_coeff_num
      ~ai_coeff_den
      ~slots_attested:committee_size
      ~committee_size
  in
  Alcotest.(check bool)
    "bonus > 0 when slots_attested = committee_size (Phase 6.6.6 closure)"
    true
    (StakingModel.Mutez.to_int bonus_full > 0)

(* -------------------------------------------------------------------------- *)
(*  Per-slot rounding: bonus(slots) = (full/committee_size) * slots           *)
(* -------------------------------------------------------------------------- *)

let tc_bonus_per_slot_rounding () =
  let committee_size = 7000 in
  (* bonus(slots = 1) = (full / committee_size) * 1 = floor(full / committee_size) *)
  let bonus_one_slot =
    StakingModel.per_block_bonus_reward
      weights
      block_delay_seconds
      ~ai_coeff_num
      ~ai_coeff_den
      ~slots_attested:1
      ~committee_size
  in
  let bonus_two_slots =
    StakingModel.per_block_bonus_reward
      weights
      block_delay_seconds
      ~ai_coeff_num
      ~ai_coeff_den
      ~slots_attested:2
      ~committee_size
  in
  Alcotest.(check int)
    "bonus(slots=2) = 2 * bonus(slots=1) (per-slot floor matches proto's \
     [bonus_per_slot * slots_attested])"
    (2 * StakingModel.Mutez.to_int bonus_one_slot)
    (StakingModel.Mutez.to_int bonus_two_slots) ;
  ignore bonus_two_slots

(* -------------------------------------------------------------------------- *)
(*  Proposer reward = fixed + bonus                                           *)
(* -------------------------------------------------------------------------- *)

let tc_proposer_reward_decomposition () =
  let committee_size = 7000 in
  let slots_attested = 4_667 in (* arbitrary, well within committee *)
  let fixed =
    StakingModel.per_block_fixed_reward
      weights
      block_delay_seconds
      ~ai_coeff_num
      ~ai_coeff_den
  in
  let bonus =
    StakingModel.per_block_bonus_reward
      weights
      block_delay_seconds
      ~ai_coeff_num
      ~ai_coeff_den
      ~slots_attested
      ~committee_size
  in
  let proposer =
    StakingModel.per_block_proposer_reward
      weights
      block_delay_seconds
      ~ai_coeff_num
      ~ai_coeff_den
      ~slots_attested
      ~committee_size
  in
  Alcotest.(check int)
    "per_block_proposer_reward = per_block_fixed_reward + per_block_bonus_reward"
    (StakingModel.Mutez.to_int fixed + StakingModel.Mutez.to_int bonus)
    (StakingModel.Mutez.to_int proposer)

let () =
  Alcotest.run
    "staking-regressions-f43"
    [
      ( "f43_bonus_reward",
        [
          Alcotest.test_case
            "bonus = 0 at slots_attested = 0 (degenerate regime)"
            `Quick
            tc_bonus_zero_at_zero_slots;
          Alcotest.test_case
            "bonus > 0 at slots_attested = committee_size (closure)"
            `Quick
            tc_bonus_positive_at_full_attestation;
          Alcotest.test_case
            "per-slot rounding: bonus(2 slots) = 2 × bonus(1 slot)"
            `Quick
            tc_bonus_per_slot_rounding;
          Alcotest.test_case
            "per_block_proposer_reward = fixed + bonus"
            `Quick
            tc_proposer_reward_decomposition;
        ] );
    ]
