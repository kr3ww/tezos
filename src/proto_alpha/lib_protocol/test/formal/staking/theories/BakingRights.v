(** BakingRights — Phase 6.6.4: spec-side translation of proto's
    baking-rights / leader-selection eligibility filter and
    distribution sampler.

    Scope choice (committed 2026-04-26, retracted 2026-04-27 after the
    [stk_delegated] lift):
    - Models proto's [Stake_storage.fold_on_active_delegates_with_minimal_stake_es]
      eligibility filter line-by-line: a baker is eligible iff
      [has_minimal_frozen_stake] AND [has_minimal_stake_to_participate].
    - Models the stake-weighted leader-selection distribution as a
      cumulative-CDF sampler: a draw [r ∈ [0, total_stake)] picks the
      baker whose prefix-sum interval contains [r].  This produces the
      same probability distribution as proto's alias method but does
      NOT agree pointwise on the same random input (different
      mappings).
    - [baker_staking_weight] now mirrors proto's
      [Stake_repr.staking_weight = frozen + weighted_delegated] exactly
      — the [stk_delegated] lift (commit ec704f013c) tracks the
      delegated component so the simplification "weighted_delegated =
      0" no longer holds and the spec is unconditionally faithful.
      (Older revisions documented this as a "scope choice"; per
      CONFORMANCE_POLICY §"Scope-restriction retraction on closure",
      the cause has been removed.)
    - [apply_limits] (proto's per-baker cap on delegation-over-baking
      ratio) is still deferred — that's about RATIO clamping, not
      delegation tracking; orthogonal to the [stk_delegated] lift.
    - The actual hash-and-redraw pseudo-random source ([Random] module
      in [delegate_sampler.ml]) is OUT OF SCOPE — we model the sampler
      as a deterministic function of [(distribution, random_value)]
      and treat the random value as an opaque [Z].

    Conformance acceptance: spec's [stake_distribution] over a given
    [network_state] equals proto's eligible-baker list (under
    minimal_stake / minimal_frozen_stake constants). *)

From Stdlib Require Import ZArith List Bool Lia.
Require Import StakingSpec.StakingTypes.
Require Import StakingSpec.ConsensusStakingSpec.
Require Import StakingSpec.NetworkStakingSpec.
Open Scope Z_scope.
Import ListNotations.

(* =========================================================================
   § Per-baker stake weight and eligibility
   ========================================================================= *)

(** [baker_total_frozen sigma]: the FROZEN-only portion of a baker's
    stake.  Equals [stk_self_stake + stk_staked_frozen].  Used where
    only frozen tez are admissible (e.g. as a building block; we
    keep this definition for [Print Assumptions]-style sanity
    lemmas that lower-bound the staking weight by the frozen
    portion, see [baker_total_frozen_le_staking_weight]). *)
Definition baker_total_frozen (sigma : staking_state) : Z :=
  sigma.(stk_self_stake) + sigma.(stk_staked_frozen).

(** [baker_staking_weight sigma]: spec's analogue of proto's
    [Stake_repr.staking_weight = frozen + weighted_delegated].
    Equals [stk_self_stake + stk_staked_frozen + stk_delegated].
    Used by [has_minimal_stake_to_participate_b] and by
    [stake_distribution] as the per-baker weight in the leader-
    selection distribution. *)
Definition baker_staking_weight (sigma : staking_state) : Z :=
  sigma.(stk_self_stake) + sigma.(stk_staked_frozen) + sigma.(stk_delegated).

(** Mirrors proto's [Full_staking_balance_repr.has_minimal_frozen_stake]:
    [own_frozen ≥ minimal_frozen_stake], where [own_frozen = stk_self_stake]
    in our model. *)
Definition has_minimal_frozen_stake_b
    (sigma : staking_state) (minimal_frozen_stake : Z) : bool :=
  Z.geb sigma.(stk_self_stake) minimal_frozen_stake.

(** Mirrors proto's [Stake_repr.has_minimal_stake_to_participate]:
    [frozen + weighted_delegated ≥ minimal_stake].  Now exact (no
    longer dependent on the [weighted_delegated = 0] simplification —
    see the file header). *)
Definition has_minimal_stake_to_participate_b
    (sigma : staking_state) (minimal_stake : Z) : bool :=
  Z.geb (baker_staking_weight sigma) minimal_stake.

(** [eligible_baker sigma min_frozen min_stake] mirrors the AND-guard
    in proto's [get_stakes] composed with proto's network-level
    forbidden-set filter at [Raw_context.Consensus.forbidden_delegates].
    All three conditions must hold: minimal-frozen-stake threshold,
    minimal-stake-to-participate threshold, and not currently forbidden.
    The [stk_forbidden] term closes Finding F-17 (lens-1 top-5):
    proto excludes forbidden delegates from rights via the in-memory
    set, while spec's per-baker [stk_forbidden] flag was previously
    consulted only by [do_stake] / [do_denounce]. *)
Definition eligible_baker
    (sigma : staking_state) (minimal_frozen_stake minimal_stake : Z) : bool :=
  has_minimal_frozen_stake_b sigma minimal_frozen_stake
  && has_minimal_stake_to_participate_b sigma minimal_stake
  && negb sigma.(stk_forbidden).

(* =========================================================================
   § Stake distribution from network state

   Closure of Finding F-30 (lens-1 top-5, 2026-05-08): proto's
   [Delegate_sampler.attestation_slot_owner] resolves leader/attester
   selection at level L via [stake_info_for_cycle level.cycle] which
   reads [Stake_storage.get_selected_distribution ctxt level.cycle] —
   i.e., a snap that was written at cycle [level.cycle - consensus_
   rights_delay] (per [Delegate_sampler.select_new_distribution_at_
   cycle_end]).  Spec must mirror this: per-baker WEIGHT comes from
   [net_selection] at the rights cycle, NOT from the live pool state.
   Eligibility (min-frozen-stake + min-stake threshold + stk_forbidden,
   per F-17 closure) stays on the LIVE baker state since proto's set-
   membership / threshold checks are also live at selection time.

   Cycle-key convention (matches [do_reward_net]
   [NetworkStakingSpec.v:399-405] verbatim): the snap stored at key
   [cycle] is the snap that determines rights/rewards FOR that cycle;
   it was written at cycle [cycle - RightsDelay] reflecting earlier
   stake state.  Look up via [cmap_pair_get cycle (net_sel_lookup b n)]
   and sum [fst + snd] to recover [F + A + weighted_delegated] (the
   spec analogue of proto's [Stake_repr.staking_weight = frozen +
   weighted_delegated], evaluated against the snapped pool).
   ========================================================================= *)

(** [snap_baker_weight n b cycle]: per-baker staking weight at [cycle]
    resolved via the network-level [net_selection] snap.  Sum of the
    pair components: [fst = F + A] (frozen + AI-allowed-staked-frozen),
    [snd = weighted_delegated] (snap_min-derived, capped by [F * L]).
    Returns 0 if [b] has no entry at [cycle] in [net_selection] or the
    pair is absent — cold-start safe; production callers seed via
    [build()] and refresh per-cycle through [do_global_tick].  Closes
    F-30. *)
Definition snap_baker_weight
    (sel : list (address * cmap_pair)) (b : address) (cycle : Z) : Z :=
  let p := cmap_pair_get cycle (net_sel_lookup_entries b sel) in
  fst p + snd p.

(** [stake_distribution_bakers_at sel ps cycle min_frozen min_stake]:
    eligibility-filter the baker list [ps] using LIVE baker state, but
    resolve each kept baker's weight via [snap_baker_weight sel _ cycle].
    Mirrors proto's leader-selection at cycle K: live forbidden-set +
    live min-thresholds, weight from [Selected_distribution_for_cycle K].
    Order preserved.  Closes F-30 at the function level. *)
Fixpoint stake_distribution_bakers_at
    (sel : list (address * cmap_pair))
    (ps : list (address * staking_state))
    (cycle minimal_frozen_stake minimal_stake : Z)
    : list (address * Z) :=
  match ps with
  | [] => []
  | (a, sigma) :: rest =>
      let tail := stake_distribution_bakers_at sel rest cycle minimal_frozen_stake minimal_stake in
      if eligible_baker sigma minimal_frozen_stake minimal_stake
      then (a, snap_baker_weight sel a cycle) :: tail
      else tail
  end.

(** [stake_distribution n cycle …]: project [net_selection n] +
    [bakers n] and delegate to [stake_distribution_bakers_at].  The
    [cycle] argument names the rights cycle; pass [current_cycle n]
    for "rights at the current cycle" (matches [do_reward_net]'s
    snap-read convention).  Pre-F-30 callers used this without a
    cycle argument (and read live weights); update to thread a
    cycle. *)
Definition stake_distribution
    (n : network_state) (cycle minimal_frozen_stake minimal_stake : Z)
    : list (address * Z) :=
  stake_distribution_bakers_at
    (net_selection n) (bakers n) cycle minimal_frozen_stake minimal_stake.

(** Sum of weights over a distribution. *)
Fixpoint total_active_stake (d : list (address * Z)) : Z :=
  match d with
  | [] => 0
  | (_, w) :: rest => w + total_active_stake rest
  end.

(* =========================================================================
   § Cumulative-CDF sampler
   ========================================================================= *)

(** [cumulative_cdf d]: prefix-sum CDF of distribution [d].  The
    [i]-th element [(a_i, c_i)] satisfies
    [c_i = sum_{j ≤ i} weight_j], so the interval [(c_{i-1}, c_i]]
    has size [weight_i].  Used by [baking_rights_sample] to invert
    a uniform draw into a baker. *)
Fixpoint cumulative_cdf_aux (d : list (address * Z)) (acc : Z)
    : list (address * Z) :=
  match d with
  | [] => []
  | (a, w) :: rest =>
      let acc' := acc + w in
      (a, acc') :: cumulative_cdf_aux rest acc'
  end.

Definition cumulative_cdf (d : list (address * Z)) : list (address * Z) :=
  cumulative_cdf_aux d 0.

(** [baking_rights_sample d r] picks the first baker whose CDF
    threshold strictly exceeds [r].  Caller is responsible for
    ensuring [r ∈ [0, total_active_stake d)] — outside this range,
    behaviour is well-defined but may return [None] (when [r ≥ total]). *)
Fixpoint baking_rights_sample_aux
    (cdf : list (address * Z)) (r : Z) : option address :=
  match cdf with
  | [] => None
  | (a, c) :: rest =>
      if Z.ltb r c then Some a
      else baking_rights_sample_aux rest r
  end.

Definition baking_rights_sample
    (d : list (address * Z)) (r : Z) : option address :=
  baking_rights_sample_aux (cumulative_cdf d) r.

(* =========================================================================
   § Sanity lemmas
   ========================================================================= *)

Lemma baker_total_frozen_nonneg :
  forall sigma,
    0 <= sigma.(stk_self_stake) ->
    0 <= sigma.(stk_staked_frozen) ->
    0 <= baker_total_frozen sigma.
Proof. intros. unfold baker_total_frozen. lia. Qed.

Lemma baker_staking_weight_nonneg :
  forall sigma,
    0 <= sigma.(stk_self_stake) ->
    0 <= sigma.(stk_staked_frozen) ->
    0 <= sigma.(stk_delegated) ->
    0 <= baker_staking_weight sigma.
Proof. intros. unfold baker_staking_weight. lia. Qed.

(** [baker_total_frozen] lower-bounds [baker_staking_weight] when the
    delegated component is non-negative. *)
Lemma baker_total_frozen_le_staking_weight :
  forall sigma,
    0 <= sigma.(stk_delegated) ->
    baker_total_frozen sigma <= baker_staking_weight sigma.
Proof.
  intros. unfold baker_total_frozen, baker_staking_weight. lia.
Qed.

(** Eligible bakers have positive staking weight, provided minimal_stake > 0. *)
Lemma eligible_baker_positive_stake :
  forall sigma min_frz min_stk,
    0 < min_stk ->
    eligible_baker sigma min_frz min_stk = true ->
    0 < baker_staking_weight sigma.
Proof.
  intros sigma min_frz min_stk Hpos Helig.
  unfold eligible_baker, has_minimal_frozen_stake_b,
         has_minimal_stake_to_participate_b in Helig.
  apply andb_true_iff in Helig as [Helig _].
  apply andb_true_iff in Helig as [_ Hge].
  apply Z.geb_le in Hge.
  lia.
Qed.

(** Forbidden bakers are never eligible (Finding F-17 closure
    invariant).  Mirrors proto's network-level
    [Raw_context.Consensus.forbidden_delegates] exclusion at
    rights-computation time. *)
Lemma forbidden_baker_not_eligible :
  forall sigma min_frz min_stk,
    sigma.(stk_forbidden) = true ->
    eligible_baker sigma min_frz min_stk = false.
Proof.
  intros sigma min_frz min_stk Hfbdn.
  unfold eligible_baker.
  rewrite Hfbdn. simpl. apply andb_false_r.
Qed.

(** total_active_stake of an empty distribution is 0. *)
Lemma total_active_stake_nil : total_active_stake [] = 0.
Proof. reflexivity. Qed.

(** total_active_stake is non-negative when all weights are. *)
Lemma total_active_stake_nonneg :
  forall d,
    Forall (fun '(_, w) => 0 <= w) d ->
    0 <= total_active_stake d.
Proof.
  induction d as [|[a w] rest IH]; intros Hall; simpl; [lia|].
  inversion Hall; subst.
  specialize (IH H2).
  lia.
Qed.

(** GP #3 — Rights fractions sum to 1 (StakingSpec.tex, prop:rights-sum).
    The denominator of [rights_frac] equals the sum of the numerators:
    [total_active_stake d = Σ (snd e | e ∈ d)].  This is the definitional
    content of [total_active_stake]; given each weight is a baker's
    [snap_baker_weight] ([rights_proportional] below), it follows that
    the integer numerators sum to the integer denominator, so the
    fractional shares sum to 1 over Q. *)
Lemma total_active_stake_eq_sum_weights :
  forall d : list (address * Z),
    total_active_stake d = fold_right Z.add 0 (map snd d).
Proof.
  induction d as [|[a w] rest IH]; simpl.
  - reflexivity.
  - rewrite IH. reflexivity.
Qed.

(** stake_distribution is a sub-list of [bakers n] filtered by
    [eligible_baker], with weights resolved via [snap_baker_weight]
    at the requested [cycle].  Every (a, w) in
    [stake_distribution n cycle …] corresponds to an entry (a, sigma)
    in [bakers n] with w = [snap_baker_weight (net_selection n) a cycle].
    Post-F-30 (2026-05-08): weight clause changed from
    [baker_staking_weight sigma] (live) to the snap form. *)
Lemma stake_distribution_in_net :
  forall n cycle min_frz min_stk a w,
    In (a, w) (stake_distribution n cycle min_frz min_stk) ->
    exists sigma,
      In (a, sigma) (bakers n) /\
      eligible_baker sigma min_frz min_stk = true /\
      w = snap_baker_weight (net_selection n) a cycle.
Proof.
  intros n cycle min_frz min_stk a w. unfold stake_distribution.
  induction (bakers n) as [|[b sigma] rest IH]; intros Hin; simpl in *.
  - contradiction.
  - destruct (eligible_baker sigma min_frz min_stk) eqn:Helig.
    + simpl in Hin. destruct Hin as [Heq | Hin].
      * inversion Heq; subst.
        exists sigma.
        split; [left; reflexivity | split; [exact Helig | reflexivity]].
      * destruct (IH Hin) as [s' [H1 [H2 H3]]].
        exists s'. split; [right; exact H1 | split; [exact H2 | exact H3]].
    + destruct (IH Hin) as [s' [H1 [H2 H3]]].
      exists s'. split; [right; exact H1 | split; [exact H2 | exact H3]].
Qed.

(** GP #13 — Rights proportionality (StakingSpec.tex,
    prop:rights-proportional).  Each entry [(a, w)] in
    [stake_distribution n c …] satisfies [w = snap_baker_weight
    (net_selection n) a c]: the weight in the distribution IS the
    baker's snap-baking-power.  Citation-friendly form of
    [stake_distribution_in_net] (strips the [exists sigma]). *)
Lemma rights_proportional :
  forall n cycle min_frz min_stk a w,
    In (a, w) (stake_distribution n cycle min_frz min_stk) ->
    w = snap_baker_weight (net_selection n) a cycle.
Proof.
  intros n cycle min_frz min_stk a w Hin.
  destruct (stake_distribution_in_net _ _ _ _ _ _ Hin)
    as [_ [_ [_ Hw]]].
  exact Hw.
Qed.

(** GP #4 / #15 — Reward conservation (StakingSpec.tex,
    prop:reward-conservation, both per-cycle and network-level forms).

    For a distribution [d] of (baker, baking_power) pairs and total
    cycle reward [R], the per-delegate share is
    [rho_d = floor(R × baking_power_d / total_active_stake d)].  The
    aggregate satisfies [Σ rho_d <= R], with residual ≤ |d| mutez (one
    per delegate to floor-rounding loss).

    Per-cycle (#4) and network-level (#15) are the same identity; the
    network state contributes only via [stake_distribution] producing
    the underlying [d] list.  Both are recorded against
    [reward_conservation_aggregate]. *)

Definition reward_share (R bp tas : Z) : Z :=
  if Z.eqb tas 0 then 0 else (R * bp) / tas.

Fixpoint sum_reward_shares (R : Z) (d : list (address * Z)) (tas : Z) : Z :=
  match d with
  | [] => 0
  | (_, bp) :: rest => reward_share R bp tas + sum_reward_shares R rest tas
  end.

(** Key arithmetic helper: [tas × Σ floor(R × bp_i / tas) <= R × Σ bp_i].
    Each summand satisfies [tas × floor(R × bp_i / tas) <= R × bp_i] by
    [Z.mul_div_le]; the inductive step distributes [tas] and applies the
    IH. *)
Lemma sum_times_tas_le_R_times_sum :
  forall (xs : list Z) (R tas : Z),
    0 < tas ->
    Forall (fun x => 0 <= x) xs ->
    0 <= R ->
    tas * fold_right Z.add 0 (map (fun x => (R * x) / tas) xs)
    <= R * fold_right Z.add 0 xs.
Proof.
  induction xs as [| x rest IH]; intros R tas Htas Hxs HR.
  - simpl. lia.
  - simpl. inversion Hxs as [| ? ? Hx Hrest]; subst.
    rewrite Z.mul_add_distr_l.
    assert (Hmd : tas * ((R * x) / tas) <= R * x).
    { apply Z.mul_div_le. exact Htas. }
    specialize (IH R tas Htas Hrest HR).
    lia.
Qed.

Lemma reward_conservation_aggregate :
  forall (R : Z) (d : list (address * Z)),
    0 <= R ->
    Forall (fun aw => 0 <= snd aw) d ->
    sum_reward_shares R d (total_active_stake d) <= R.
Proof.
  intros R d HR Hd.
  (* Re-shape the [Forall (fun aw => 0 <= snd aw)] hypothesis into the
     [Forall (fun '(_, w) => 0 <= w)] form that [total_active_stake_nonneg]
     expects. *)
  assert (Hd_pat : Forall (fun '(_, w) => 0 <= w) d).
  { eapply Forall_impl; [|exact Hd]. intros [a bp] Hbp; simpl in *; exact Hbp. }
  assert (Hbp_nn : Forall (fun x => 0 <= x) (map snd d)).
  { rewrite Forall_map.
    eapply Forall_impl; [|exact Hd]. intros [a bp] Hbp; simpl; exact Hbp. }
  set (tas := total_active_stake d).
  assert (Htas_nn : 0 <= tas)
    by (unfold tas; apply total_active_stake_nonneg; exact Hd_pat).
  destruct (Z.eq_dec tas 0) as [Htas0 | Htas_nz].
  - (* tas = 0: each reward_share returns 0 *)
    assert (Hzero : forall xs, sum_reward_shares R xs 0 = 0).
    { clear. induction xs as [|[a bp] rest IH']; simpl; [reflexivity|].
      unfold reward_share. simpl. rewrite IH'. lia. }
    rewrite Htas0. rewrite Hzero. exact HR.
  - (* tas > 0 *)
    assert (Htas_pos : 0 < tas) by lia.
    (* Rewrite [sum_reward_shares] as a fold over [(R * x) / tas]. *)
    assert (Hsum_eq : forall xs,
      sum_reward_shares R xs tas =
      fold_right Z.add 0 (map (fun x => (R * x) / tas) (map snd xs))).
    { clear -Htas_nz. induction xs as [|[a bp] rest IH']; simpl; [reflexivity|].
      unfold reward_share.
      replace (Z.eqb tas 0) with false
        by (symmetry; apply Z.eqb_neq; exact Htas_nz).
      f_equal. exact IH'. }
    rewrite Hsum_eq.
    assert (Hsum_xs_eq : fold_right Z.add 0 (map snd d) = tas).
    { unfold tas. rewrite total_active_stake_eq_sum_weights. reflexivity. }
    pose proof (sum_times_tas_le_R_times_sum (map snd d) R tas
                  Htas_pos Hbp_nn HR) as Hbound.
    rewrite Hsum_xs_eq in Hbound.
    nia.
Qed.

(** GP #15 — Reward conservation across the network (StakingSpec.tex,
    prop:reward-conservation network-level form).  Direct corollary of
    [reward_conservation_aggregate] applied to a network's
    [stake_distribution].  Non-negativity of the per-entry weights
    follows from [net_sel_lookup_nonneg] under a well-formed
    [net_selection]. *)
Lemma reward_conservation_network :
  forall (R : Z) (n : network_state) (cycle min_frz min_stk : Z),
    0 <= R ->
    net_selection_wf (net_selection n) ->
    sum_reward_shares R
      (stake_distribution n cycle min_frz min_stk)
      (total_active_stake (stake_distribution n cycle min_frz min_stk))
    <= R.
Proof.
  intros R n cycle min_frz min_stk HR Hsel.
  apply reward_conservation_aggregate; [exact HR|].
  unfold stake_distribution.
  induction (bakers n) as [|[a sigma] rest IH]; simpl; [constructor|].
  destruct (eligible_baker sigma min_frz min_stk); [|exact IH].
  constructor; [|exact IH].
  simpl. unfold snap_baker_weight.
  destruct (net_sel_lookup_nonneg a cycle n Hsel) as [Hfst Hsnd].
  unfold net_sel_lookup in *. lia.
Qed.

(** baking_rights_sample, when it returns Some address, returns one of the
    addresses in the distribution. *)
Lemma baking_rights_sample_in_distribution :
  forall d r a,
    baking_rights_sample d r = Some a ->
    In a (map fst d).
Proof.
  intros d r a Hsample.
  unfold baking_rights_sample in Hsample.
  generalize 0 as acc.
  intros acc.
  unfold cumulative_cdf in Hsample.
  (* induct over d *)
  revert r a Hsample.
  generalize 0 as acc'.
  induction d as [|[b w] rest IH]; intros acc' r a Hsample; simpl in Hsample.
  - discriminate.
  - destruct (Z.ltb r (acc' + w)) eqn:E.
    + inversion Hsample; subst. simpl. left; reflexivity.
    + simpl. right.
      eapply IH; eauto.
Qed.

(** A baker that fails eligibility is never in the stake distribution
    (and thus never sampled), regardless of the rights cycle.  The
    eligibility filter is on LIVE baker state and is independent of
    [cycle] / [net_selection]; F-30's snap-source change preserves
    this lemma's shape — just adds the cycle parameter for symmetry. *)
Lemma ineligible_not_in_distribution :
  forall n cycle min_frz min_stk a sigma,
    In (a, sigma) (bakers n) ->
    eligible_baker sigma min_frz min_stk = false ->
    NoDup (map fst (bakers n)) ->
    ~ In a (map fst (stake_distribution n cycle min_frz min_stk)).
Proof.
  intros n cycle min_frz min_stk a sigma Hin Helig Hnd. unfold stake_distribution.
  revert Hin Hnd.
  induction (bakers n) as [|[b s'] rest IH]; intros Hin Hnd; simpl in *.
  - contradiction.
  - inversion Hnd; subst.
    destruct Hin as [Heq | Hin].
    + inversion Heq; subst.
      rewrite Helig. simpl.
      (* a is not in stake_distribution rest because rest doesn't contain a as a key
         (NoDup of map fst (a :: rest) ⇒ a ∉ map fst rest, and stake_distribution
         keys ⊆ rest keys). *)
      intros Hcontra.
      apply H1.
      (* show: In a (map fst rest) *)
      clear -Hcontra.
      induction rest as [|[c sc] rest' IHr]; simpl in *.
      * exact Hcontra.
      * destruct (eligible_baker sc min_frz min_stk) eqn:E.
        -- simpl in Hcontra. destruct Hcontra as [Heq | Hcontra].
           ++ left; exact Heq.
           ++ right; apply IHr; exact Hcontra.
        -- right. apply IHr; exact Hcontra.
    + destruct (eligible_baker s' min_frz min_stk) eqn:E.
      * simpl. intros [Heq | Hcontra].
        -- subst.
           (* a is in rest's keys, but b is not in rest's keys (NoDup), so
              a ≠ b … but Heq says a = b — contradicts. *)
           apply H1.
           apply (in_map fst) in Hin. simpl in Hin. exact Hin.
        -- eapply IH; eauto.
      * eapply IH; eauto.
Qed.

(** A baker with [stk_forbidden = true] is never in the stake
    distribution at any rights cycle.  Direct corollary of
    [forbidden_baker_not_eligible] composed with
    [ineligible_not_in_distribution].  Closes Finding F-17 at the
    safety-property level: any spec-derived bound of the form
    "delegate X cannot bake at cycle N" is now sound when X is
    forbidden in proto.  Post-F-30 (2026-05-08): cycle parameter
    threaded through. *)
Lemma forbidden_baker_not_in_distribution :
  forall n cycle min_frz min_stk a sigma,
    In (a, sigma) (bakers n) ->
    sigma.(stk_forbidden) = true ->
    NoDup (map fst (bakers n)) ->
    ~ In a (map fst (stake_distribution n cycle min_frz min_stk)).
Proof.
  intros n cycle min_frz min_stk a sigma Hin Hfbdn Hnd.
  apply (ineligible_not_in_distribution n cycle min_frz min_stk a sigma Hin); auto.
  apply forbidden_baker_not_eligible. exact Hfbdn.
Qed.
