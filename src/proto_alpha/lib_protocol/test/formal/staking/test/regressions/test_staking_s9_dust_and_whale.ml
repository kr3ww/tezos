(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** S9 regression — Dust + whale staker under slash.

    Component:  Protocol (staking) / formal conformance regression
    Reference:  UNCOVERED_EDGE_CASES.md §"Tier 2 — Multi-staker
                interactions" / "S9 — Dust staker + whale staker in
                the same pool under slash".  Tier-2 P3.
    Status:     GREEN expected.  On RED: likely (a)/(a') divergence on
                share-vs-tez rounding under extreme stake-size
                asymmetry — file a Finding per CONFORMANCE_POLICY.md
                §Phase 2.

    What this scenario pins.  Stake-size asymmetry: staker 0 stakes
    1B mutez (whale); staker 1 stakes 1 mutez (dust) on a fresh
    addition.  At first staker_1 admission, [stk_staked_frozen] is
    non-zero (whale has staked already), so [do_mint] uses
    [floor(1 * total_shares / staked_frozen)] which rounds the dust
    staker's share count down — the spec mints a non-negative integer
    share count at this rounding boundary, and proto must agree.
    A subsequent Denounce slashes the pool; per-staker share
    attribution must remain in lockstep across the slash.

    Property targeted: P2 (share supply conservation) at a 1B-vs-1
    mutez stake-size ratio crossing a Denounce event.  The
    [check_projection] hook verifies per-staker pseudotoken balances
    after every step, including the dust-staker's potentially-zero
    redemption rate.

    Cycle arithmetic (test_constants).
      C_init = 4 (post-build).
      preamble (no cycle bump):
        SetDelegate(1, 0)        — staker 1 joins baker_0's pool
        ExternalStake(0, 1B)     — whale stakes
        ExternalStake(1, 1)      — dust: 1 mutez → floor((ts+0) * 1 /
                                   sf') shares (>= 0)
        SelfUnstake drop         — drop self_stake to safe-min + 500M
      then TickCycle × d=4         — chain advances to cycle 8
      follow_up:
        Denounce 8               — Double_baking at the current cycle
        TickCycle × 2             — slash applies via apply_one_pending. *)

open Staking_machine

let run_s9 () =
  let open Lwt_result_syntax in
  let specs = {baker_self_stake = 500_000_000; staker_amount = 200_000_000} in
  let* blk0, n0, env = build specs in
  let steps = Staking_differential.scenario_s9_dust_and_whale env n0 in
  if steps = [] then
    Stdlib.failwith "S9: scenario builder returned empty step list" ;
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

let test_s9 =
  QCheck2.Test.make
    ~name:"staking_s9_dust_and_whale"
    ~count:1
    ~print:(fun () ->
      "S9 — 1B-vs-1 mutez whale-vs-dust stakers in the same pool, \
       crossing a Denounce")
    (QCheck2.Gen.return ())
    (fun () -> extract_qcheck_tzresult (run_s9 ()))

let () =
  Alcotest.run
    "staking-regressions"
    [("s9_dust_and_whale", [QCheck_alcotest.to_alcotest test_s9])]
