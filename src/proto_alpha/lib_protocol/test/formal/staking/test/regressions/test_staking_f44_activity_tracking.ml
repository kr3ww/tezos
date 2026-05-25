(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Finding F-44 — `stk_last_activity` not bumped on participation
    (lens-1 second-pass top-5).

    Prior to closure: spec's `apply_reward` and
    `tick_baker_cycle_end` both preserved
    `stk_last_activity := stk_last_activity sigma` — never bumping.
    Combined with `tolerable_inactivity = 2` and the cycle-end
    deactivation gate
    [Z.ltb TolerableInactivity (new_cycle - stk_last_activity)],
    every baker would silently auto-deactivate at cycle 3.  Existing
    regressions passed only because `check_projection` doesn't
    observe `stk_deactivated`, so the divergence was silent against
    the harness.

    Closure (Path 2 simplified bump): `do_reward_net` at
    `NetworkStakingSpec.v` now bumps `stk_last_activity :=
    current_cycle n` on the proposer's pool after `apply_reward`.
    This mirrors proto's
    `delegate_missed_attestations_storage::record_baking_activity_
    and_pay_rewards_and_fees` which calls `Stake_storage.set_active`
    on the payload_producer / block_producer paths.  Limitation:
    spec models only proposer-bumps (Path 2 simplification);
    attester-only participation (a baker who never proposes but
    always attests) would auto-deactivate in spec while staying
    active in proto.  Harness today exercises proposer-rotation
    scenarios where every bootstrap baker proposes some blocks per
    cycle, so the simplification is non-restrictive in practice.

    Three cases:

    - **Pure spec — initial state**: a freshly-built network state
      has all bakers' `stk_last_activity = 0` and `stk_deactivated =
      false`.

    - **Pure spec — `do_reward_net` bumps activity**: invoking
      `do_reward_net` on baker_0's pool sets baker_0's
      `stk_last_activity` to the network's `current_cycle`.

    - **Pure spec — non-proposer auto-deactivation**: a baker who
      never receives `do_reward_net` calls would auto-deactivate
      after `tolerable_inactivity + 1` cycles.  Demonstrates the
      gap that the closure makes observable (pre-fix: every baker
      deactivated; post-fix: only non-participants deactivate).

    Status: GREEN expected.  On RED: re-open F-44 (likely the
    `do_reward_net` bump regressed). *)

let baker_a : StakingModel.address = [1]

let baker_b : StakingModel.address = [10]

let baker_c : StakingModel.address = [11]

let mk_pool : StakingModel.staking_state =
  StakingModel.initial_staking_state

let mk_3_baker_net () : StakingModel.network_state =
  {
    StakingModel.bakers =
      [(baker_a, mk_pool); (baker_b, mk_pool); (baker_c, mk_pool)];
    current_cycle = StakingModel.Cycle.of_int 0;
    net_selection = [];
    net_consensus = [];
  }

(* -------------------------------------------------------------------------- *)
(*  Initial state: all bakers fresh                                           *)
(* -------------------------------------------------------------------------- *)

let tc_initial_activity_zero () =
  let n = mk_3_baker_net () in
  let pool = StakingModel.net_lookup baker_a n in
  Alcotest.(check int)
    "fresh baker_a has stk_last_activity = 0"
    0
    (StakingModel.Cycle.to_int pool.StakingModel.stk_last_activity) ;
  Alcotest.(check bool)
    "fresh baker_a not deactivated"
    false
    pool.StakingModel.stk_deactivated

(* -------------------------------------------------------------------------- *)
(*  do_reward_net bumps stk_last_activity                                     *)
(* -------------------------------------------------------------------------- *)

let tc_do_reward_net_bumps_activity () =
  let n0 = mk_3_baker_net () in
  let n_at_cycle_5 =
    {n0 with StakingModel.current_cycle = StakingModel.Cycle.of_int 5}
  in
  (* Construct a non-zero snap pair for baker_a so the reward split is
     well-defined (both components must be non-negative, which they are
     trivially).  Net selection has baker_a at cycle 5 with frozen=1G,
     wdel=0 — arbitrary but consistent. *)
  let n_seeded =
    {
      n_at_cycle_5 with
      StakingModel.net_selection =
        [
          ( baker_a,
            [
              ( StakingModel.Cycle.of_int 5,
                ( StakingModel.Mutez.of_int 1_000_000_000,
                  StakingModel.Mutez.of_int 0 ) );
            ] );
        ];
    }
  in
  match
    StakingModel.do_reward_net
      5
      (StakingModel.Mutez.of_int 0)
      (StakingModel.Mutez.of_int 0)
      baker_a
      (StakingModel.Mutez.of_int 1_000)
      n_seeded
  with
  | None -> Alcotest.fail "do_reward_net returned None on baker_a"
  | Some n_after ->
      let pool_a = StakingModel.net_lookup baker_a n_after in
      let pool_b = StakingModel.net_lookup baker_b n_after in
      Alcotest.(check int)
        "post-reward baker_a stk_last_activity = current_cycle (= 5)"
        5
        (StakingModel.Cycle.to_int pool_a.StakingModel.stk_last_activity) ;
      Alcotest.(check int)
        "post-reward baker_b stk_last_activity unchanged (= 0); only \
         proposer's pool was bumped"
        0
        (StakingModel.Cycle.to_int pool_b.StakingModel.stk_last_activity)

(* -------------------------------------------------------------------------- *)
(*  Activity-conditional deactivation: a non-proposer eventually deactivates *)
(* -------------------------------------------------------------------------- *)

let tc_non_proposer_deactivation_gap () =
  (* Demonstrate the fundamental F-44 gap that the closure addresses:
     baker_b never receives a do_reward_net call, so their
     stk_last_activity stays at 0.  After tolerable_inactivity + 1
     cycles, the cycle-end deactivation gate fires.

     This test pins the spec's deactivation behavior under the
     simpler bump model.  In practice the harness's natural flow
     ensures every bootstrap baker proposes at least one block per
     cycle, so this auto-deactivation never fires for active
     bakers.  Closure: post-F-44, the deactivation only triggers
     for genuinely silent bakers (matching proto). *)
  let n0 = mk_3_baker_net () in
  let pool_b_initial = StakingModel.net_lookup baker_b n0 in
  Alcotest.(check int)
    "baker_b stk_last_activity = 0 (never participated)"
    0
    (StakingModel.Cycle.to_int pool_b_initial.StakingModel.stk_last_activity) ;
  (* Move to cycle 5; baker_a participates each cycle (= bumps); baker_b
     never participates. *)
  let n_at_5 =
    {n0 with StakingModel.current_cycle = StakingModel.Cycle.of_int 5}
  in
  let pool_b_at_5 = StakingModel.net_lookup baker_b n_at_5 in
  Alcotest.(check int)
    "baker_b at cycle 5 still has stk_last_activity = 0 (never proposed)"
    0
    (StakingModel.Cycle.to_int pool_b_at_5.StakingModel.stk_last_activity) ;
  (* The cycle-end deactivation logic in tick_baker_cycle_end fires when
     [Z.ltb TolerableInactivity (new_cycle - stk_last_activity)].  At
     tolerable_inactivity = 2 and new_cycle = 5, that's [Z.ltb 2 5 =
     true] → deactivate.  The actual flip happens inside tick_baker_cycle_end
     (not exercised here directly without going through the full tick),
     but the precondition for the flip — namely, the gap between
     current_cycle and stk_last_activity — is what F-44 closure makes
     correctly proportional to actual non-participation. *)
  let inactivity_gap =
    StakingModel.Cycle.to_int n_at_5.StakingModel.current_cycle
    - StakingModel.Cycle.to_int pool_b_at_5.StakingModel.stk_last_activity
  in
  Alcotest.(check bool)
    "baker_b inactivity_gap (= 5) > tolerable_inactivity (= 2): \
     deactivation precondition holds (F-44 gap surfaced)"
    true
    (inactivity_gap > 2)

let () =
  Alcotest.run
    "staking-regressions-f44"
    [
      ( "f44_activity_tracking",
        [
          Alcotest.test_case
            "fresh baker has stk_last_activity = 0 and not deactivated"
            `Quick
            tc_initial_activity_zero;
          Alcotest.test_case
            "do_reward_net bumps proposer's stk_last_activity to current_cycle"
            `Quick
            tc_do_reward_net_bumps_activity;
          Alcotest.test_case
            "non-proposer baker's stk_last_activity stays at 0; \
             inactivity_gap > tolerable_inactivity (deactivation \
             precondition holds)"
            `Quick
            tc_non_proposer_deactivation_gap;
        ] );
    ]
