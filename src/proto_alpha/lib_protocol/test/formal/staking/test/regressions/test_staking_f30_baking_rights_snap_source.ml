(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Finding F-30 — `BakingRights.stake_distribution` reads current pool
    state, not the cycle-indexed `net_selection` snapshot.  Closure:
    threaded a [cycle] parameter through [stake_distribution] and
    [stake_distribution_pools_at]; per-baker weight is now resolved
    via [snap_baker_weight (net_selection n) b cycle =
    fst (cmap_pair_get cycle ...) + snd (cmap_pair_get cycle ...)]
    (= [F + A + weighted_delegated] from the snap), matching proto's
    [Delegate_sampler.attestation_slot_owner] which reads
    [Stake_storage.get_selected_distribution ctxt cycle].

    Three cases:

    - **Pure spec — snap is source of truth**: a [network_state] with
      a synthetic non-trivial [net_selection] returns the snap weights,
      independent of [bakers] live state.

    - **Pure spec — pool mutation does not affect snap rights**: two
      states with identical [net_selection] but different [bakers]
      yield the same distribution at the same cycle.  Direct test of
      the [consensus_rights_delay] economic-safety mechanism the
      pre-F-30 spec was missing.

    - **Differential**: build a real env; for each baker in
      [env.baker_pkhs] compare spec's per-baker weight from
      [BakingRights.stake_distribution] at the current cycle against
      proto's [Context.Delegate.stake_for_cycle] for the same cycle.
      Lockstep on the weight values.

    Status: GREEN expected.  On RED: re-open F-30 (likely the
    [net_selection] seeding in [build()] doesn't match proto's
    [Selected_distribution_for_cycle] at the queried cycle, or the
    snap-write offset has drifted). *)

open Staking_machine
open Protocol.Alpha_context

(* -------------------------------------------------------------------------- *)
(*  Pure spec — snap is the source of truth                                   *)
(* -------------------------------------------------------------------------- *)

let mk_state ~own ~staked : StakingModel.staking_state =
  {
    StakingModel.initial_staking_state with
    stk_self_stake = StakingModel.Mutez.of_int own;
    stk_staked_frozen = StakingModel.Mutez.of_int staked;
  }

(** Build a synthetic [net_selection] putting baker [b] at cycle [c]
    with snap pair [(frozen, wdel)]. *)
let mk_selection_one ~b ~c ~frozen ~wdel :
    (StakingModel.address * StakingModel.cycle_tez_pair_map) list =
  [ ( b,
      [ ( StakingModel.Cycle.of_int c,
          ( StakingModel.Mutez.of_int frozen,
            StakingModel.Mutez.of_int wdel ) ) ] ) ]

let tc_snap_is_source_of_truth () =
  (* Live pool: baker [1] has very small stake (just barely eligible).
     Snap: baker [1] has a large weight at cycle 5. *)
  let n : StakingModel.network_state =
    {
      StakingModel.bakers =
        [ ([1], mk_state ~own:6_000_000_000 ~staked:0) (* live = 6 G mutez *) ];
      current_cycle = StakingModel.Cycle.of_int 5;
      net_selection =
        mk_selection_one
          ~b:[1]
          ~c:5
          ~frozen:42_000_000_000 (* snap = 42 + 8 = 50 G *)
          ~wdel:8_000_000_000;
      net_consensus = [];
    }
  in
  let d =
    BakingRights.stake_distribution
      n
      ~cycle:5
      ~minimal_frozen_stake:6_000_000_000
      ~minimal_stake:6_000_000_000
  in
  Alcotest.(check int) "one eligible baker" 1 (List.length d) ;
  match d with
  | [(addr, w)] ->
      Alcotest.(check (list int)) "baker addr" [1] addr ;
      Alcotest.(check int)
        "weight comes from snap (= 50 G) NOT live pool (= 6 G)"
        50_000_000_000
        w
  | _ -> Alcotest.fail "expected exactly one entry"

let tc_pool_mutation_doesnt_affect_snap_rights () =
  let sel =
    mk_selection_one
      ~b:[1]
      ~c:7
      ~frozen:10_000_000_000
      ~wdel:0
  in
  let n_pre : StakingModel.network_state =
    {
      StakingModel.bakers = [([1], mk_state ~own:6_000_000_000 ~staked:0)];
      current_cycle = StakingModel.Cycle.of_int 7;
      net_selection = sel;
      net_consensus = [];
    }
  in
  (* Simulate a stake mutation: pool weight doubles, snap unchanged. *)
  let n_post : StakingModel.network_state =
    {
      StakingModel.bakers = [([1], mk_state ~own:12_000_000_000 ~staked:0)];
      current_cycle = StakingModel.Cycle.of_int 7;
      net_selection = sel;
      net_consensus = [];
    }
  in
  let d_pre =
    BakingRights.stake_distribution
      n_pre
      ~cycle:7
      ~minimal_frozen_stake:6_000_000_000
      ~minimal_stake:6_000_000_000
  in
  let d_post =
    BakingRights.stake_distribution
      n_post
      ~cycle:7
      ~minimal_frozen_stake:6_000_000_000
      ~minimal_stake:6_000_000_000
  in
  Alcotest.(check (list (pair (list int) int)))
    "stake_distribution is invariant under pool mutation when snap unchanged \
     (F-30 closure)"
    d_pre
    d_post

(* -------------------------------------------------------------------------- *)
(*  Differential — spec's snap weight matches proto's stake_for_cycle         *)
(* -------------------------------------------------------------------------- *)

(** Per-baker weight queried from proto = [frozen + weighted_delegated]
    at the requested cycle. *)
let proto_weight_for_baker blk cycle pkh : int tzresult Lwt.t =
  let open Lwt_result_syntax in
  let* stake = Context.Delegate.stake_for_cycle (B blk) cycle pkh in
  return
    ((Tez.to_mutez stake.frozen |> Int64.to_int)
    + (Tez.to_mutez stake.weighted_delegated |> Int64.to_int))

let run_f30_differential () =
  let open Lwt_result_syntax in
  let specs = {baker_self_stake = 200_000_000; staker_amount = 100_000_000} in
  let* blk0, n0, env = build specs in
  let csts = env.test_constants in
  let min_frozen = Tez.to_mutez csts.minimal_frozen_stake |> Int64.to_int in
  let min_stake = Tez.to_mutez csts.minimal_stake |> Int64.to_int in
  let cycle_z = StakingModel.Cycle.to_int n0.StakingModel.current_cycle in
  let cycle_proto = Block.current_cycle blk0 in
  (* Spec's distribution at the current cycle. *)
  let d =
    BakingRights.stake_distribution
      n0
      ~cycle:cycle_z
      ~minimal_frozen_stake:min_frozen
      ~minimal_stake:min_stake
  in
  let lookup_spec_weight (a : StakingModel.address) : int =
    match
      Stdlib.List.find_opt (fun (a', _) -> Stdlib.compare a' a = 0) d
    with
    | Some (_, w) -> w
    | None -> -1
  in
  (* For each baker, assert spec's snap-resolved weight matches proto's
     stake_for_cycle.  Pure F-30 closure assertion. *)
  let* () =
    List.iteri_es
      (fun i pkh ->
        let baker_addr = nth_baker_addr i in
        let* proto_w = proto_weight_for_baker blk0 cycle_proto pkh in
        let spec_w = lookup_spec_weight baker_addr in
        if spec_w <> proto_w then
          Stdlib.failwith
            (Format.asprintf
               "F-30: baker_%d weight diverges between spec and proto at \
                cycle %d — spec=%d, proto=%d.  Either net_selection seeding \
                in build() doesn't match proto's Selected_distribution, or \
                the snap-write offset has drifted."
               i
               cycle_z
               spec_w
               proto_w) ;
        return ())
      env.baker_pkhs
  in
  return ()

let tc_proto_spec_weight_lockstep () =
  let r = Lwt_main.run (run_f30_differential ()) in
  match r with
  | Ok () -> ()
  | Error errs ->
      Alcotest.failf
        "F-30 differential lwt err: %a"
        Error_monad.pp_print_trace
        errs

let () =
  Alcotest.run
    "staking-regressions-f30"
    [
      ( "f30_baking_rights_snap_source",
        [
          Alcotest.test_case
            "snap is source of truth (pure spec)"
            `Quick
            tc_snap_is_source_of_truth;
          Alcotest.test_case
            "pool mutation does not affect snap rights (pure spec)"
            `Quick
            tc_pool_mutation_doesnt_affect_snap_rights;
          Alcotest.test_case
            "differential: spec snap weight = proto stake_for_cycle"
            `Quick
            tc_proto_spec_weight_lockstep;
        ] );
    ]
