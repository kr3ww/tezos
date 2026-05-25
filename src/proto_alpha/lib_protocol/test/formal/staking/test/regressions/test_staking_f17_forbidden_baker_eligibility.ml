(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Finding F-17 — `BakingRights.eligible_baker` doesn't check
    [stk_forbidden].  Closure: extended [eligible_baker] with
    [&& negb (stk_forbidden sigma)] in [theories/BakingRights.v];
    new lemma [forbidden_baker_not_eligible].

    This regression has two parts:

    - **Pure spec exercises** verify the patch on synthetic
      [staking_state]: a forbidden baker fails [eligible_baker] and
      is dropped from [stake_distribution_pools] regardless of stake
      thresholds.

    - **Differential**: drive a real [DenounceAttestation] step via
      [ValidationMachine.run]; baker_0 ends up forbidden.  Then
      assert that proto's [Context.Delegate.is_forbidden] AND the
      spec's [BakingRights.eligible_baker] AND
      [BakingRights.stake_distribution] all agree on excluding
      baker_0 from baking eligibility.  Closes F-17 at the
      conformance-test level.

    Status: GREEN expected (closure pinning).  On RED: re-open F-17
    (likely the [stk_forbidden] flag isn't being set on the
    SymbolicMachine side after a Denounce). *)

open Staking_machine
open Protocol.Alpha_context

(* -------------------------------------------------------------------------- *)
(*  Pure spec exercises                                                       *)
(* -------------------------------------------------------------------------- *)

let mk_state ~own ~staked ~forbidden : StakingModel.staking_state =
  {
    StakingModel.initial_staking_state with
    stk_self_stake = StakingModel.Mutez.of_int own;
    stk_staked_frozen = StakingModel.Mutez.of_int staked;
    stk_forbidden = forbidden;
  }

let tc_forbidden_flag_blocks_eligibility () =
  let min_frozen = 6_000_000_000 in
  let min_stake = 6_000_000_000 in
  (* Baker has stake well above thresholds; toggle forbidden flag only. *)
  let sigma_active =
    mk_state ~own:6_000_000_000 ~staked:1_000_000_000 ~forbidden:false
  in
  let sigma_forbidden =
    mk_state ~own:6_000_000_000 ~staked:1_000_000_000 ~forbidden:true
  in
  Alcotest.(check bool)
    "active baker above threshold ⇒ eligible"
    true
    (BakingRights.eligible_baker
       sigma_active
       ~minimal_frozen_stake:min_frozen
       ~minimal_stake:min_stake) ;
  Alcotest.(check bool)
    "forbidden baker above threshold ⇒ NOT eligible (F-17 patch)"
    false
    (BakingRights.eligible_baker
       sigma_forbidden
       ~minimal_frozen_stake:min_frozen
       ~minimal_stake:min_stake)

let tc_forbidden_dropped_from_distribution () =
  let n : StakingModel.network_state =
    {
      StakingModel.bakers =
        [
          ([1], mk_state ~own:6_000_000_000 ~staked:1_000 ~forbidden:false)
            (* eligible *);
          ( [10],
            mk_state ~own:6_000_000_000 ~staked:1_000 ~forbidden:true
            (* forbidden — should be dropped per F-17 *) );
          ( [11],
            mk_state ~own:6_000_000_000 ~staked:5_000_000_000 ~forbidden:false
            (* eligible *) );
        ];
      current_cycle = StakingModel.Cycle.of_int 5;
      net_selection = [];
      net_consensus = [];
    }
  in
  let d =
    BakingRights.stake_distribution
      n
      ~cycle:(StakingModel.Cycle.to_int n.StakingModel.current_cycle)
      ~minimal_frozen_stake:6_000_000_000
      ~minimal_stake:6_000_000_000
  in
  let pkhs = List.map fst d in
  Alcotest.(check int)
    "two eligible bakers (forbidden one dropped)"
    2
    (List.length d) ;
  Alcotest.(check bool) "baker [1] kept" true (Stdlib.List.mem [1] pkhs) ;
  Alcotest.(check bool)
    "baker [10] dropped (forbidden)"
    false
    (Stdlib.List.mem [10] pkhs) ;
  Alcotest.(check bool) "baker [11] kept" true (Stdlib.List.mem [11] pkhs)

(* -------------------------------------------------------------------------- *)
(*  Differential: real Denounce → forbidden, both sides agree on exclusion    *)
(* -------------------------------------------------------------------------- *)

(** Probe baker_0's attesting power at the next bake level (= the
    [n_actual] proto's [for_double_attestation] will see).  Lifted
    verbatim from the S17 regression. *)
let probe_baker0_attesting_power blk env : int tzresult Lwt.t =
  let open Lwt_result_syntax in
  let baker_policy = Block.By_account_with_minimal_round (env.baker_pkh, 0) in
  let need_att = env.test_constants.consensus_threshold_size > 0 in
  let* probe_blk =
    if need_att then bake_one_with_attestations baker_policy blk
    else Block.bake ~policy:baker_policy blk
  in
  let* n_int64 =
    Context.get_attesting_power_for_delegate (B probe_blk) env.baker_pkh
  in
  return (Int64.to_int n_int64)

let run_f17_differential () =
  let open Lwt_result_syntax in
  let specs = {baker_self_stake = 200_000_000; staker_amount = 100_000_000} in
  (* [test_constants_pdb100] gives 100% double-baking slash, but we use
     Double_attestation here whose own quadratic formula determines the
     slash.  Strong slash brings baker_0 cleanly into the forbidden set. *)
  let* blk0, n0, env =
    build
      ~params:params_pdb100
      ~test_constants:test_constants_pdb100
      specs
  in
  let* n_actual = probe_baker0_attesting_power blk0 env in
  if n_actual <= 0 then
    Stdlib.failwith
      "F-17: baker_0 has 0 attesting power at probe level — re-bake until \
       slot lottery favours baker_0." ;
  let cycle_now = Cycle.to_int32 (Block.current_cycle blk0) |> Int32.to_int in
  (* DenounceAttestation slashes; subsequent TickCycles let proto's
     [update_at_cycle_end_after_slashing] write baker_0 into the
     forbidden set.  Two cycles' worth so the slash actually applies
     and the forbidden bit is live. *)
  let scenario =
    [DenounceAttestation (cycle_now, n_actual); TickCycle; TickCycle]
  in
  let* blk_final, n_final = ValidationMachine.run env scenario (blk0, n0) in
  (* Differential check 1: proto agrees baker_0 is forbidden. *)
  let* proto_forbidden =
    Context.Delegate.is_forbidden (B blk_final) env.baker_pkh
  in
  if not proto_forbidden then
    Stdlib.failwith
      "F-17: proto's [Context.Delegate.is_forbidden] returned false for \
       baker_0 after DenounceAttestation; cannot exercise the F-17 closure \
       — denunciation may not have lit the forbidden bit at this slash %." ;
  (* Differential check 2: spec's [stk_forbidden] mirrors proto. *)
  let baker_0_addr = nth_baker_addr 0 in
  let pool0 = StakingModel.net_lookup baker_0_addr n_final in
  Alcotest.(check bool)
    "spec [stk_forbidden] matches proto [is_forbidden]"
    true
    pool0.StakingModel.stk_forbidden ;
  (* Differential check 3: spec's eligible_baker excludes baker_0. *)
  let csts = env.test_constants in
  let min_frozen = Tez.to_mutez csts.minimal_frozen_stake |> Int64.to_int in
  let min_stake = Tez.to_mutez csts.minimal_stake |> Int64.to_int in
  Alcotest.(check bool)
    "spec [BakingRights.eligible_baker baker_0] = false (F-17 closure)"
    false
    (BakingRights.eligible_baker
       pool0
       ~minimal_frozen_stake:min_frozen
       ~minimal_stake:min_stake) ;
  (* Differential check 4: spec's stake_distribution excludes baker_0. *)
  let d =
    BakingRights.stake_distribution
      n_final
      ~cycle:(StakingModel.Cycle.to_int n_final.StakingModel.current_cycle)
      ~minimal_frozen_stake:min_frozen
      ~minimal_stake:min_stake
  in
  let pkhs = List.map fst d in
  Alcotest.(check bool)
    "spec [BakingRights.stake_distribution] excludes baker_0 (F-17 closure)"
    false
    (Stdlib.List.mem baker_0_addr pkhs) ;
  return ()

let tc_forbidden_differential () =
  let r = Lwt_main.run (run_f17_differential ()) in
  match r with
  | Ok () -> ()
  | Error errs ->
      Alcotest.failf
        "F-17 differential lwt err: %a"
        Error_monad.pp_print_trace
        errs

let () =
  Alcotest.run
    "staking-regressions-f17"
    [
      ( "f17_forbidden_baker_eligibility",
        [
          Alcotest.test_case
            "forbidden flag blocks eligibility (pure spec)"
            `Quick
            tc_forbidden_flag_blocks_eligibility;
          Alcotest.test_case
            "stake_distribution drops forbidden bakers (pure spec)"
            `Quick
            tc_forbidden_dropped_from_distribution;
          Alcotest.test_case
            "differential: post-Denounce, proto + spec agree on exclusion"
            `Quick
            tc_forbidden_differential;
        ] );
    ]
