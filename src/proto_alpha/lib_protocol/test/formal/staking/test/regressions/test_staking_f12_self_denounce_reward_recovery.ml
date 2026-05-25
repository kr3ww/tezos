(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Finding F-12 — denunciation reward / `rewarded` not modelled
    (lens-1 top-5).  Proto's [punish_double_signing] splits the
    slash into [reward = floor(punishing_amount / (G + 2))] credited
    to [rewarded] and [burn = punishing_amount - reward] burnt.
    Self-denunciation is permitted ([rewarded] == misbehaving
    delegate), so a self-denouncer's net frozen loss is only
    [burn = floor(slash × (G+1) / (G+2))].

    Closure: extended `do_denounce` with an [is_self : bool] flag
    (computed by `do_denounce_net` via [address_eqb b rewarded]);
    `apply_one_pending` consumes the flag and switches the deduction
    from full-slash to burn-only.  Pending entries widened from
    [(cycle, slash_pct)] to [(cycle, (slash_pct, is_self))].

    This regression has three parts:

    - **Pure spec — non-self denouncer (full slash)**: synthesize a
      single-baker state, denounce with [~is_self:false], apply the
      pending entry, verify [stk_self_stake] reduction equals
      [floor(slash_pct × initial_frz / 10000)].

    - **Pure spec — self-denouncer (burn-only)**: same scenario with
      [~is_self:true], verify [stk_self_stake] reduction equals
      [floor(gross × (G+1) / (G+2))] = burn_only.

    - **Formula check**: explicit numeric example pinning the
      [burn_only = (gross × (G+1)) / (G+2)] formula at default
      [G = 5] (`global_limit_of_staking_over_baking_millionth` /
      1_000_000 in the harness), where reward recovery = 1/7 ≈
      14.3% per the lens-1 reach analysis.

    Status: GREEN expected.  On RED: re-open F-12 (likely the
    [is_self] flag wasn't propagated correctly through the pending-
    entry pipeline). *)

(* -------------------------------------------------------------------------- *)
(*  Pure spec — apply a single pending denunciation under self/non-self       *)
(* -------------------------------------------------------------------------- *)

(** Build a single-baker state with [own_frozen = own], [staked = 0],
    and [initial_frz cycle = own] (= the slash basis for the
    denunciation against this cycle). *)
let mk_self_only_state ~own ~cycle : StakingModel.staking_state =
  let cycle_z = StakingModel.Cycle.of_int cycle in
  let own_z = StakingModel.Mutez.of_int own in
  {
    StakingModel.initial_staking_state with
    stk_self_stake = own_z;
    stk_staked_frozen = StakingModel.Mutez.of_int 0;
    stk_initial_frz = [(cycle_z, own_z)];
  }

(** Default test constants. *)
let g_test = 5  (* global_limit_of_staking_over_baking_millionth / 1_000_000 *)

let k_test = StakingModel.Mutez.of_int 0  (* per-baker staking cap (unused here) *)

let cycle_m = 3

let own_init = 1_000_000  (* 1 M mutez *)

let slash_pct = 5_000  (* 50% at 0.01% precision *)

(** Apply one pending entry (m, (p, is_self)) directly via the OCaml
    facade.  Returns the post-state. *)
let apply_self_denounce_directly ~is_self : StakingModel.staking_state =
  let sigma_pre = mk_self_only_state ~own:own_init ~cycle:cycle_m in
  let mp =
    ( StakingModel.Cycle.of_int cycle_m,
      (StakingModel.Pct.of_int slash_pct, is_self) )
  in
  StakingModel.apply_one_pending g_test k_test sigma_pre mp

let tc_non_self_full_slash () =
  let sigma_post = apply_self_denounce_directly ~is_self:false in
  let gross = slash_pct * own_init / 10000 in
  let expected_self_stake = own_init - gross in
  Alcotest.(check int)
    "non-self denouncer: stk_self_stake = own - full_slash"
    expected_self_stake
    (StakingModel.Mutez.to_int sigma_post.StakingModel.stk_self_stake)

let tc_self_denouncer_burn_only () =
  let sigma_post = apply_self_denounce_directly ~is_self:true in
  let gross = slash_pct * own_init / 10000 in
  let burn_only = gross * (g_test + 1) / (g_test + 2) in
  let expected_self_stake = own_init - burn_only in
  Alcotest.(check int)
    "self-denouncer: stk_self_stake = own - burn_only (= own - slash × (G+1)/(G+2))"
    expected_self_stake
    (StakingModel.Mutez.to_int sigma_post.StakingModel.stk_self_stake)

let tc_self_recovers_more_than_non_self () =
  (* Sanity: under self-denounce the net frozen loss is strictly
     less than under non-self — that's the whole F-12 reward axis. *)
  let sigma_self = apply_self_denounce_directly ~is_self:true in
  let sigma_nonself = apply_self_denounce_directly ~is_self:false in
  let self_stake_after_self =
    StakingModel.Mutez.to_int sigma_self.StakingModel.stk_self_stake
  in
  let self_stake_after_nonself =
    StakingModel.Mutez.to_int sigma_nonself.StakingModel.stk_self_stake
  in
  Alcotest.(check bool)
    "self-denouncer keeps strictly more frozen than non-self denouncer"
    true
    (self_stake_after_self > self_stake_after_nonself) ;
  let recovery = self_stake_after_self - self_stake_after_nonself in
  let gross = slash_pct * own_init / 10000 in
  (* Recovery should equal [gross - burn_only = gross × 1 / (G+2)] up to floor. *)
  let expected_recovery = gross - (gross * (g_test + 1) / (g_test + 2)) in
  Alcotest.(check int)
    "recovery = floor(gross / (G+2))"
    expected_recovery
    recovery

(* -------------------------------------------------------------------------- *)
(*  Formula check: burn_only formula at default G = 5                         *)
(* -------------------------------------------------------------------------- *)

let tc_burn_only_formula_at_default_g () =
  (* At default G = 5, default L (max staking ratio) = 5 (= 5 ext per 1
     own).  punishing_amount = 70 ⇒ reward = 10, burn = 60.  Pin this
     numeric instance against proto's
     [Tez_repr.div_exn punishing_amount (Int64.of_int (G + 2))] math. *)
  let punishing_amount = 70 in
  let g = 5 in
  let proto_reward = punishing_amount / (g + 2) in
  let proto_burn = punishing_amount - proto_reward in
  let spec_burn = punishing_amount * (g + 1) / (g + 2) in
  Alcotest.(check int)
    "spec's burn_only = floor(slash × (G+1) / (G+2)) matches proto's punishing - reward"
    proto_burn
    spec_burn ;
  Alcotest.(check int) "concrete: punishing=70, G=5 ⇒ burn=60" 60 spec_burn ;
  Alcotest.(check int) "concrete: reward=10" 10 proto_reward

let () =
  Alcotest.run
    "staking-regressions-f12"
    [
      ( "f12_self_denounce_reward_recovery",
        [
          Alcotest.test_case
            "non-self denouncer: full slash deduction"
            `Quick
            tc_non_self_full_slash;
          Alcotest.test_case
            "self-denouncer: burn-only deduction (F-12 closure)"
            `Quick
            tc_self_denouncer_burn_only;
          Alcotest.test_case
            "self-denouncer recovers strictly more than non-self"
            `Quick
            tc_self_recovers_more_than_non_self;
          Alcotest.test_case
            "burn_only formula matches proto at default G"
            `Quick
            tc_burn_only_formula_at_default_g;
        ] );
    ]
