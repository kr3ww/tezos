(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Findings F-22 + F-23 — consensus key rotation entirely unmodelled
    (lens-1 top-5; paired closure).

    Closure: extended `network_state` with
    `net_consensus : list (address * consensus_history)`
    (per-baker cycle → consensus_pkh history).  New transition
    `do_register_consensus_update_net b new_pkh n` records pending
    activations at cycle [current + consensus_key_activation_delay
    + 1] (mirroring proto's
    `Delegate_consensus_key.register_update` storage write).  New
    helper `historical_consensus_pkh b cycle n` resolves the active
    pkh at any cycle via largest-key-≤-cycle lookup, mirroring
    proto's `active_pubkey_for_cycle`.

    F-22 closure: rotation modelled.
    F-23 closure: historical lookup helper exists; an inverse map
    (signing_pkh → baker) at the do_denounce dispatch layer is
    deferred until the harness exposes the signing-pkh axis.

    This regression has three parts:

    - **Default — no rotation**: a baker without any registered
      rotation has [historical_consensus_pkh b _ n = b] for any
      cycle (= delegate is its own consensus key by default).

    - **Rotation timing**: register at cycle K with new_pkh;
      [historical_consensus_pkh] returns OLD key for cycles ≤
      K + delay, NEW key for cycles ≥ K + delay + 1 (= the
      activation cycle).  Pins proto's
      `consensus_key_activation_delay + 1` formula.

    - **Sequential rotations**: register K_a → A, then later K_b → B
      (K_b > K_a + delay so first activation has matured).  Lookup
      should return correct key for each region.

    Status: GREEN expected.  On RED: re-open F-22 / F-23 (likely
    [historical_consensus_pkh]'s "largest key ≤ cycle" semantics
    drifted, or [do_register_consensus_update_net]'s activation
    formula was off by one). *)

let baker_a : StakingModel.address = [1]

let new_key_a : StakingModel.address = [42]

let new_key_b : StakingModel.address = [43]

(** Default consensus_key_activation_delay in proto_alpha test
    constants.  Concretely: `consensus_key_activation_delay = 0` in
    minimal test configs (so activation = current + 0 + 1 = current
    + 1).  We use 2 here to exercise multi-cycle delay clearly. *)
let delay = 2

let mk_empty_net () : StakingModel.network_state =
  {
    StakingModel.bakers = [];
    current_cycle = StakingModel.Cycle.zero;
    net_selection = [];
    net_consensus = [];
  }

(** Advance the network's [current_cycle] to [k] without going
    through [do_global_tick] (purely for setting up test scenarios
    where we want to register at a specific cycle).  Production
    paths advance cycle via [do_global_tick] which preserves
    [net_consensus] verbatim. *)
let with_cycle (n : StakingModel.network_state) (k : int) :
    StakingModel.network_state =
  {n with current_cycle = StakingModel.Cycle.of_int k}

(* -------------------------------------------------------------------------- *)
(*  Default — no rotation registered                                          *)
(* -------------------------------------------------------------------------- *)

let tc_default_consensus_pkh_is_self () =
  let n = mk_empty_net () in
  let result_at_zero =
    StakingModel.historical_consensus_pkh
      baker_a
      (StakingModel.Cycle.of_int 0)
      n
  in
  let result_at_far =
    StakingModel.historical_consensus_pkh
      baker_a
      (StakingModel.Cycle.of_int 1000)
      n
  in
  Alcotest.(check (list int))
    "default consensus_pkh at cycle 0 = baker itself"
    baker_a
    result_at_zero ;
  Alcotest.(check (list int))
    "default consensus_pkh at cycle 1000 = baker itself (no rotations)"
    baker_a
    result_at_far

(* -------------------------------------------------------------------------- *)
(*  Rotation timing: register at cycle K, activation at K + delay + 1         *)
(* -------------------------------------------------------------------------- *)

let tc_rotation_timing () =
  let cycle_register = 5 in
  let activation_cycle = cycle_register + delay + 1 in
  let n0 = with_cycle (mk_empty_net ()) cycle_register in
  let n1 =
    match
      StakingModel.do_register_consensus_update_net
        ~consensus_key_activation_delay:delay
        baker_a
        new_key_a
        n0
    with
    | Some n -> n
    | None ->
        Alcotest.failf
          "F-22+F-23: do_register_consensus_update_net returned None at cycle %d"
          cycle_register
  in
  (* Pre-activation: cycles K, K+1, K+delay should all return OLD key
     (= baker_a itself, since this is the first registration). *)
  for c = cycle_register to activation_cycle - 1 do
    let pkh =
      StakingModel.historical_consensus_pkh
        baker_a
        (StakingModel.Cycle.of_int c)
        n1
    in
    Alcotest.(check (list int))
      (Format.asprintf
         "pre-activation cycle %d (< %d): consensus_pkh = OLD (= baker)"
         c
         activation_cycle)
      baker_a
      pkh
  done ;
  (* From activation_cycle onward: should return NEW key. *)
  for c = activation_cycle to activation_cycle + 5 do
    let pkh =
      StakingModel.historical_consensus_pkh
        baker_a
        (StakingModel.Cycle.of_int c)
        n1
    in
    Alcotest.(check (list int))
      (Format.asprintf
         "post-activation cycle %d (≥ %d): consensus_pkh = NEW"
         c
         activation_cycle)
      new_key_a
      pkh
  done

(* -------------------------------------------------------------------------- *)
(*  Sequential rotations: A → B with B activating after A's activation        *)
(* -------------------------------------------------------------------------- *)

let tc_sequential_rotations () =
  let cycle_register_a = 5 in
  let activation_a = cycle_register_a + delay + 1 in
  let cycle_register_b = activation_a + 3 in
  (* Register first rotation at cycle 5 → activation at 8. *)
  let n0 = with_cycle (mk_empty_net ()) cycle_register_a in
  let n1 =
    match
      StakingModel.do_register_consensus_update_net
        ~consensus_key_activation_delay:delay
        baker_a
        new_key_a
        n0
    with
    | Some n -> n
    | None -> Alcotest.fail "first registration returned None"
  in
  (* Register second rotation at cycle 11 → activation at 14. *)
  let n1' = with_cycle n1 cycle_register_b in
  let activation_b = cycle_register_b + delay + 1 in
  let n2 =
    match
      StakingModel.do_register_consensus_update_net
        ~consensus_key_activation_delay:delay
        baker_a
        new_key_b
        n1'
    with
    | Some n -> n
    | None -> Alcotest.fail "second registration returned None"
  in
  (* Cycle < activation_a: OLD (= baker). *)
  let pkh_pre =
    StakingModel.historical_consensus_pkh
      baker_a
      (StakingModel.Cycle.of_int (cycle_register_a + 1))
      n2
  in
  Alcotest.(check (list int))
    "cycle < activation_a: OLD (= baker)"
    baker_a
    pkh_pre ;
  (* activation_a ≤ cycle < activation_b: NEW_A. *)
  let pkh_mid =
    StakingModel.historical_consensus_pkh
      baker_a
      (StakingModel.Cycle.of_int (activation_a + 1))
      n2
  in
  Alcotest.(check (list int))
    "activation_a ≤ cycle < activation_b: NEW_A"
    new_key_a
    pkh_mid ;
  (* cycle ≥ activation_b: NEW_B. *)
  let pkh_post =
    StakingModel.historical_consensus_pkh
      baker_a
      (StakingModel.Cycle.of_int (activation_b + 5))
      n2
  in
  Alcotest.(check (list int))
    "cycle ≥ activation_b: NEW_B"
    new_key_b
    pkh_post

(* -------------------------------------------------------------------------- *)
(*  F-23 spec-side capability: per-baker historical lookup is well-defined    *)
(* -------------------------------------------------------------------------- *)

let tc_independent_baker_history () =
  (* Two bakers; only baker_a rotates.  Baker [10] should still have
     its self-key as default for any cycle. *)
  let n0 = with_cycle (mk_empty_net ()) 5 in
  let n1 =
    match
      StakingModel.do_register_consensus_update_net
        ~consensus_key_activation_delay:delay
        baker_a
        new_key_a
        n0
    with
    | Some n -> n
    | None -> Alcotest.fail "registration returned None"
  in
  let baker_b : StakingModel.address = [10] in
  let pkh =
    StakingModel.historical_consensus_pkh
      baker_b
      (StakingModel.Cycle.of_int 100)
      n1
  in
  Alcotest.(check (list int))
    "baker_b without rotations: consensus_pkh = baker_b at any cycle"
    baker_b
    pkh ;
  (* And baker_a's history is correctly attributed. *)
  let pkh_a =
    StakingModel.historical_consensus_pkh
      baker_a
      (StakingModel.Cycle.of_int 100)
      n1
  in
  Alcotest.(check (list int))
    "baker_a after rotation: consensus_pkh = NEW_A at distant cycle"
    new_key_a
    pkh_a

let () =
  Alcotest.run
    "staking-regressions-f22-f23"
    [
      ( "f22_f23_consensus_key_rotation",
        [
          Alcotest.test_case
            "default: consensus_pkh = baker (no rotations)"
            `Quick
            tc_default_consensus_pkh_is_self;
          Alcotest.test_case
            "rotation timing: OLD before activation, NEW from activation"
            `Quick
            tc_rotation_timing;
          Alcotest.test_case
            "sequential rotations track correctly across regions"
            `Quick
            tc_sequential_rotations;
          Alcotest.test_case
            "per-baker history is independent (F-23 capability)"
            `Quick
            tc_independent_baker_history;
        ] );
    ]
