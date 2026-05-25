(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** S6 regression — Pro-rata slash across two external stakers.

    Component:  Protocol (staking) / formal conformance regression
    Reference:  UNCOVERED_EDGE_CASES.md §"Tier 2 — Multi-staker
                interactions" / "S6 — Two external stakers, one
                denounced baker".  Tier-2 P3.
    Status:     GREEN expected.  On RED: likely (a)/(a') divergence on
                pseudotoken-share attribution under slash with multiple
                external stakers — file a Finding per
                CONFORMANCE_POLICY.md §Phase 2.

    What this scenario pins.  Two external stakers (idx 0 and 1) hold
    distinct share balances.  After a Denounce + tick, the
    pool's [stk_staked_frozen] and [stk_total_shares] update; per-
    staker shares stay constant; tez backing each staker's shares
    drops pro-rata (= the slash percentage).  Spec's [apply_one_pending]
    does not touch [stk_total_shares] or per-staker [stk_ledger]
    entries; the pool-level [stk_staked_frozen] reduction is
    distributed implicitly through the redemption rate.

    Property targeted: P2 (share supply conservation) with a non-
    trivial [stk_ledger] (≥ 2 entries) crossing a slash event.  The
    [check_projection] hook verifies per-staker pseudotoken balances
    against proto's [Staking_pseudotokens_storage] at every step.

    Cycle arithmetic (test_constants).
      C_init = 4 (post-build).
      preamble (no cycle bump):
        SetDelegate(1, 0)        — staker 1 joins baker_0's pool
        ExternalStake(1, 100M)   — staker 1's first stake
        ExternalStake(0, 50M)    — staker 0 tops up
        SelfUnstake drop         — drop self_stake to safe-min + 500M
      then TickCycle × d=4         — chain advances to cycle 8
      follow_up:
        Denounce 8               — Double_baking at the current cycle
        TickCycle × 2             — slash applies via apply_one_pending
                                   in the next tick. *)

open Staking_machine

let run_s6 () =
  let open Lwt_result_syntax in
  let specs = {baker_self_stake = 500_000_000; staker_amount = 200_000_000} in
  let* blk0, n0, env = build specs in
  let steps = Staking_differential.scenario_s6_multi_staker_slash env n0 in
  if steps = [] then
    Stdlib.failwith "S6: scenario builder returned empty step list" ;
  let* _ = ValidationMachine.run env steps (blk0, n0) in
  return ()

let extract_qcheck_tzresult p =
  match Lwt_main.run p with
  | Ok () -> true
  | Error err ->
      QCheck2.Test.fail_reportf
        "tzresult Error: %a"
        Error_monad.pp_print_trace
        err

let test_s6 =
  QCheck2.Test.make
    ~name:"staking_s6_multi_staker_slash"
    ~count:1
    ~print:(fun () ->
      "S6 — Pro-rata slash across two external stakers under \
       Double_baking denunciation")
    (QCheck2.Gen.return ())
    (fun () -> extract_qcheck_tzresult (run_s6 ()))

let () =
  Alcotest.run
    "staking-regressions"
    [("s6_multi_staker_slash", [QCheck_alcotest.to_alcotest test_s6])]
