(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** AdaptiveIssuanceConforms — Rocq mechanization of the OCaml protocol's
    adaptive-issuance arithmetic, and forward-simulation lemmas connecting
    it to the spec in [AdaptiveIssuance.v].

    This closes the trust-root expansion noted in the policy audit (the
    hand-written [extraction/AdaptiveIssuance.ml] was previously
    "equivalent by inspection" only).  After Phase 6.6.3.c+iii, the
    OCaml AI computation is auto-extracted from [AdaptiveIssuance.v];
    this file proves that the spec equals proto's algorithm by Qed
    lemmas, mirroring [SharesProtocol.v] for the share arithmetic.

    The formulas encoded here are quoted from
    [src/proto_alpha/lib_protocol/adaptive_issuance_storage.ml] lines
    105–271 (truncate_reward_coeff, compute_extremum, compute_min,
    dyn_max, compute_max, compute_reward_coeff_ratio_without_bonus,
    compute_coeff).

    Bonus computation is deliberately omitted — proto's [compute_bonus]
    is path-dependent on the previous bonus and only fires inside the
    centred zone, neither of which the spec models yet.  The spec's
    [compute_coeff] takes [bonus] as an opaque [Q] input, and the
    Conforms lemma quantifies over that input — so when proto's
    [bonus = Q.zero] (our test regime, [stake_ratio ≪ 48 %]), spec
    and proto agree exactly.

    If any proof below fails, the spec has drifted from the protocol —
    or the protocol has changed and we need to re-extract the
    formulas. *)

From Stdlib Require Import ZArith QArith Qminmax Lia.
Require Import StakingSpec.AdaptiveIssuance.

Open Scope Q_scope.

(* =========================================================================
   § Protocol arithmetic — faithful Rocq transcription
   ========================================================================= *)

(** [proto_truncate_reward_coeff f mn mx] mirrors proto's
    [truncate_reward_coeff ~issuance_ratio_min:mn ~issuance_ratio_max:mx f]
    ([adaptive_issuance_storage.ml:105–108]):
    {[
      let f = Q.min f issuance_ratio_max in
      let f = Q.max f issuance_ratio_min in
      f
    ]}

    Note the argument order: proto's labelled args put [mn] first, but
    the value flow is [Qmax (Qmin f mx) mn].  The spec's
    [truncate_reward_coeff f mn mx] computes [Qmax mn (Qmin f mx)]
    instead — equal by [Q.max_comm] (the conformance proof below). *)
Definition proto_truncate_reward_coeff (f mn mx : Q) : Q :=
  Qmax (Qmin f mx) mn.

(** [proto_compute_extremum] mirrors
    [adaptive_issuance_storage.ml:110–126]:
    {[
      match launch_cycle with
      | None -> initial
      | Some launch_cycle ->
          let transition_period = transition_period + 1 in
          let t1 = safe_cycle_add launch_cycle initial_period in
          let t2 = safe_cycle_add t1 transition_period in
          if Cycle_repr.(new_cycle <= t1) then initial
          else if
            Compare.Int.(transition_period <= 0) || Cycle_repr.(new_cycle >= t2)
          then final
          else
            let t = Cycle_repr.diff new_cycle t1 |> Q.of_int32 in
            Q.(((final - initial) * t / of_int transition_period) + initial)
    ]}

    [safe_cycle_add] saturates on int32 overflow; we model it as plain
    [Z.add] (cycles never approach 2^31 in our scenarios — formal
    saturation is out of scope, see the trust root note in
    [STATUS.md]). *)
Definition proto_compute_extremum
    (launch_cycle_opt : option Z) (new_cycle initial_period
     transition_period_in : Z) (initial final : Q) : Q :=
  match launch_cycle_opt with
  | None => initial
  | Some launch_cycle =>
      let transition_period := (transition_period_in + 1)%Z in
      let t1 := (launch_cycle + initial_period)%Z in
      let t2 := (t1 + transition_period)%Z in
      if Z.leb new_cycle t1 then initial
      else if orb (Z.leb transition_period 0) (Z.leb t2 new_cycle) then final
      else
        let t := inject_Z (new_cycle - t1) in
        ((final - initial) * t / inject_Z transition_period) + initial
  end.

(** [proto_dyn_max] mirrors [adaptive_issuance_storage.ml:146–162].
    Proto uses [Compare.Q.<=] / [Compare.Q.>=] which compile to
    [Qle] / [Qge] (decidable on [Q]).  We use [Qle_bool] + the standard
    flip [Qle_bool y x] for [x >= y]. *)
Definition proto_dyn_max (stake_ratio : Q) : Q :=
  let q5_100 := 5 # 100 in
  let q50_100 := 50 # 100 in
  let q1_100 := 1 # 100 in
  let q10_100 := 10 # 100 in
  let r :=
    if Qle_bool stake_ratio q5_100 then q10_100
    else if Qle_bool q50_100 stake_ratio then q1_100
    else
      let q9 := inject_Z 9 in
      let q50 := inject_Z 50 in
      let q100 := inject_Z 100 in
      let q42 := inject_Z 42 in
      let x := stake_ratio in
      let to_square := (q50 - q100 * x) / q42 in
      (1 + q9 * to_square * to_square) / q100
  in
  if Qle_bool r q1_100 then q1_100
  else if Qle_bool q10_100 r then q10_100
  else r.

(** [proto_compute_min] / [proto_compute_max] mirror
    [adaptive_issuance_storage.ml:128–144] and 164–189. *)
Definition proto_compute_min
    (params : adaptive_rewards_params)
    (launch_cycle_opt : option Z) (new_cycle : Z) : Q :=
  proto_compute_extremum
    launch_cycle_opt new_cycle
    params.(ai_initial_period)
    params.(ai_transition_period)
    params.(ai_issuance_ratio_initial_min)
    params.(ai_issuance_ratio_final_min).

Definition proto_compute_max
    (params : adaptive_rewards_params)
    (launch_cycle_opt : option Z) (new_cycle : Z)
    (stake_ratio issuance_ratio_min : Q) : Q :=
  let max_max :=
    proto_compute_extremum
      launch_cycle_opt new_cycle
      params.(ai_initial_period)
      params.(ai_transition_period)
      params.(ai_issuance_ratio_initial_max)
      params.(ai_issuance_ratio_final_max)
  in
  let true_max := Qmin max_max (proto_dyn_max stake_ratio) in
  Qmax true_max issuance_ratio_min.

(** [proto_compute_reward_coeff_ratio_without_bonus] mirrors
    [adaptive_issuance_storage.ml:191–200]:
    {[
      let q_1600 = Q.of_int 1600 in
      let inv_f = Q.(mul (mul stake_ratio stake_ratio) q_1600) in
      let f =
        if Q.(inv_f = zero) then issuance_ratio_max else Q.inv inv_f
      in
      truncate_reward_coeff ~issuance_ratio_min ~issuance_ratio_max f
    ]} *)
Definition proto_compute_reward_coeff_ratio_without_bonus
    (stake_ratio issuance_ratio_min issuance_ratio_max : Q) : Q :=
  let q_1600 := inject_Z 1600 in
  let inv_f := stake_ratio * stake_ratio * q_1600 in
  let f :=
    if Qeq_bool inv_f 0 then issuance_ratio_max else Qinv inv_f
  in
  proto_truncate_reward_coeff f issuance_ratio_min issuance_ratio_max.

(** [proto_compute_coeff] mirrors [adaptive_issuance_storage.ml:247–271]
    {[
      if Tez_repr.(base_total_issued_per_minute = zero) then Q.one
      else
        let q_base_total_issued_per_minute =
          Tez_repr.to_mutez base_total_issued_per_minute |> Q.of_int64
        in
        let f = Q.add base_reward_coeff_ratio (bonus :> Q.t) in
        let f = truncate_reward_coeff ~issuance_ratio_min ~issuance_ratio_max f in
        let f = Q.div f q_min_per_year in
        let f = Q.mul f q_total_supply in
        Q.div f q_base_total_issued_per_minute
    ]}

    Proto's [base_total_issued_per_minute : Tez_repr.t] is converted to
    [Q.t] inside the function; the spec accepts the [Q] directly.  The
    [= zero] check is at the [Tez_repr] level in proto, but reduces to
    [Qeq_bool ... 0] post-conversion — the spec already accepts a [Q]
    so the check is direct. *)
Definition proto_compute_coeff
    (issuance_ratio_min issuance_ratio_max
     base_total_issued_per_minute base_reward_coeff_ratio
     q_total_supply bonus : Q) : Q :=
  if Qeq_bool base_total_issued_per_minute 0 then 1
  else
    let q_min_per_year := inject_Z 525600 in
    let f := base_reward_coeff_ratio + bonus in
    let f := proto_truncate_reward_coeff f issuance_ratio_min issuance_ratio_max in
    let f := f / q_min_per_year in
    let f := f * q_total_supply in
    f / base_total_issued_per_minute.

(* =========================================================================
   § Forward-simulation lemmas:  spec == protocol
   ========================================================================= *)

(** [truncate_reward_coeff_conforms]: spec and proto compute the same
    expression syntactically (after the 2026-04-27 spec edit aligning
    [truncate_reward_coeff]'s argument order with proto's data flow). *)
Lemma truncate_reward_coeff_conforms : forall f mn mx,
  truncate_reward_coeff f mn mx = proto_truncate_reward_coeff f mn mx.
Proof. intros f mn mx. reflexivity. Qed.

(** [compute_extremum_conforms]: spec's split [if A then X else if B then X
    else Y] equals proto's combined [if A || B then X else Y].  Case split
    on each boolean. *)
Lemma compute_extremum_conforms : forall lc nc ip tp ini fnl,
  compute_extremum lc nc ip tp ini fnl
  = proto_compute_extremum lc nc ip tp ini fnl.
Proof.
  intros [lc|] nc ip tp ini fnl;
    unfold compute_extremum, proto_compute_extremum; [|reflexivity].
  destruct (Z.leb nc (lc + ip)); [reflexivity|].
  destruct (Z.leb (tp + 1) 0); destruct (Z.leb (lc + ip + (tp + 1)) nc);
    simpl; reflexivity.
Qed.

(** [compute_min_conforms]: spec's [compute_min] composes
    [compute_extremum] in the same way as proto. *)
Lemma compute_min_conforms : forall p lc nc,
  compute_min p lc nc = proto_compute_min p lc nc.
Proof.
  intros p lc nc.
  unfold compute_min, proto_compute_min.
  apply compute_extremum_conforms.
Qed.

(** [dyn_max_conforms]: textually identical between spec and proto. *)
Lemma dyn_max_conforms : forall sr,
  dyn_max sr = proto_dyn_max sr.
Proof. intros sr. reflexivity. Qed.

(** [compute_max_conforms]: composes [compute_extremum_conforms] +
    [dyn_max_conforms]. *)
Lemma compute_max_conforms : forall p lc nc sr mn,
  compute_max p lc nc sr mn = proto_compute_max p lc nc sr mn.
Proof.
  intros p lc nc sr mn.
  unfold compute_max, proto_compute_max.
  rewrite compute_extremum_conforms, dyn_max_conforms.
  reflexivity.
Qed.

(** [compute_reward_coeff_ratio_without_bonus_conforms]: the only
    difference is proto's [truncate_reward_coeff] (= proto's clamp
    order) vs spec's [truncate_reward_coeff] (= spec's clamp order).
    The Conforms reduces to the [truncate] conformance. *)
Lemma compute_reward_coeff_ratio_without_bonus_conforms :
  forall sr mn mx,
    compute_reward_coeff_ratio_without_bonus sr mn mx
    = proto_compute_reward_coeff_ratio_without_bonus sr mn mx.
Proof.
  intros sr mn mx.
  unfold compute_reward_coeff_ratio_without_bonus,
         proto_compute_reward_coeff_ratio_without_bonus.
  destruct (Qeq_bool (sr * sr * inject_Z 1600) 0); apply truncate_reward_coeff_conforms.
Qed.

(** [compute_coeff_conforms]: same — depends only on the [truncate]
    conformance. *)
Lemma compute_coeff_conforms :
  forall mn mx base ratio sup bonus,
    compute_coeff mn mx base ratio sup bonus
    = proto_compute_coeff mn mx base ratio sup bonus.
Proof.
  intros mn mx base ratio sup bonus.
  unfold compute_coeff, proto_compute_coeff.
  destruct (Qeq_bool base 0); [reflexivity|].
  rewrite truncate_reward_coeff_conforms.
  reflexivity.
Qed.

(** [ai_coefficient_static_conforms]: composite of [compute_min],
    [compute_max], and [compute_reward_coeff_ratio_without_bonus]
    — all of which conform.  Spec's intermediate lets are textually
    identical to proto's; equality follows by rewriting under the
    component conformances. *)
Definition proto_ai_coefficient_static
    (params : adaptive_rewards_params)
    (launch_cycle_opt : option Z) (new_cycle : Z) (stake_ratio : Q) : Q :=
  let issuance_ratio_min :=
    proto_compute_min params launch_cycle_opt new_cycle in
  let issuance_ratio_max :=
    proto_compute_max params launch_cycle_opt new_cycle
                      stake_ratio issuance_ratio_min in
  proto_compute_reward_coeff_ratio_without_bonus
    stake_ratio issuance_ratio_min issuance_ratio_max.

Lemma ai_coefficient_static_conforms :
  forall p lc nc sr,
    ai_coefficient_static p lc nc sr = proto_ai_coefficient_static p lc nc sr.
Proof.
  intros p lc nc sr.
  unfold ai_coefficient_static, proto_ai_coefficient_static.
  rewrite compute_min_conforms.
  rewrite compute_max_conforms.
  rewrite compute_reward_coeff_ratio_without_bonus_conforms.
  reflexivity.
Qed.

(** [ai_coefficient_full_conforms]: composite of all the above plus
    [compute_coeff].  Quantified over the (opaque) [bonus] input — so
    when proto's [bonus = Q.zero] (our test regime), the equality is
    exact; when proto's [bonus ≠ 0], the spec's caller passes
    [bonus = 0] and the equation states the spec computes the
    bonus-free analogue, off by exactly the proto-side bonus
    contribution.  Phase 6.6.6+ would close the bonus modeling. *)
Definition proto_ai_coefficient_full
    (params : adaptive_rewards_params)
    (launch_cycle_opt : option Z) (new_cycle : Z) (stake_ratio : Q)
    (base_total_issued_per_minute q_total_supply bonus : Q) : Q :=
  let issuance_ratio_min :=
    proto_compute_min params launch_cycle_opt new_cycle in
  let issuance_ratio_max :=
    proto_compute_max params launch_cycle_opt new_cycle
                      stake_ratio issuance_ratio_min in
  let ratio :=
    proto_compute_reward_coeff_ratio_without_bonus
      stake_ratio issuance_ratio_min issuance_ratio_max in
  proto_compute_coeff
    issuance_ratio_min issuance_ratio_max
    base_total_issued_per_minute ratio q_total_supply bonus.

Lemma ai_coefficient_full_conforms :
  forall p lc nc sr base sup bonus,
    ai_coefficient_full p lc nc sr base sup bonus
    = proto_ai_coefficient_full p lc nc sr base sup bonus.
Proof.
  intros p lc nc sr base sup bonus.
  unfold ai_coefficient_full, proto_ai_coefficient_full.
  rewrite compute_min_conforms.
  rewrite compute_max_conforms.
  rewrite compute_reward_coeff_ratio_without_bonus_conforms.
  rewrite compute_coeff_conforms.
  reflexivity.
Qed.
