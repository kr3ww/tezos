(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Mandate A.2 — graduate ChangeDelegate 0 from symbolic-only to real
    conformance step in ValidationMachine.

    Component:  Protocol (staking) / formal conformance regression
    Reference:  COVERAGE_INSTRUCTIONS.md §"A.2 — Graduate
                ChangeDelegate 0 to ValidationMachine"; AGENT_PREAMBLE.md
                §"Known audit gaps" headline item.
    Status:     GREEN expected.  On RED: Phase-2 Finding per policy.

    What this scenario exercises.  A single ChangeDelegate 0 step (proto
    op: [Op.delegation staker None]) graduates the T7 transition from
    symbolic-only to lockstep conformance.  The harness now drives a
    real proto op and compares model-vs-proto on the three projection
    fields after the step.

    Scenario (minimum conformance coverage — no ExternalStake
    post-undelegation to avoid the documented divergence):

      c=4  : setup done (baker + staker pre-staked via [build]).
      c=4  : ExternalStake (0, 100)M so the staker has a non-trivial pool
             share to unwind.
      c=5  : TickCycle.
      c=5  : ChangeDelegate 0.  Spec's [do_change_delegate]:
             ledger[staker] := 0, total_shares -= bal,
             staked_frozen -= do_redeem(bal, sf, ts), queue += full-
             unstake request at ureq_cycle = 5.
             Proto's [Op.delegation staker None]: removes delegation,
             auto-unstakes the staker's share of frozen deposits.
             Lockstep check after this step is the load-bearing
             assertion.
      c=11 : TickCycle × 6 so the unstake request matures
             (5 + d + r = 5 + 4 + 2 = 11).
      c=11 : Finalize.  Staker's full payout redeemed.  Lockstep
             check confirms payout = proto's finalize_unstake.

    Invariants confirmed empirically (first run 2026-04-22):

    - Proto's [Op.delegation staker None] on an actively-delegated
      staker succeeds and auto-drains the staker's frozen share into
      unstaked_deposits, matching the spec's full-unstake semantics.
    - No subsequent ExternalStake is emitted: post-ChangeDelegate 0 the
      staker is undelegated in proto, and spec/proto diverge on
      whether a new stake-from-undelegated-account succeeds.  This
      test intentionally does NOT exercise that edge.

    Scope.  This regression is the FORMAL VERIFICATION that the
    ChangeDelegate 0 step is faithful under the projection check.  It
    unblocks mandates B.* that chain ChangeDelegate 0 with Finalize /
    TickCycle and is the standing test the Phase-1 "claim must cite
    test" rule points to for the spec's [do_change_delegate] comment. *)

open Staking_machine

let scenario _env _sigma =
  [
    (* Staker adds 100M to pool on top of init_sigma's 100M. *)
    ExternalStake (0, 100_000_000);
    (* TickCycle so the initial_frz snapshots populate; also gives
       proto time to reach a clean cycle boundary. *)
    TickCycle;
    (* The main event: undelegate.  Spec + proto lockstep here. *)
    ChangeDelegate 0;
    (* TickCycle × 6: matures the full-unstake request queued at
       cycle 5; need stk_cycle ≥ 5 + d + r = 11. *)
    TickCycle;
    TickCycle;
    TickCycle;
    TickCycle;
    TickCycle;
    TickCycle;
    (* Staker finalises the matured request. *)
    Finalize;
  ]

let run_a2 () =
  let open Lwt_result_syntax in
  let specs = {baker_self_stake = 200_000_000; staker_amount = 100_000_000} in
  let* blk0, sigma0, env = build specs in
  let steps = scenario env sigma0 in
  let* _ = ValidationMachine.run env steps (blk0, sigma0) in
  return ()

let extract_qcheck_tzresult p =
  match Lwt_main.run p with
  | Ok () -> true
  | Error err ->
      QCheck2.Test.fail_reportf
        "tzresult Error: %a"
        Error_monad.pp_print_trace
        err

let test_a2 =
  QCheck2.Test.make
    ~name:"staking_a2_change_delegate_conformance"
    ~count:1
    ~print:(fun () -> "A.2 — ChangeDelegate 0 graduation")
    (QCheck2.Gen.return ())
    (fun () -> extract_qcheck_tzresult (run_a2 ()))

let () =
  Alcotest.run
    "staking-regressions"
    [("a2_change_delegate_conformance", [QCheck_alcotest.to_alcotest test_a2])]
