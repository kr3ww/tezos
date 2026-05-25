(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** S5 regression — ExternalStake into a fully-slashed pool
    (orphan-shares state).  SYMMETRIC REJECTION test.

    Component:  Protocol (staking) / formal conformance regression
    Reference:  UNCOVERED_EDGE_CASES.md §"Tier 1 — Fully-slashed pool
                interactions" / "S5 — ExternalStake into a fully-slashed
                pool".  Tier-1 P2.
    Status:     RED-by-design (run does NOT complete Ok).  GREEN means
                EITHER spec lost its C14 guard OR proto silently relaxed
                its `Cannot_stake_on_fully_slashed_delegate` rejection —
                investigate before marking the Finding resolved.

    What this scenario pins.  Spec's [do_stake] external case
    (`ConsensusStakingSpec.v::do_stake` Case 2):

      else if Z.eqb (stk_staked_frozen sigma) 0 && Z.ltb 0 (stk_total_shares sigma)
      then None  (* C14 guard *)

    rejects [ExternalStake] when [sf = 0 ∧ ts > 0] (the orphan-shares
    state).  Proto's [Staking_storage.stake] entrypoint raises
    `Cannot_stake_on_fully_slashed_delegate` (`stake_storage.ml`).

    The lockstep check therefore expects BOTH sides to reject the
    operation symmetrically.  This test wraps the whole [Validation
    Machine.run] in a try/Ok/Error guard and asserts NOT Ok — the
    same pattern used by `test_staking_a2_post_changedelegate_
    externalstake.ml` (Finding 6 reproducer, closed (a') 2026-04-22).

    Difference from S1.  S1 EXITS the orphan-shares state by emitting
    ChangeDelegate (drops staker from `stk_delegated_set`,
    Sub-case A burns the orphan shares, taking ts → 0) followed by
    SetDelegate (re-registers).  After ChangeDelegate the boot path
    [sf = 0 ∧ ts = 0] is open and [ExternalStake] succeeds.  S5
    OMITS the ChangeDelegate — the staker still holds u > 0 shares
    and ts > 0, so the C14 guard fires.

    Fixture.  [params_pdb100] / [test_constants_pdb100].

    Cycle arithmetic.
      C_init = 4.
      c=4    ExternalStake(0, 100M)   → 200 M position.
      c=5–9  TickCycle × 5             → snapshots populated.
      c=9    Denounce 9                → pending += (9, 100 %).
      c=10   TickCycle                 → slash deferred.
      c=11   TickCycle                 → slash applied.  sf → 0,
                                        ts retained (orphan).
      c=11   ExternalStake(0, 50M)     → REJECTION.  Spec C14 returns
                                        None; SymbolicMachine raises
                                        Failure.  Proto raises
                                        `Cannot_stake_on_fully_slashed_
                                        delegate`.  Run does NOT
                                        complete Ok. *)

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
    (* c=11 — ExternalStake into orphan-shares pool.  C14 guard fires:
       spec returns None (raises Failure in SymbolicMachine); proto
       rejects with `Cannot_stake_on_fully_slashed_delegate`. *)
    ExternalStake (0, 50_000_000);
  ]

let tc_s5_stake_into_orphan_shares () =
  let specs = {baker_self_stake = 200_000_000; staker_amount = 100_000_000} in
  let ok_result =
    try
      match
        Lwt_main.run
          (let open Lwt_result_syntax in
           let* blk0, sigma0, env =
             build
               ~params:params_pdb100
               ~test_constants:test_constants_pdb100
               specs
           in
           let steps = scenario env sigma0 in
           let* _ = ValidationMachine.run env steps (blk0, sigma0) in
           return ())
      with
      | Ok () -> true
      | Error _ -> false
    with _exn -> false
  in
  if ok_result then
    Alcotest.fail
      "S5 — ExternalStake into fully-slashed pool: run completed Ok.  Either \
       the spec's C14 guard (do_stake Case 2 rejects sf=0 ∧ ts>0) was lost or \
       proto's Cannot_stake_on_fully_slashed_delegate rejection was silently \
       relaxed.  Investigate before marking the Finding resolved."

let () =
  Alcotest.run
    "staking-regressions"
    [
      ( "s5_stake_into_orphan_shares",
        [
          Alcotest.test_case
            "S5 — ExternalStake into orphan-shares pool: symmetric rejection"
            `Quick
            tc_s5_stake_into_orphan_shares;
        ] );
    ]
