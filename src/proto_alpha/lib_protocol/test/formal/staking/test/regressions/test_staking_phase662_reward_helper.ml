(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Phase 6.6.2.a smoke — exercise [per_block_baker_reward_for] under
    both [test_constants] (zero issuance → expect 0) and
    [test_constants_with_issuance] (non-zero → expect > 0).

    Validates the OCaml glue between the spec's [RewardFormula] and
    the harness, ahead of Phase 6.6.2.b's auto-injection in
    [ValidationMachine.apply_step]. *)

open Staking_machine

let tc_zero_issuance () =
  let r = per_block_baker_reward_for test_constants in
  let r_int = StakingModel.Mutez.to_int r in
  if r_int <> 0 then
    Alcotest.failf
      "Phase 6.6.2.a: per_block_baker_reward_for test_constants = %d, expected \
       0 (test_constants has base_total_issued_per_minute = Tez.zero)."
      r_int

let tc_with_issuance () =
  let r = per_block_baker_reward_for test_constants_with_issuance in
  let r_int = StakingModel.Mutez.to_int r in
  if r_int <= 0 then
    Alcotest.failf
      "Phase 6.6.2.a: per_block_baker_reward_for test_constants_with_issuance \
       = %d, expected > 0 (issuance weights are non-zero in this fixture)."
      r_int

let () =
  Alcotest.run
    "staking-regressions"
    [
      ( "phase662_reward_helper",
        [
          Alcotest.test_case "zero issuance → reward = 0" `Quick tc_zero_issuance;
          Alcotest.test_case
            "non-zero issuance → reward > 0"
            `Quick
            tc_with_issuance;
        ] );
    ]
