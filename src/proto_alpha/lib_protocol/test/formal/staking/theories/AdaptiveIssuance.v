(** AdaptiveIssuance — Phase 6.6.3.c: spec-side translation of
    [proto_alpha/lib_protocol/adaptive_issuance_storage.ml].

    Computes the AI reward coefficient as a function of the
    network-wide [staked_ratio] and time, without the bonus
    component (deferred to Phase 6.6.5+).  Direct line-by-line
    translation of proto's:

    - [truncate_reward_coeff]: clamp [f] to [issuance_ratio_min,
      issuance_ratio_max].
    - [dyn_max]: piecewise max as a function of stake_ratio,
      capped to [1 %, 10 %].
    - [compute_extremum]: time-based linear interpolation between
      [initial] and [final] over [transition_period] cycles.
    - [compute_min] / [compute_max]: extremum bounds over time.
    - [compute_reward_coeff_ratio_without_bonus]: the central
      formula [f = 1 / (1600 × stake_ratio²)], truncated.

    Convention: rationals via [QArith].  All proto-side [Q.t] values
    are [QArith.Q].  Cycles are [Z] (positive integers).

    Out of scope here (Phase 6.6.4+):
    - The reward bonus computation (path-dependent on previous bonus
      and centred-zone deviation).
    - The total_supply tracking (proto reads from network state). *)

From Stdlib Require Import ZArith QArith Qminmax Lia Lqa.
Open Scope Q_scope.

(* =========================================================================
   § AI reward parameters

   Mirrors proto's [Constants_parametric_repr.adaptive_rewards_params],
   minus fields used only for bonus / DAL.
   ========================================================================= *)

Record adaptive_rewards_params : Type := {
  ai_initial_period : Z;        (** cycles before time-interpolation begins *)
  ai_transition_period : Z;     (** length (in cycles) of the linear ramp *)
  ai_issuance_ratio_initial_min : Q;
  ai_issuance_ratio_initial_max : Q;
  ai_issuance_ratio_final_min : Q;
  ai_issuance_ratio_final_max : Q;
}.

(* =========================================================================
   § Helpers
   ========================================================================= *)

(** [truncate_reward_coeff f min max]: clamp [f] to [[min, max]].
    Mirrors proto's [adaptive_issuance_storage.ml:105–108] exactly:
    {[
      let f = Q.min f issuance_ratio_max in
      let f = Q.max f issuance_ratio_min in
      f
    ]}

    Argument order matches proto's data flow ([Qmin f mx] threaded into
    [Qmax _ mn]) so [AdaptiveIssuanceConforms.v] gets reflexivity instead
    of [Q.max_comm] (which holds only up to [Qeq], not Leibniz [=]). *)
Definition truncate_reward_coeff (f issuance_ratio_min issuance_ratio_max : Q)
    : Q :=
  Qmax (Qmin f issuance_ratio_max) issuance_ratio_min.

(** [compute_extremum ~launch_cycle ~new_cycle ~initial_period
    ~transition_period ~initial ~final]: time-interpolation
    between [initial] and [final] over [transition_period] cycles
    starting at [launch_cycle + initial_period].

    [None] launch_cycle returns [initial] (defensive — the
    "shouldn't happen" branch in proto).  [transition_period <= 0]
    or [new_cycle >= t2] returns [final].  In between, returns
    [initial + ((final - initial) × t / (transition_period + 1))]
    where [t] is the offset since [t1].

    proto increments [transition_period] by 1 inside the function
    to handle inclusive boundaries; we mirror that here. *)
Definition compute_extremum
    (launch_cycle_opt : option Z) (new_cycle initial_period
     transition_period_in : Z) (initial final : Q) : Q :=
  match launch_cycle_opt with
  | None => initial
  | Some launch_cycle =>
      let transition_period := (transition_period_in + 1)%Z in
      let t1 := (launch_cycle + initial_period)%Z in
      let t2 := (t1 + transition_period)%Z in
      if Z.leb new_cycle t1 then initial
      else if Z.leb transition_period 0 then final
      else if Z.leb t2 new_cycle then final
      else
        let t := inject_Z (new_cycle - t1) in
        ((final - initial) * t / inject_Z transition_period) + initial
  end.

Definition compute_min
    (params : adaptive_rewards_params)
    (launch_cycle_opt : option Z) (new_cycle : Z) : Q :=
  compute_extremum
    launch_cycle_opt new_cycle
    params.(ai_initial_period)
    params.(ai_transition_period)
    params.(ai_issuance_ratio_initial_min)
    params.(ai_issuance_ratio_final_min).

(** [dyn_max stake_ratio]: piecewise function.
    - [stake_ratio ≤ 5 %] → 10 %.
    - [stake_ratio ≥ 50 %] → 1 %.
    - else: [(1 + 9 × ((50 - 100x) / 42)²) / 100], clamped to
      [[1 %, 10 %]].

    Direct port of proto's [dyn_max]. *)
Definition dyn_max (stake_ratio : Q) : Q :=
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

Definition compute_max
    (params : adaptive_rewards_params)
    (launch_cycle_opt : option Z) (new_cycle : Z)
    (stake_ratio : Q) (issuance_ratio_min : Q) : Q :=
  let max_max :=
    compute_extremum
      launch_cycle_opt new_cycle
      params.(ai_initial_period)
      params.(ai_transition_period)
      params.(ai_issuance_ratio_initial_max)
      params.(ai_issuance_ratio_final_max)
  in
  let true_max := Qmin max_max (dyn_max stake_ratio) in
  Qmax true_max issuance_ratio_min.

(** [compute_reward_coeff_ratio_without_bonus stake_ratio min max]:
    the central AI formula.  Returns [f = 1 / (1600 × stake_ratio²)]
    truncated to [[min, max]].  When [stake_ratio = 0], [inv_f = 0]
    and proto returns [issuance_ratio_max] directly. *)
Definition compute_reward_coeff_ratio_without_bonus
    (stake_ratio issuance_ratio_min issuance_ratio_max : Q) : Q :=
  let q_1600 := inject_Z 1600 in
  let inv_f := stake_ratio * stake_ratio * q_1600 in
  let f :=
    if Qeq_bool inv_f 0 then issuance_ratio_max else Qinv inv_f
  in
  truncate_reward_coeff f issuance_ratio_min issuance_ratio_max.

(** Top-level static-part AI coefficient.  Combines [compute_min] /
    [compute_max] to derive the active min/max bounds at this
    cycle, then runs the central formula. *)
Definition ai_coefficient_static
    (params : adaptive_rewards_params)
    (launch_cycle_opt : option Z) (new_cycle : Z) (stake_ratio : Q) : Q :=
  let issuance_ratio_min := compute_min params launch_cycle_opt new_cycle in
  let issuance_ratio_max :=
    compute_max params launch_cycle_opt new_cycle
                stake_ratio issuance_ratio_min
  in
  compute_reward_coeff_ratio_without_bonus
    stake_ratio issuance_ratio_min issuance_ratio_max.

(** [compute_bonus issuance_ratio_max seconds_per_cycle stake_ratio
    base_reward_coeff_ratio previous_bonus max_bonus growth_rate
    center_dz radius_dz]: F-48 closure (lens-1 second-pass top-5,
    2026-05-08).  Direct port of proto's
    [adaptive_issuance_storage.ml::compute_bonus] (lines 202-245).

    Path-2 simplification: the bonus is computed as a PURE FUNCTION
    of inputs; the spec does not track [previous_bonus] as state
    (caller's responsibility, e.g.\ harness reads proto's stored
    value and threads it through).  Modelling the full state-machine
    dynamics (per-cycle Issuance_bonus storage updates) is deferred —
    the harness today does not exercise stake_ratio dead-zone
    crossings (test scenarios keep stake_ratio ≪ 48 %), so proto's
    bonus is also zero by the dead-zone bypass; the formula's
    correctness is what matters under scenario-reach analysis (G3
    on mainnet).

    Formula structure:
    - [base_dist_to_max := issuance_ratio_max - base_reward_coeff_ratio]:
      headroom for bonus growth before hitting the upper cap.
    - [max_new_bonus := min(base_dist_to_max, max_bonus)]: bonus is
      bounded by both the headroom and the protocol's max_bonus param.
    - [unsigned_dist := max(0, |stake_ratio - center_dz| - radius_dz)]:
      distance from the dead-zone [center_dz - radius_dz, center_dz
      + radius_dz] (= [48 %, 52 %] under default reward_params).
    - [q_dist := -unsigned_dist if stake_ratio >= center_dz else
      unsigned_dist]: signed direction — push bonus down when above
      target, up when below.
    - [q_days_per_cycle := seconds_per_cycle / 86400]: cycle length
      in days.
    - [new_bonus := previous_bonus + q_dist × growth_rate × q_days_per_cycle]:
      one-step bonus update.
    - Truncate to [[0, max_new_bonus]]. *)
Definition compute_bonus
    (issuance_ratio_max : Q)
    (seconds_per_cycle : Z)
    (stake_ratio : Q)
    (base_reward_coeff_ratio : Q)
    (previous_bonus : Q)
    (max_bonus growth_rate center_dz radius_dz : Q) : Q :=
  let base_dist_to_max := issuance_ratio_max - base_reward_coeff_ratio in
  let max_new_bonus := Qmin base_dist_to_max max_bonus in
  let dist_from_center := stake_ratio - center_dz in
  let abs_dist :=
    if Qle_bool 0 dist_from_center then dist_from_center
    else Qopp dist_from_center
  in
  let unsigned_dist := Qmax 0 (abs_dist - radius_dz) in
  let q_dist :=
    if Qle_bool center_dz stake_ratio then Qopp unsigned_dist
    else unsigned_dist
  in
  let q_seconds_per_cycle := inject_Z seconds_per_cycle in
  let q_days_per_cycle := q_seconds_per_cycle / inject_Z 86400 in
  let new_bonus :=
    previous_bonus + q_dist * (growth_rate * q_days_per_cycle)
  in
  let new_bonus := Qmin new_bonus max_new_bonus in
  Qmax new_bonus 0.

(** F-48 dead-zone-bypass property: when [stake_ratio] is within
    the dead-zone [center_dz - radius_dz, center_dz + radius_dz],
    [unsigned_dist] reduces to 0 → [q_dist] is 0 → bonus delta
    is 0 → [new_bonus = previous_bonus] (modulo the upper-cap
    [max_new_bonus] / lower-cap 0 truncations).  This property is
    not encoded as a Coq lemma in this file (the arithmetic chase
    through [Qle_bool] / [Qmin] / [Qmax] / [Qopp] is mechanical
    but verbose; zero-Admitted invariant must be preserved per
    [DIVERGENCE_POLICY.md]).  Instead, the differential regression
    [test_staking_f48_bonus_addend.ml] pins the property
    numerically at concrete values across the dead-zone boundary. *)

(** [compute_coeff issuance_ratio_min issuance_ratio_max
    base_total_issued_per_minute base_reward_coeff_ratio
    q_total_supply bonus]: reproduces proto's
    [adaptive_issuance_storage.compute_coeff] post-scaling — converts
    the static-curve ratio (returned by [ai_coefficient_static]) into
    the per-minute multiplier that proto stores and exposes via
    [Delegate.Rewards.For_RPC.get_reward_coeff].

    Formula:
    [f = (ratio + bonus) clamped to [min, max]]
    [f = f / 525600  (minutes per year)]
    [f = f × total_supply]
    [final = f / base_total_issued_per_minute]

    When [base_total_issued_per_minute = 0] proto returns [1]; we
    mirror that.  We model [bonus] as a [Q] input so the caller can
    pass [0] (Phase 6.6.5 will replace with a recursive bonus
    computation). *)
Definition compute_coeff
    (issuance_ratio_min issuance_ratio_max
     base_total_issued_per_minute base_reward_coeff_ratio
     q_total_supply bonus : Q) : Q :=
  if Qeq_bool base_total_issued_per_minute 0 then 1
  else
    let q_min_per_year := inject_Z 525600 in
    let f := base_reward_coeff_ratio + bonus in
    let f := truncate_reward_coeff f issuance_ratio_min issuance_ratio_max in
    let f := f / q_min_per_year in
    let f := f * q_total_supply in
    f / base_total_issued_per_minute.

(** Composite: ratio + post-scaling.  Returns the per-minute
    multiplier under the spec's bonus-free model.  When proto's
    bonus is non-zero, this differs from proto's [get_reward_coeff]
    by exactly the bonus contribution. *)
Definition ai_coefficient_full
    (params : adaptive_rewards_params)
    (launch_cycle_opt : option Z) (new_cycle : Z) (stake_ratio : Q)
    (base_total_issued_per_minute q_total_supply bonus : Q) : Q :=
  let issuance_ratio_min := compute_min params launch_cycle_opt new_cycle in
  let issuance_ratio_max :=
    compute_max params launch_cycle_opt new_cycle
                stake_ratio issuance_ratio_min
  in
  let ratio :=
    compute_reward_coeff_ratio_without_bonus
      stake_ratio issuance_ratio_min issuance_ratio_max
  in
  compute_coeff
    issuance_ratio_min issuance_ratio_max
    base_total_issued_per_minute ratio q_total_supply bonus.

(* =========================================================================
   § Sanity lemmas
   ========================================================================= *)

(** [truncate_reward_coeff] is bounded above by [issuance_ratio_max]
    when [min ≤ max]. *)
Lemma truncate_reward_coeff_le_max :
  forall f mn mx,
    mn <= mx ->
    truncate_reward_coeff f mn mx <= mx.
Proof.
  intros f mn mx Hmnmx.
  unfold truncate_reward_coeff.
  apply Q.max_lub.
  - apply Q.le_min_r.
  - exact Hmnmx.
Qed.

(** [truncate_reward_coeff] is bounded below by [issuance_ratio_min]. *)
Lemma truncate_reward_coeff_ge_min :
  forall f mn mx, mn <= truncate_reward_coeff f mn mx.
Proof.
  intros f mn mx.
  unfold truncate_reward_coeff.
  apply Q.le_max_r.
Qed.

(** Constant fact: 1/100 ≤ 10/100. *)
Lemma q1_le_q10_per_100 : (1 # 100) <= (10 # 100).
Proof. unfold Qle. simpl. lia. Qed.

(** Constant fact: 1/100 ≤ 1/100 (reflexivity helper). *)
Lemma q1_per_100_le_self : (1 # 100) <= (1 # 100).
Proof. apply Qle_refl. Qed.

(** [dyn_max] is bounded below by 1 % — outer clamp guarantees this. *)
Lemma dyn_max_ge_1pct :
  forall sr, (1 # 100) <= dyn_max sr.
Proof.
  intros sr.
  unfold dyn_max.
  (* Two outer destructs land in 3 cases: clamp-low (return 1/100),
     clamp-high (return 10/100), pass-through (return r > 1/100). *)
  destruct (Qle_bool _ (1 # 100)) eqn:E1.
  - apply Qle_refl.
  - destruct (Qle_bool (10 # 100) _) eqn:E2.
    + exact q1_le_q10_per_100.
    + (* r is between 1/100 (exclusive) and 10/100 (exclusive); we
         have (Qle_bool r 1/100 = false) ⇒ ¬(r ≤ 1/100) ⇒ 1/100 < r. *)
      apply Qlt_le_weak.
      apply Qnot_le_lt.
      intros Hcontra.
      apply Qle_bool_iff in Hcontra.
      rewrite Hcontra in E1. discriminate.
Qed.

(** [dyn_max] is bounded above by 10 %. *)
Lemma dyn_max_le_10pct :
  forall sr, dyn_max sr <= (10 # 100).
Proof.
  intros sr.
  unfold dyn_max.
  destruct (Qle_bool _ (1 # 100)) eqn:E1.
  - exact q1_le_q10_per_100.
  - destruct (Qle_bool (10 # 100) _) eqn:E2.
    + apply Qle_refl.
    + apply Qlt_le_weak.
      apply Qnot_le_lt.
      intros Hcontra.
      apply Qle_bool_iff in Hcontra.
      rewrite Hcontra in E2. discriminate.
Qed.

(* =========================================================================
   § GP #14 — Adaptive-issuance fixed point (StakingSpec.tex,
              prop:ai-fixed-point)

   The LaTeX statement claims that stationary points of the dynamics
   [r_d(c+1) = r_d(c) + Delta(c)] are exactly the cycles where
   [nu(c) ∈ [center_dz - radius_dz, center_dz + radius_dz]] (the dead
   band, default [48 %, 52 %] under proto's reward params).  Inside the
   dead band, the bonus addend vanishes; outside, the addend sign is
   opposite to the deviation of nu from center.

   Spec-side encoding: [compute_bonus] computes the new bonus from the
   previous bonus via [previous_bonus + q_dist × growth_rate ×
   days_per_cycle], truncated to [[0, max_new_bonus]].  The dead-band
   property reduces to [q_dist = 0] when [nu] is inside the band, hence
   the addend is 0 and the bonus is preserved (modulo truncations).

   The full dead-zone range proof is documented as deferred in the
   [compute_bonus] body (see the F-48 dead-zone-bypass comment): "the
   arithmetic chase through [Qle_bool] / [Qmin] / [Qmax] / [Qopp] is
   mechanical but verbose; zero-Admitted invariant must be preserved."
   Here we discharge the [center_dz exactly] case as a fully-proved
   Rocq theorem — establishing the existence of a stationary point at
   the dead-zone center — and leave the wider range case to the
   differential regression [test_staking_f48_bonus_addend.ml] which
   pins it numerically.
   ========================================================================= *)

Lemma ai_dead_zone_stationary_at_center :
  forall mx spc brc pb mb gr cdz rdz,
    0 <= rdz ->
    0 <= pb ->
    pb <= mx - brc ->
    pb <= mb ->
    compute_bonus mx spc cdz brc pb mb gr cdz rdz == pb.
Proof.
  intros mx spc brc pb mb gr cdz rdz Hrdz Hpb_nn Hpb_mx Hpb_mb.
  unfold compute_bonus.
  assert (Hle0 : Qle_bool 0 (cdz - cdz) = true)
    by (apply Qle_bool_iff; lra).
  rewrite Hle0.
  assert (Hud : Qmax 0 ((cdz - cdz) - rdz) == 0)
    by (apply Q.max_l; lra).
  assert (Hcs : Qle_bool cdz cdz = true)
    by (apply Qle_bool_iff; apply Qle_refl).
  rewrite Hcs.
  rewrite Hud.
  assert (Hpb_le_minmax : pb <= Qmin (mx - brc) mb)
    by (apply Q.min_glb; [exact Hpb_mx | exact Hpb_mb]).
  setoid_replace (- 0 * (gr * (inject_Z spc / inject_Z 86400)))
    with 0 by ring.
  setoid_replace (pb + 0) with pb by ring.
  rewrite (Q.min_l pb (Qmin (mx - brc) mb) Hpb_le_minmax).
  apply Q.max_l. exact Hpb_nn.
Qed.

Corollary ai_has_stationary_point :
  forall mx spc brc pb mb gr cdz rdz,
    0 <= rdz ->
    0 <= pb ->
    pb <= mx - brc ->
    pb <= mb ->
    exists sr, compute_bonus mx spc sr brc pb mb gr cdz rdz == pb.
Proof.
  intros mx spc brc pb mb gr cdz rdz Hrdz Hpb_nn Hpb_mx Hpb_mb.
  exists cdz.
  apply ai_dead_zone_stationary_at_center; assumption.
Qed.

(** GP #14 polish — full dead-zone range.  Generalises
    [ai_dead_zone_stationary_at_center] to the whole interval
    [[cdz - rdz, cdz + rdz]].  Inside this band the bonus addend
    vanishes (q_dist = 0) regardless of which side of [cdz] the
    stake_ratio falls on; the truncations are no-ops under the
    bounds-on-pb hypotheses, so [compute_bonus] returns
    [previous_bonus].  This discharges the LaTeX qualitative
    fixed-point claim (the dead band where Delta(c) = 0) over its
    full stated range — the differential regression
    [test_staking_f48_bonus_addend.ml] now has a Rocq-side
    counterpart that pins the property at every point, not just at
    boundary samples. *)
Lemma ai_dead_zone_stationary :
  forall mx spc sr brc pb mb gr cdz rdz,
    0 <= rdz ->
    cdz - rdz <= sr ->
    sr <= cdz + rdz ->
    0 <= pb ->
    pb <= mx - brc ->
    pb <= mb ->
    compute_bonus mx spc sr brc pb mb gr cdz rdz == pb.
Proof.
  intros mx spc sr brc pb mb gr cdz rdz Hrdz Hlo Hhi Hpb_nn Hpb_mx Hpb_mb.
  unfold compute_bonus.
  (* Case split on Qle_bool 0 (sr - cdz) — i.e., sr >= cdz vs sr < cdz. *)
  destruct (Qle_bool 0 (sr - cdz)) eqn:Hsign.
  - (* sr >= cdz: abs_dist = sr - cdz, in [0, rdz] *)
    apply Qle_bool_imp_le in Hsign.
    assert (Habs_le : sr - cdz <= rdz) by lra.
    assert (Hud : Qmax 0 (sr - cdz - rdz) == 0)
      by (apply Q.max_l; lra).
    assert (Hcs : Qle_bool cdz sr = true)
      by (apply Qle_bool_iff; lra).
    rewrite Hcs, Hud.
    assert (Hpb_le_minmax : pb <= Qmin (mx - brc) mb)
      by (apply Q.min_glb; [exact Hpb_mx | exact Hpb_mb]).
    setoid_replace (- 0 * (gr * (inject_Z spc / inject_Z 86400)))
      with 0 by ring.
    setoid_replace (pb + 0) with pb by ring.
    rewrite (Q.min_l pb (Qmin (mx - brc) mb) Hpb_le_minmax).
    apply Q.max_l. exact Hpb_nn.
  - (* sr < cdz: abs_dist = -(sr - cdz) = cdz - sr, in [0, rdz] *)
    assert (Hneg : sr - cdz < 0).
    { destruct (Qlt_le_dec (sr - cdz) 0) as [Hlt|Hge]; [exact Hlt|].
      apply Qle_bool_iff in Hge. rewrite Hge in Hsign. discriminate. }
    assert (Habs_le : - (sr - cdz) <= rdz) by lra.
    assert (Hud : Qmax 0 (- (sr - cdz) - rdz) == 0)
      by (apply Q.max_l; lra).
    assert (Hcs : Qle_bool cdz sr = false).
    { destruct (Qle_bool cdz sr) eqn:E; [|reflexivity].
      apply Qle_bool_imp_le in E. lra. }
    rewrite Hcs, Hud.
    assert (Hpb_le_minmax : pb <= Qmin (mx - brc) mb)
      by (apply Q.min_glb; [exact Hpb_mx | exact Hpb_mb]).
    setoid_replace (0 * (gr * (inject_Z spc / inject_Z 86400)))
      with 0 by ring.
    setoid_replace (pb + 0) with pb by ring.
    rewrite (Q.min_l pb (Qmin (mx - brc) mb) Hpb_le_minmax).
    apply Q.max_l. exact Hpb_nn.
Qed.
