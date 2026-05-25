(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Finding F-10 — `Already_denounced` per-(level, round, kind) dedup
    not modelled.  Proto's [Already_denounced_storage] (keyed by
    [(cycle, (level, round), delegate)] with a 3-bool per-kind record)
    silently drops a duplicate denunciation against the same
    (level, round, kind) on the same delegate.  Spec previously only
    had cycle-saturation dedup, accumulating [2 × max_slashing] under
    duplicate denunciations against the same (level, round, kind).

    Closure (Path-A, gate fix-before-step-2, 2026-05-08): added a new
    field [stk_already_denounced : list (cycle × level × round × kind)]
    to [staking_state]; [do_denounce] takes [level] + [round]
    parameters and Guard 6' rejects when
    [already_denounced m level round (mb_kind_of mb)] returns true.

    This regression has three parts pinning the closure properties:

    - **Same (m, level, round, kind) dedups**: two calls to
      `do_denounce_net` against the same baker with identical
      coordinates — second call returns [None] (Guard 6' fires).

    - **Same (m, level, kind) but different round**: both succeed
      and produce two pending entries (round disambiguates).

    - **Same (m, level, round) but different kind**: both succeed
      (kind disambiguates between Double_baking,
      Double_attestation, Double_preattestation).

    Status: GREEN expected.  On RED: re-open F-10 (likely the
    [stk_already_denounced] field isn't being populated correctly on
    success, or the [already_denounced] lookup has a key-comparison
    bug). *)

let baker_addr : StakingModel.address = [1]
let denouncer_addr : StakingModel.address = [99]
let cycle_now = 5
let cycle_misb = 3

(* Section variables for do_denounce_net *)
let r_test = 8        (* slashable_deposits_period *)
let p_test = 5_000    (* max-slashing-pct = 50% at 0.01% precision *)
let p_db_test = 1_000 (* p_db = 10% (Double_baking %) *)
let n_committee = 100 (* committee size, used for T_thrs *)

(* Build a single-baker network, then bump current cycle to [cycle_now]
   so guard checks (cycle ≥ m, m + R > cycle) pass. *)
let build_net () : StakingModel.network_state =
  let pool : StakingModel.staking_state =
    {
      StakingModel.initial_staking_state with
      stk_self_stake = StakingModel.Mutez.of_int 1_000_000_000;
      stk_initial_frz =
        [(StakingModel.Cycle.of_int cycle_misb,
          StakingModel.Mutez.of_int 1_000_000_000)];
    }
  in
  {
    StakingModel.bakers = [(baker_addr, pool)];
    current_cycle = StakingModel.Cycle.of_int cycle_now;
    net_selection = [];
    net_consensus = [];
  }

(* -------------------------------------------------------------------------- *)
(*  TC1: same (m, level, round, kind) — second call must return None          *)
(* -------------------------------------------------------------------------- *)

let denounce ?(level = 100) ?(round = 0) ~mb n =
  StakingModel.do_denounce_net
    r_test
    (StakingModel.Pct.of_int p_test)
    (StakingModel.Pct.of_int p_db_test)
    n_committee
    baker_addr
    (StakingModel.Cycle.of_int cycle_misb)
    ~level
    ~round
    mb
    ~rewarded:denouncer_addr
    n

let tc_duplicate_same_coords_dedups () =
  let n0 = build_net () in
  let n1 =
    match denounce ~mb:StakingModel.Double_baking n0 with
    | Some n -> n
    | None -> Alcotest.fail "first denunciation should succeed"
  in
  (* Even after un-forbidding the baker (so Guard 5 doesn't fire), the
     duplicate denunciation must still be rejected by Guard 6'. *)
  let pool1 = StakingModel.net_lookup baker_addr n1 in
  let unforbidden_pool : StakingModel.staking_state =
    {pool1 with stk_forbidden = false}
  in
  let n1_unforbid : StakingModel.network_state =
    {n1 with bakers = [(baker_addr, unforbidden_pool)]}
  in
  let dup_result = denounce ~mb:StakingModel.Double_baking n1_unforbid in
  Alcotest.(check bool)
    "duplicate denunciation at same (m, level, round, kind) returns None \
     (Guard 6' fires)"
    true
    (Option.is_none dup_result) ;
  (* Verify stk_already_denounced was populated by the first call. *)
  let pool_after = StakingModel.net_lookup baker_addr n1 in
  Alcotest.(check int)
    "stk_already_denounced has exactly one entry after first denunciation"
    1
    (List.length pool_after.StakingModel.stk_already_denounced)

(* -------------------------------------------------------------------------- *)
(*  TC2: different round — both succeed (round disambiguates)                 *)
(* -------------------------------------------------------------------------- *)

let tc_different_round_both_succeed () =
  let n0 = build_net () in
  let n1 =
    match denounce ~level:100 ~round:0 ~mb:StakingModel.Double_baking n0 with
    | Some n -> n
    | None -> Alcotest.fail "first denunciation should succeed"
  in
  let pool1 = StakingModel.net_lookup baker_addr n1 in
  let unforbidden_pool : StakingModel.staking_state =
    {pool1 with stk_forbidden = false}
  in
  let n1_unforbid : StakingModel.network_state =
    {n1 with bakers = [(baker_addr, unforbidden_pool)]}
  in
  let n2 =
    match
      denounce ~level:100 ~round:1 ~mb:StakingModel.Double_baking n1_unforbid
    with
    | Some n -> n
    | None ->
        Alcotest.fail
          "second denunciation at different round should succeed (no Guard 6' \
           fire)"
  in
  let pool2 = StakingModel.net_lookup baker_addr n2 in
  Alcotest.(check int)
    "stk_already_denounced has 2 entries (different rounds disambiguated)"
    2
    (List.length pool2.StakingModel.stk_already_denounced)

(* -------------------------------------------------------------------------- *)
(*  TC3: different kind — both succeed (kind disambiguates)                   *)
(* -------------------------------------------------------------------------- *)

let tc_different_kind_both_succeed () =
  let n0 = build_net () in
  let n1 =
    match
      denounce ~level:100 ~round:0 ~mb:StakingModel.Double_baking n0
    with
    | Some n -> n
    | None -> Alcotest.fail "first denunciation should succeed"
  in
  let pool1 = StakingModel.net_lookup baker_addr n1 in
  let unforbidden_pool : StakingModel.staking_state =
    {pool1 with stk_forbidden = false}
  in
  let n1_unforbid : StakingModel.network_state =
    {n1 with bakers = [(baker_addr, unforbidden_pool)]}
  in
  let n2 =
    match
      denounce
        ~level:100
        ~round:0
        ~mb:(StakingModel.Double_attestation 5)
        n1_unforbid
    with
    | Some n -> n
    | None ->
        Alcotest.fail
          "second denunciation with different kind should succeed (kind \
           disambiguates)"
  in
  let pool2 = StakingModel.net_lookup baker_addr n2 in
  Alcotest.(check int)
    "stk_already_denounced has 2 entries (different kinds disambiguated)"
    2
    (List.length pool2.StakingModel.stk_already_denounced) ;
  (* Verify the kinds are recorded distinctly. *)
  let kinds =
    List.map
      (fun (_, _, _, k) -> k)
      pool2.StakingModel.stk_already_denounced
  in
  Alcotest.(check bool)
    "DK_double_baking present"
    true
    (Stdlib.List.mem StakingModel.DK_double_baking kinds) ;
  Alcotest.(check bool)
    "DK_double_attestation present"
    true
    (Stdlib.List.mem StakingModel.DK_double_attestation kinds)

(* -------------------------------------------------------------------------- *)
(*  TC4: Double_attestation and Double_preattestation are distinct kinds      *)
(* -------------------------------------------------------------------------- *)

let tc_attestation_vs_preattestation_distinct () =
  let n0 = build_net () in
  let n1 =
    match
      denounce ~level:200 ~round:0 ~mb:(StakingModel.Double_attestation 7) n0
    with
    | Some n -> n
    | None -> Alcotest.fail "first denunciation should succeed"
  in
  let pool1 = StakingModel.net_lookup baker_addr n1 in
  let unforbidden_pool : StakingModel.staking_state =
    {pool1 with stk_forbidden = false}
  in
  let n1_unforbid : StakingModel.network_state =
    {n1 with bakers = [(baker_addr, unforbidden_pool)]}
  in
  let n2 =
    match
      denounce
        ~level:200
        ~round:0
        ~mb:(StakingModel.Double_preattestation 7)
        n1_unforbid
    with
    | Some n -> n
    | None ->
        Alcotest.fail
          "Double_preattestation at same (level, round) as Double_attestation \
           should succeed (kinds are distinct)"
  in
  let pool2 = StakingModel.net_lookup baker_addr n2 in
  Alcotest.(check int)
    "stk_already_denounced has 2 entries (DA vs DP kinds disambiguated)"
    2
    (List.length pool2.StakingModel.stk_already_denounced)

(* -------------------------------------------------------------------------- *)

let () =
  Alcotest.run
    "staking-regressions-f10"
    [
      ( "f10_already_denounced_dedup",
        [
          Alcotest.test_case
            "duplicate (m, level, round, kind) returns None (Guard 6')"
            `Quick
            tc_duplicate_same_coords_dedups;
          Alcotest.test_case
            "different round → both succeed"
            `Quick
            tc_different_round_both_succeed;
          Alcotest.test_case
            "different kind (Double_baking vs Double_attestation) → both \
             succeed"
            `Quick
            tc_different_kind_both_succeed;
          Alcotest.test_case
            "Double_attestation vs Double_preattestation distinct under same \
             (level, round)"
            `Quick
            tc_attestation_vs_preattestation_distinct;
        ] );
    ]
