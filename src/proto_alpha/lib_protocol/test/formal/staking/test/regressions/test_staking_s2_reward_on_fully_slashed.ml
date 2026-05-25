(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** S2 regression — Reward distribution on a fully-slashed pool
    (orphan-shares state).

    Component:  Protocol (staking) / formal conformance regression
    Reference:  UNCOVERED_EDGE_CASES.md §"Tier 1 — Fully-slashed pool
                interactions" / "S2 — Reward on a fully-slashed pool".
                Tier-1 P2.
    Status:     GREEN expected.  On RED: likely (a)/(a') divergence on
                the do_reward / do_reward_split path under
                [stk_staked_frozen = 0 ∧ stk_total_shares > 0] — file a
                Finding per CONFORMANCE_POLICY.md §Phase 2.

    What this scenario exercises.  The orphan-shares state
    [stk_staked_frozen = 0 ∧ stk_total_shares > 0] arising from a
    100 %-Denounce slash, then continued TickCycle progression.  Each
    TickCycle invokes the harness's per-block reward injection
    ([inject_block_reward]) and per-cycle-end reward distribution
    ([inject_cycle_end_attesting_rewards],
    [inject_cycle_end_dal_attesting_rewards]) under the orphan-shares
    state.  Even under [test_constants_pdb100] (zero issuance) where
    [rho = 0] for every block, the call paths still run: spec's
    [do_reward_net] → [do_reward_split] → [apply_reward] all execute
    on a pool with [sf = 0 ∧ ts > 0].  The lockstep check pins that
    the spec's no-op path (rho = 0 trivially produces zero increments
    in all three of [baker_inc], [edge_inc], [stakers_inc]) agrees
    with proto's behaviour under the same conditions.

    The structural meaningful contribution: it verifies that
    [tick_baker_cycle_end] (reset of [stk_min_delegated_in_cycle],
    archive of [stk_snap_min], [stk_initial_frz] update,
    forbidden / unforbid logic, deactivation logic) all exercise
    correctly when the pool has zero staked-frozen but retained
    shares, across multiple cycle boundaries.

    Difference from S1 / S3.  S1 exits the orphan-shares state via
    ChangeDelegate + SetDelegate + ExternalStake (boot path).  S3
    finalises a queued unstake request after fully slashing.  S2
    LINGERS in the orphan-shares state for several cycles, exercising
    every per-cycle reward + bookkeeping path against it.

    Fixture.  [params_pdb100] / [test_constants_pdb100] (Mandate A.1
    sidecar): single Denounce drains 100 % of the frozen pool.

    Cycle arithmetic (test_constants_pdb100, mirrors S1 / S3).
      d = 4, r = 2.  C_init = 4 (build).
      c=4    ExternalStake(0, 100M)   → staker has 200 M position.
      c=5–9  TickCycle × 5             → initial_frz[9] populated.
      c=9    Denounce 9                → pending += (9, 100 %).
      c=10   TickCycle                 → slash deferred.
      c=11   TickCycle                 → slash applied; sf → 0,
                                        ts retained (orphan).
      c=12–17 TickCycle × 6             → exercise the orphan-shares
                                        state through 6 cycles.  Each
                                        TickCycle fires the per-block
                                        reward path (rho = 0) and the
                                        per-cycle-end reward path
                                        (rho_attesting = 0,
                                        rho_dal = 0) on the orphan
                                        pool.  do_global_tick fires
                                        for each cycle boundary.

    Property checked.  Strict integer equality on the three projection
    fields ([stk_self_stake], [stk_staked_frozen], [stk_total_shares])
    after every step (CONFORMANCE_POLICY.md §"The one rule"). *)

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
    (* c=12..17 — exercise orphan-shares state across multiple cycle
       boundaries.  Each TickCycle exercises the per-block reward + per-
       cycle-end reward + tick_baker_cycle_end paths against the orphan
       pool.  Lockstep verified after every step. *)
    TickCycle;
    TickCycle;
    TickCycle;
    TickCycle;
    TickCycle;
    TickCycle;
  ]

let run_s2 () =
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

let test_s2 =
  QCheck2.Test.make
    ~name:"staking_s2_reward_on_fully_slashed"
    ~count:1
    ~print:(fun () ->
      "S2 — Reward distribution on a fully-slashed pool (orphan-shares state)")
    (QCheck2.Gen.return ())
    (fun () -> extract_qcheck_tzresult (run_s2 ()))

let () =
  Alcotest.run
    "staking-regressions"
    [("s2_reward_on_fully_slashed", [QCheck_alcotest.to_alcotest test_s2])]
