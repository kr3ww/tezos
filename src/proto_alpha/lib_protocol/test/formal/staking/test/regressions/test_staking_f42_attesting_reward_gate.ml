(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Finding F-42 — per-cycle attestation reward stream +
    sufficient_participation gate not modelled (lens-1 second-pass
    top-5, paired with F-44).

    Closure: new transition `do_attesting_reward_net` at
    `NetworkStakingSpec.v`.  Mirrors proto's
    `delegate_cycles::distribute_attesting_rewards`:
    - **Gate passes** (baker participated in last cycle): credits
      reward via `do_reward_pool`; returns updated state.  Does NOT
      bump `stk_last_activity` (unlike `do_reward_net`) — proto's
      cycle-end credit doesn't call `Stake_storage.set_active`.
    - **Gate fails** (baker silent in last cycle): returns network
      state unchanged (= reward forfeited, semantically equivalent
      to proto's `Lost_attesting_rewards` route).

    Spec gate (Path-2 simplification): [stk_last_activity baker =
    current_cycle - 1] (baker proposed at least one block in the
    cycle that just ended).  This relies on the F-44 closure's
    proposer-bump path.

    Three cases:

    - **Gate passes — reward credited, no activity bump**: baker_a
      has [stk_last_activity = 4]; current_cycle = 5; cycle-end
      attestation reward fires.  Verify [stk_self_stake] increases
      AND [stk_last_activity] stays at 4 (NOT bumped to 5).

    - **Gate fails — no credit, no bump**: baker_b never proposed;
      [stk_last_activity = 0]; current_cycle = 5.  Cycle-end
      attestation reward fires.  Verify [stk_self_stake] unchanged
      AND [stk_last_activity] unchanged.

    - **Per-block path unaffected**: [do_reward_net] still bumps
      activity (per F-44).  Distinct semantics from
      [do_attesting_reward_net].

    Status: GREEN expected.  On RED: re-open F-42 (likely the gate
    formula drifted, or the no-bump branch regressed). *)

let baker_a : StakingModel.address = [1]

let baker_b : StakingModel.address = [10]

(** Build a baker pool with non-zero own_frozen and
    [stk_last_activity = activity_cycle]. *)
let mk_pool_with_activity ~own ~activity_cycle : StakingModel.staking_state =
  {
    StakingModel.initial_staking_state with
    stk_self_stake = StakingModel.Mutez.of_int own;
    stk_last_activity = StakingModel.Cycle.of_int activity_cycle;
  }

(** Build a 2-baker network state at the given current_cycle, with
    a non-trivial [net_selection] for both bakers so [do_reward_pool]'s
    snap reads succeed. *)
let mk_2_baker_net ~current_cycle ~baker_a_activity ~baker_b_activity :
    StakingModel.network_state =
  let snap_at_cycle =
    [
      ( StakingModel.Cycle.of_int current_cycle,
        ( StakingModel.Mutez.of_int 1_000_000_000,
          StakingModel.Mutez.of_int 0 ) );
    ]
  in
  {
    StakingModel.bakers =
      [
        (baker_a, mk_pool_with_activity ~own:1_000_000 ~activity_cycle:baker_a_activity);
        (baker_b, mk_pool_with_activity ~own:1_000_000 ~activity_cycle:baker_b_activity);
      ];
    current_cycle = StakingModel.Cycle.of_int current_cycle;
    net_selection = [(baker_a, snap_at_cycle); (baker_b, snap_at_cycle)];
    net_consensus = [];
  }

let g_test = 5
let k_test = StakingModel.Mutez.of_int 0
let e_test = StakingModel.Mutez.of_int 0
let rho_test = StakingModel.Mutez.of_int 1_000

(* -------------------------------------------------------------------------- *)
(*  Gate passes: reward credited, activity NOT bumped                         *)
(* -------------------------------------------------------------------------- *)

let tc_gate_passes_credits_reward_no_bump () =
  (* baker_a has stk_last_activity = 4; current_cycle = 5; gate
     formula: stk_last_activity == current_cycle - 1 = 4 ✓ pass. *)
  let n =
    mk_2_baker_net
      ~current_cycle:5 ~baker_a_activity:4 ~baker_b_activity:0
  in
  let pool_a_pre = StakingModel.net_lookup baker_a n in
  match
    StakingModel.do_attesting_reward_net g_test k_test e_test baker_a rho_test n
  with
  | None -> Alcotest.fail "do_attesting_reward_net returned None on gate-pass case"
  | Some n_after ->
      let pool_a_post = StakingModel.net_lookup baker_a n_after in
      Alcotest.(check bool)
        "gate passed: stk_self_stake increased"
        true
        (StakingModel.Mutez.to_int pool_a_post.StakingModel.stk_self_stake
         > StakingModel.Mutez.to_int pool_a_pre.StakingModel.stk_self_stake) ;
      Alcotest.(check int)
        "gate passed: stk_last_activity NOT bumped (still 4, not 5 — \
         attestation reward credit doesn't bump activity per proto)"
        4
        (StakingModel.Cycle.to_int pool_a_post.StakingModel.stk_last_activity)

(* -------------------------------------------------------------------------- *)
(*  Gate fails: no credit, no bump                                            *)
(* -------------------------------------------------------------------------- *)

let tc_gate_fails_no_credit_no_bump () =
  (* baker_b has stk_last_activity = 0; current_cycle = 5; gate
     formula: stk_last_activity == current_cycle - 1 = 4? No, 0 ≠ 4 → gate fails. *)
  let n =
    mk_2_baker_net
      ~current_cycle:5 ~baker_a_activity:4 ~baker_b_activity:0
  in
  let pool_b_pre = StakingModel.net_lookup baker_b n in
  match
    StakingModel.do_attesting_reward_net g_test k_test e_test baker_b rho_test n
  with
  | None -> Alcotest.fail "do_attesting_reward_net returned None on gate-fail case"
  | Some n_after ->
      let pool_b_post = StakingModel.net_lookup baker_b n_after in
      Alcotest.(check int)
        "gate failed: stk_self_stake unchanged (reward forfeited)"
        (StakingModel.Mutez.to_int pool_b_pre.StakingModel.stk_self_stake)
        (StakingModel.Mutez.to_int pool_b_post.StakingModel.stk_self_stake) ;
      Alcotest.(check int)
        "gate failed: stk_last_activity unchanged"
        (StakingModel.Cycle.to_int pool_b_pre.StakingModel.stk_last_activity)
        (StakingModel.Cycle.to_int pool_b_post.StakingModel.stk_last_activity)

(* -------------------------------------------------------------------------- *)
(*  Distinction from do_reward_net: per-block path bumps activity             *)
(* -------------------------------------------------------------------------- *)

let tc_do_reward_net_bumps_distinct_from_attesting () =
  (* Per-block path: do_reward_net bumps activity to current_cycle.
     Cycle-end attesting path: do_attesting_reward_net does NOT bump.
     This pins the F-44/F-42 distinction at semantic level. *)
  let n =
    mk_2_baker_net
      ~current_cycle:5 ~baker_a_activity:4 ~baker_b_activity:0
  in
  match
    StakingModel.do_reward_net g_test k_test e_test baker_a rho_test n
  with
  | None -> Alcotest.fail "do_reward_net returned None"
  | Some n_after_per_block ->
      let pool_a_per_block =
        StakingModel.net_lookup baker_a n_after_per_block
      in
      Alcotest.(check int)
        "per-block do_reward_net bumps stk_last_activity to current_cycle (= 5)"
        5
        (StakingModel.Cycle.to_int pool_a_per_block.StakingModel.stk_last_activity)

let () =
  Alcotest.run
    "staking-regressions-f42"
    [
      ( "f42_attesting_reward_gate",
        [
          Alcotest.test_case
            "gate passes: reward credited, no activity bump"
            `Quick
            tc_gate_passes_credits_reward_no_bump;
          Alcotest.test_case
            "gate fails: no credit, no bump"
            `Quick
            tc_gate_fails_no_credit_no_bump;
          Alcotest.test_case
            "do_reward_net bumps activity (distinct from attesting path)"
            `Quick
            tc_do_reward_net_bumps_distinct_from_attesting;
        ] );
    ]
