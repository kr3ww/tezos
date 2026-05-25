(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** S7 regression — Two stakers; one ChangeDelegates after slash; the
    remaining staker is the last redeemer.

    Component:  Protocol (staking) / formal conformance regression
    Reference:  UNCOVERED_EDGE_CASES.md §"Tier 2 — Multi-staker
                interactions" / "S7 — Two external stakers, one
                changes delegate after slash, the other stays".
                Tier-2 P3.
    Status:     GREEN expected.  On RED: likely (a)/(a') divergence on
                P5 (last-redeemer exactness) when the exiting staker's
                share burn perturbs the remaining staker's redemption
                rate post-slash — file a Finding per
                CONFORMANCE_POLICY.md §Phase 2.

    What this scenario pins.  Two external stakers (idx 0 and 1) hold
    distinct share balances; a Denounce slashes the pool; staker 1
    ChangeDelegates (T7) which burns all their shares and queues an
    unstake against the old delegate; staker 0 then ExternalUnstakes
    their full holding and Finalizes after the unstake-deposits
    period elapses.  At Finalize time, staker 0 is the last redeemer
    of the pool, so [redeem(u, sf, u) = sf] (P5) must hold and the
    payout reflects only the slash deductions in the slashable window.

    Property targeted: P5 (last-redeemer exactness) over a multi-
    staker pool that has been perturbed by both a slash and a per-
    staker T7 exit.

    Cycle arithmetic (test_constants).
      C_init = 4 (post-build).
      preamble (no cycle bump):
        SetDelegate(1, 0)        — staker 1 joins baker_0's pool
        ExternalStake(1, 200M)   — staker 1's first stake
        ExternalStake(0, 50M)    — staker 0 tops up
        SelfUnstake drop         — drop self_stake to safe-min + 500M
      then TickCycle × d=4         — chain advances to cycle 8
      post_slash:
        Denounce 8               — Double_baking
        TickCycle × 2
        ChangeDelegate 1         — staker 1 exits, burns all shares
        TickCycle
      tail:
        ExternalUnstake (0, ...) — staker 0 unstakes their full
                                   pseudotoken-redeemed tez at the
                                   post-slash exchange rate
        TickCycle × (d+r)         — wait past finalize-eligible cycle
        Finalize                 — staker 0 collects payout

    Reachability.  Reachable after Finding 7n (cycle-frame fix,
    2026-05-07) AND Finding 7o (`baking_safe_minimum_mutez` bumped
    from 15 G to 100 G mutez so baker_0 retains a reliable slot
    share against the 6 other bootstrap bakers, 2026-05-07). *)

open Staking_machine

let run_s7 () =
  let open Lwt_result_syntax in
  let specs = {baker_self_stake = 500_000_000; staker_amount = 200_000_000} in
  let* blk0, n0, env = build specs in
  let steps =
    Staking_differential.scenario_s7_change_delegate_after_slash env n0
  in
  if steps = [] then
    Stdlib.failwith "S7: scenario builder returned empty step list" ;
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

let test_s7 =
  QCheck2.Test.make
    ~name:"staking_s7_change_delegate_after_slash"
    ~count:1
    ~print:(fun () ->
      "S7 — Two stakers; staker 1 ChangeDelegates after slash; staker \
       0 last-redeemer Finalize")
    (QCheck2.Gen.return ())
    (fun () -> extract_qcheck_tzresult (run_s7 ()))

let () =
  Alcotest.run
    "staking-regressions"
    [
      ( "s7_change_delegate_after_slash",
        [QCheck_alcotest.to_alcotest test_s7] );
    ]
