(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Finding F-09 (cosmetic axis) — `misbehaviour` ADT missing
    `Double_preattesting` constructor (lens-1 second-pass top-5).

    Closure scope: this regression covers ONLY F-09's cosmetic axis
    — the missing constructor for `Double_preattesting`.  Spec's
    [misbehaviour] type extended with [Double_preattestation Z];
    [do_slash_pct] routes the new constructor through the same
    quadratic formula as [Double_attestation], mirroring proto's
    [Slash_percentage.get] which dispatches both
    [Double_attesting | Double_preattesting] through
    [for_double_attestation] (`slash_percentage.ml:51`).

    F-09's other axis — DAL fraud — is **out of scope** for this
    closure.  Proto's DAL denunciation is on a separate axis from
    `Misbehaviour_repr.kind` (see proto's
    `Dal_already_denounced_storage`); DAL fraud is reward-forfeit
    (DAL attesting reward routed to `Lost_dal_attesting_rewards`),
    NOT a frozen-deduction slash.  Modelling it requires the DAL
    rewards stream which is the DAL formal project's territory
    (cross-cuts F-46).  F-09 DAL axis remains
    `deferred-with-rationale` per `DIVERGENCE_POLICY.md §Status enum`
    with `Remove when:` = DAL formal project lands.

    Three cases:

    - **Constructor parity**: spec's [misbehaviour] now has 3
      constructors matching proto's [Misbehaviour_repr.kind].

    - **Formula equivalence**: [do_slash_pct (Double_preattestation
      n) = do_slash_pct (Double_attestation n)] for every n
      (mirrors proto's identical dispatch).

    - **End-to-end via batched denunciation**: a batched
      denunciation using [Double_preattestation] as the kind
      produces the same per-pool pending entry as one using
      [Double_attestation] with the same combined N.

    Status: GREEN expected.  On RED: re-open F-09 cosmetic axis
    (likely the [Double_preattestation] arm in [do_slash_pct]
    drifted from the [Double_attestation] formula).  *)

let p_test = 5000

let p_db_test = 5000

let n_committee = 67

let r_test = 20

(* -------------------------------------------------------------------------- *)
(*  Constructor parity                                                        *)
(* -------------------------------------------------------------------------- *)

let tc_constructor_parity () =
  (* The constructors exist and pattern-match.  This compiles iff
     the type has all three. *)
  let _ : StakingModel.misbehaviour = StakingModel.Double_baking in
  let _ : StakingModel.misbehaviour = StakingModel.Double_attestation 7 in
  let _ : StakingModel.misbehaviour = StakingModel.Double_preattestation 7 in
  Alcotest.(check pass) "all 3 constructors present (compile-time check)" () ()

(* -------------------------------------------------------------------------- *)
(*  Formula equivalence: do_slash_pct (Double_preattestation n)               *)
(*                       = do_slash_pct (Double_attestation n)                *)
(* -------------------------------------------------------------------------- *)

let tc_formula_equivalence_at_various_n () =
  (* At T_thrs = 23 (committee_size 67), P = 5000:
     - n = 0  → both: 0
     - n = 1  → both: ceil(1*5000/529)   = 10
     - n = 5  → both: ceil(25*5000/529)  = 237
     - n = 10 → both: ceil(100*5000/529) = 946
     - n = 20 → both: ceil(400*5000/529) = 3781
     - n = 50 → both: capped at P = 5000 *)
  List.iter
    (fun n ->
      let pct_da =
        StakingModel.do_slash_pct
          (StakingModel.Pct.of_int p_test)
          (StakingModel.Pct.of_int p_db_test)
          n_committee
          (StakingModel.Double_attestation n)
      in
      let pct_dpa =
        StakingModel.do_slash_pct
          (StakingModel.Pct.of_int p_test)
          (StakingModel.Pct.of_int p_db_test)
          n_committee
          (StakingModel.Double_preattestation n)
      in
      Alcotest.(check int)
        (Format.asprintf
           "do_slash_pct identical at n=%d (Double_preattestation = \
            Double_attestation)"
           n)
        (StakingModel.Pct.to_int pct_da)
        (StakingModel.Pct.to_int pct_dpa))
    [0; 1; 5; 10; 20; 50]

(* -------------------------------------------------------------------------- *)
(*  End-to-end: do_denounce yields equivalent pending entries                 *)
(* -------------------------------------------------------------------------- *)

let mk_pool_at_cycle ~own ~cycle : StakingModel.staking_state =
  let cycle_z = StakingModel.Cycle.of_int cycle in
  let own_z = StakingModel.Mutez.of_int own in
  {
    StakingModel.initial_staking_state with
    stk_self_stake = own_z;
    stk_initial_frz = [(cycle_z, own_z)];
  }

let mk_2_baker_net () : StakingModel.network_state =
  {
    StakingModel.bakers =
      [
        ([1], mk_pool_at_cycle ~own:1_000_000 ~cycle:3);
        ([2], mk_pool_at_cycle ~own:1_000_000 ~cycle:3);
      ];
    current_cycle = StakingModel.Cycle.of_int 4;
    net_selection = [];
    net_consensus = [];
  }

(** Run a single-baker denounce with the given misbehaviour kind;
    return the resulting pending percentage on the baker. *)
let denounce_and_extract_pct (mb : StakingModel.misbehaviour) : int =
  let n_initial = mk_2_baker_net () in
  match
    StakingModel.do_denounce_net
      r_test
      (StakingModel.Pct.of_int p_test)
      (StakingModel.Pct.of_int p_db_test)
      n_committee
      [1]
      (StakingModel.Cycle.of_int 3)
      ~level:3
      ~round:0
      mb
      ~rewarded:[99]
      n_initial
  with
  | None -> Alcotest.fail "do_denounce_net returned None"
  | Some n_after -> (
      let pool = StakingModel.net_lookup [1] n_after in
      match pool.StakingModel.stk_pending with
      | [(_, (p, _))] -> StakingModel.Pct.to_int p
      | _ -> Alcotest.fail "expected exactly one pending entry")

let tc_denounce_equivalence () =
  let n = 10 in
  let pct_da = denounce_and_extract_pct (StakingModel.Double_attestation n) in
  let pct_dpa = denounce_and_extract_pct (StakingModel.Double_preattestation n) in
  Alcotest.(check int)
    "post-denounce pending percent: Double_preattestation = Double_attestation \
     (F-09 cosmetic-axis closure)"
    pct_da
    pct_dpa

let () =
  Alcotest.run
    "staking-regressions-f09"
    [
      ( "f09_double_preattestation",
        [
          Alcotest.test_case
            "constructor parity (3-kind ADT)"
            `Quick
            tc_constructor_parity;
          Alcotest.test_case
            "do_slash_pct formula equivalence at various n"
            `Quick
            tc_formula_equivalence_at_various_n;
          Alcotest.test_case
            "post-denounce pending percent equivalence"
            `Quick
            tc_denounce_equivalence;
        ] );
    ]
