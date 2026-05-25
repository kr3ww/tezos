(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** S4 regression — ExternalUnstake by a staker with orphan shares.

    Component:  Protocol (staking) / formal conformance regression
    Reference:  UNCOVERED_EDGE_CASES.md §"Tier 1 — Fully-slashed pool
                interactions" / "S4 — ExternalUnstake by a staker with
                orphan shares".  Tier-1 P2.
    Status:     GREEN expected.  On RED: likely (a)/(a') divergence on
                the do_request_unstake Sub-case A path
                ([u > 0 ∧ L = 0]) — file a Finding per
                CONFORMANCE_POLICY.md §Phase 2.

    What this scenario exercises.  The orphan-shares state
    [stk_staked_frozen = 0 ∧ stk_total_shares > 0] arising from a
    100 %-Denounce slash, then [ExternalUnstake] from the staker.
    Spec's [do_request_unstake] (`ConsensusStakingSpec.v::do_request_
    unstake`) runs Sub-case A:

      Let u = staker_lookup caller (stk_ledger sigma).
      Sub-case A guard: u > 0 ∧ L = 0  (where L = stk_staked_frozen).
      Action: burn all u shares, queue a zero-tez unstake request at
              ureq_cycle = current_cycle.

    Proto's `Staking_storage.request_unstake` is expected to take the
    same path: with `staked_frozen = 0`, the redeem returns 0 tez; the
    staker's shares are burned; a zero-tez request joins the queue.

    Lockstep: model's [stk_total_shares] post-unstake equals proto's
    [staking_denominator]; both lose exactly the staker's u shares.
    [stk_staked_frozen] stays 0 on both sides.

    Difference from S1 / S3.  S1 exits the orphan state via
    ChangeDelegate (which ALSO burns the staker's shares via the
    implicit unstake, Sub-case A).  S3 covers Finalize after slash.
    S4 directly tests the [ExternalUnstake] entrypoint (T2) under
    orphan-shares — the same Sub-case A code path, but invoked
    explicitly rather than via the implicit unstake in
    [do_change_delegate].

    Fixture.  [params_pdb100] / [test_constants_pdb100].

    Cycle arithmetic.
      C_init = 4.
      c=4    ExternalStake(0, 100M)   → 200 M position.
      c=5–9  TickCycle × 5             → snapshots populated.
      c=9    Denounce 9                → pending += (9, 100 %).
      c=10   TickCycle                 → slash deferred.
      c=11   TickCycle                 → slash applied.  sf → 0,
                                        ts retained (orphan).
      c=11   ExternalUnstake(0, 100M)  → Sub-case A: u > 0 ∧ L = 0.
                                        Burn u shares; ts → 0.
                                        Queue zero-tez request.
                                        Lockstep ✓.

    Property checked.  Strict integer equality on the three projection
    fields after every step. *)

open Staking_machine

let scenario _env _sigma =
  [
    (* c=4 — staker tops up to 200 M total position. *)
    ExternalStake (0, 100_000_000);
    (* c=5..9 — populate initial_frz snapshots for cycle 9. *)
    TickCycle;
    TickCycle;
    TickCycle;
    TickCycle;
    TickCycle;
    (* c=9 — Denounce at current cycle. *)
    Denounce 9;
    (* c=10 — slash deferred. *)
    TickCycle;
    (* c=11 — slash applied; sf → 0, ts retained (orphan). *)
    TickCycle;
    (* c=11 — ExternalUnstake from orphan-shares state.  Sub-case A:
       u > 0 ∧ L = 0 → burn u shares, zero-tez request. *)
    ExternalUnstake (0, 100_000_000);
  ]

let run_s4 () =
  let open Lwt_result_syntax in
  let specs = {baker_self_stake = 200_000_000; staker_amount = 100_000_000} in
  let* blk0, sigma0, env =
    build ~params:params_pdb100 ~test_constants:test_constants_pdb100 specs
  in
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

let test_s4 =
  QCheck2.Test.make
    ~name:"staking_s4_unstake_orphan_shares"
    ~count:1
    ~print:(fun () ->
      "S4 — ExternalUnstake from orphan-shares state (sub-case A: u > 0 ∧ L = 0)")
    (QCheck2.Gen.return ())
    (fun () -> extract_qcheck_tzresult (run_s4 ()))

let () =
  Alcotest.run
    "staking-regressions"
    [("s4_unstake_orphan_shares", [QCheck_alcotest.to_alcotest test_s4])]
