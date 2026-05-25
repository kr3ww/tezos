(** ConsensusStakingModel — Layer 2: Executable model with concrete proofs.

    Imports Layer 1 spec and discharges every [do_*_model_wf] property
    at Qed using the stronger [model_wf] hypothesis, which in turn rests on:
    - [param_wf]  : protocol parameter bounds
    - [payout_ok] : per-request payout-vs-bucket accounting invariant

    Key design note: after [Section ConsensusStaking] closes in the Spec,
    functions like [allowed_ext] take the section variables as EXPLICIT
    arguments.  Within this section we use [Local Notation] to bind those
    parameters to the model's own [Variable] declarations.  Notations are
    transparent to tactics ([unfold], [rewrite], [simpl]) and vanish when
    the section closes — lemma types are exported with the fully-applied
    [@ConsensusStakingSpec.f G K …] forms. *)

From Stdlib Require Import ZArith List Bool Lia.
Import ListNotations.
Open Scope Z_scope.
Open Scope bool_scope.

Require Import StakingSpec.StakingTypes.
Require Import StakingSpec.Shares.
Require Import StakingSpec.ConsensusStakingSpec.

Section ConsensusStakingModel.

Variable D R Sp RightsDelay TolerableInactivity : Z.
Variable G L W : Z.
Variable K E : Z.
Variable P p_db N : Z.

(** Re-declare derived constants so they are usable by name in this section. *)
Let K_eff  : Z := Z.min (G * 1000000) K.
Let T_thrs : Z := N / 3.

(* =========================================================================
   Transparent abbreviations: spec functions with model Section vars
   pre-applied.  Tactics see the underlying @spec.f G K ... form directly.
   ========================================================================= *)

Local Notation allowed_ext     := (@ConsensusStakingSpec.allowed_ext G K).
Local Notation do_apply_limits := (@ConsensusStakingSpec.do_apply_limits G L W K).
(* Stage B (2026-05-01): do_reward_split now takes the resolved [snap : Z*Z]
   directly — the cycle/RightsDelay-based cmap_pair_get lookup has moved to
   the network-level wrapper [NetworkStakingSpec.do_reward_net].  Section
   abstractions over RightsDelay drop from do_reward_split / apply_reward /
   do_reward.  L and W also drop from tick_baker_cycle_end (the dropped
   snap_pair := do_apply_limits s2 was the only L/W reference inside the
   per-baker body; the network-level fan-out now computes do_apply_limits
   itself). *)
Local Notation do_reward_split := (@ConsensusStakingSpec.do_reward_split G K E).
(* Phase 6.6.7 (2026-05-01): apply_reward / do_reward now reference W
   for the [to_spendable / W] credit; section abstraction order is
   G W K E (declaration order). *)
(* Option B (2026-05-04): apply_reward / do_reward / tick_baker_cycle_end
   bodies no longer reference W (raw to_spendable credit, no W-divide).
   Section abstraction drops W; notations adjust to (@... G K E). *)
Local Notation apply_reward    := (@ConsensusStakingSpec.apply_reward G K E).
Local Notation do_reward       := (@ConsensusStakingSpec.do_reward G K E).
Local Notation do_stake        := (@ConsensusStakingSpec.do_stake K).
Local Notation do_request_unstake := (@ConsensusStakingSpec.do_request_unstake).
(* Phase 6.6.7 (2026-05-01): tick_baker_cycle_end calls apply_reward which
   now references W; abstraction order is RightsDelay TolerableInactivity G W K E. *)
Local Notation tick_baker_cycle_end := (@ConsensusStakingSpec.tick_baker_cycle_end RightsDelay TolerableInactivity G K E).
Local Notation do_denounce     := (@ConsensusStakingSpec.do_denounce R P p_db N).
Local Notation do_finalize     := (@ConsensusStakingSpec.do_finalize D R Sp).
Local Notation do_change_delegate := (@ConsensusStakingSpec.do_change_delegate).
Local Notation do_payout          := (@ConsensusStakingSpec.do_payout Sp).
Local Notation sum_deductions     := (@ConsensusStakingSpec.sum_deductions Sp).
Local Notation apply_one_pending  := (@ConsensusStakingSpec.apply_one_pending G K).

(* =========================================================================
   § Parameter well-formedness
   ========================================================================= *)

Definition param_wf : Prop :=
  1 <= D /\ 1 <= R /\ 1 <= Sp /\
  1 <= RightsDelay /\ RightsDelay <= D /\
  1 <= TolerableInactivity /\
  0 <= G /\ 0 <= L /\ 1 <= W /\
  0 <= K /\
  0 <= E /\ E <= 1000000000 /\
  0 <= p_db /\ p_db <= P /\ P <= 10000.

(* =========================================================================
   § Budget invariant
   ========================================================================= *)

Fixpoint queue_tez_for (c : Z) (q : list unstake_req) : Z :=
  match q with
  | []     => 0
  | r :: rest =>
      (if Z.eqb (ureq_cycle r) c then ureq_tez r else 0) +
      queue_tez_for c rest
  end.

(** Bucket accounting invariant: for each cycle c, the sum of all
    unstake-request amounts at cycle c does not exceed uf[c]. *)
Definition budget_ok (sigma : staking_state) : Prop :=
  forall c, queue_tez_for c (stk_queue sigma) <= cmap_get c (stk_unstaked_frz sigma).

(* =========================================================================
   § Strong (model) well-formedness
   ========================================================================= *)

(** Stage A+C (2026-04-30): [model_wf] takes [cycle : Z] explicitly (was
    derived from the now-removed [stk_cycle] field).  The
    [0 <= stk_cycle sigma] clause becomes [0 <= cycle]. *)
Definition model_wf (cycle : Z) (sigma : staking_state) : Prop :=
  wf_state cycle sigma /\ param_wf /\ budget_ok sigma /\
  0 <= cycle /\
  Forall (fun p => 0 <= snd p) (stk_slash_hist sigma) /\
  Forall (fun mp => 0 <= fst (snd mp)) (stk_pending sigma) /\
  Forall (fun p => snd p <= 10000) (stk_slash_hist sigma).

Lemma model_wf_impl_wf : forall cycle sigma,
  model_wf cycle sigma -> wf_state cycle sigma.
Proof. intros cycle sigma [H _]. exact H. Qed.

(** F-44 closure (lens-1 second-pass top-5, 2026-05-08): [model_wf]
    is invariant under [stk_last_activity] mutation since none of
    its conjuncts (wf_state, param_wf, budget_ok, cycle nonneg,
    slash_hist nonneg, pending nonneg, slash_hist ≤ 10000)
    references [stk_last_activity].  Lifts
    [ConsensusStakingSpec.wf_state_set_last_activity] to model_wf. *)
Lemma model_wf_set_last_activity : forall cycle sigma c,
  model_wf cycle sigma ->
  model_wf cycle
    {| stk_staked_frozen := stk_staked_frozen sigma;
       stk_total_shares  := stk_total_shares sigma;
       stk_self_stake    := stk_self_stake sigma;
       stk_delegated     := stk_delegated sigma;
       stk_min_delegated_in_cycle := stk_min_delegated_in_cycle sigma;
       stk_snap_min := stk_snap_min sigma;
       stk_ledger        := stk_ledger sigma;
       stk_queue         := stk_queue sigma;
       stk_unstaked_frz  := stk_unstaked_frz sigma;
       stk_initial_frz   := stk_initial_frz sigma;
       stk_forbidden     := stk_forbidden sigma;
       stk_pending       := stk_pending sigma;
       stk_slash_hist    := stk_slash_hist sigma;
       stk_last_activity := c;
       stk_deactivated   := stk_deactivated sigma;
       stk_delegated_set := stk_delegated_set sigma;

       stk_already_denounced := stk_already_denounced sigma;    |}.
Proof.
  intros cycle sigma c Hm.
  unfold model_wf in *; simpl.
  destruct Hm as [Hwf [Hpwf [Hbgt [Hcyc [Hhist [Hpend Hhle]]]]]].
  refine (conj _ (conj Hpwf (conj Hbgt (conj Hcyc (conj Hhist (conj Hpend Hhle)))))).
  apply ConsensusStakingSpec.wf_state_set_last_activity. exact Hwf.
Qed.

(* =========================================================================
   § Arithmetic helpers
   ========================================================================= *)

Lemma ceil_div_nonneg : forall a b, 0 <= a -> 0 < b -> 0 <= ceil_div a b.
Proof.
  intros a b Ha Hb. unfold ceil_div.
  apply Z_div_nonneg_nonneg; lia.
Qed.

(** ceil_div a b <= q  ←  a <= q*b  (for 0 < b). *)
Lemma ceil_div_le : forall a b q, 0 < b -> a <= q * b -> ceil_div a b <= q.
Proof.
  intros a b q Hb Hle. unfold ceil_div.
  assert (H : (a + b - 1) / b < q + 1).
  { apply Z.div_lt_upper_bound. exact Hb. lia. }
  lia.
Qed.

(* =========================================================================
   § Bounds on K_eff and allowed_ext
   ========================================================================= *)

Lemma K_eff_nonneg : 0 <= G -> 0 <= K -> 0 <= K_eff.
Proof.
  intros HG HK. unfold K_eff.
  apply Z.min_glb. apply Z.mul_nonneg_nonneg; lia. exact HK.
Qed.

Lemma allowed_ext_nonneg : forall sigma,
  0 <= G -> 0 <= K ->
  0 <= stk_staked_frozen sigma ->
  0 <= stk_self_stake sigma ->
  0 <= allowed_ext sigma.
Proof.
  intros sigma HG HK Hsf HF.
  unfold allowed_ext.
  apply Z.min_glb. exact Hsf.
  apply Z_div_nonneg_nonneg.
  - apply Z.mul_nonneg_nonneg. exact HF.
    apply Z.min_glb. apply Z.mul_nonneg_nonneg; lia. exact HK.
  - lia.
Qed.

Lemma allowed_ext_le_sf : forall sigma,
  allowed_ext sigma <= stk_staked_frozen sigma.
Proof.
  intros sigma. unfold allowed_ext. apply Z.le_min_l.
Qed.

(* =========================================================================
   § Flatten do_apply_limits
   ========================================================================= *)

Lemma do_apply_limits_eq : forall sigma,
  do_apply_limits sigma =
    (stk_self_stake sigma + allowed_ext sigma,
     Z.min (stk_delegated sigma +
              (stk_staked_frozen sigma - allowed_ext sigma))
           (stk_self_stake sigma * L) / W).
Proof.
  intros sigma. unfold do_apply_limits, allowed_ext. reflexivity.
Qed.

Lemma do_apply_limits_snd_nonneg : forall cycle sigma,
  0 <= G -> 0 <= K -> 0 <= L -> 1 <= W ->
  wf_state cycle sigma ->
  0 <= snd (do_apply_limits sigma).
Proof.
  intros cycle sigma HG HK HL HW [HC1 [_ [HC3 [_ [_ [_ [_ [_ [_ [HC11 _]]]]]]]]]].
  rewrite do_apply_limits_eq. simpl.
  apply Z_div_nonneg_nonneg. 2: lia.
  apply Z.min_glb.
  - assert (HAle : allowed_ext sigma <= stk_staked_frozen sigma)
      by apply allowed_ext_le_sf.
    lia.
  - apply Z.mul_nonneg_nonneg. exact HC3. exact HL.
Qed.

(** Phase 2v2 (2026-04-29): companion to [do_apply_limits_snd_nonneg].
    [do_apply_limits sigma] = [(stk_self_stake + allowed_ext, ...)] — both
    components non-negative under wf_state. *)
Lemma do_apply_limits_fst_nonneg : forall cycle sigma,
  0 <= G -> 0 <= K ->
  wf_state cycle sigma ->
  0 <= fst (do_apply_limits sigma).
Proof.
  intros cycle sigma HG HK [HC1 [_ [HC3 [_ [_ [_ [_ [_ [_ _]]]]]]]]].
  rewrite do_apply_limits_eq. simpl.
  pose proof (allowed_ext_le_sf sigma) as HAle.
  unfold allowed_ext, K_eff.
  assert (HAnn : 0 <= Z.min (stk_staked_frozen sigma)
                            (stk_self_stake sigma * Z.min (G * 1000000) K / 1000000)).
  { apply Z.min_glb. exact HC1.
    apply Z_div_nonneg_nonneg.
    - apply Z.mul_nonneg_nonneg. exact HC3.
      apply Z.min_glb. apply Z.mul_nonneg_nonneg; lia. exact HK.
    - lia. }
  lia.
Qed.

(* =========================================================================
   § cmap helpers
   ========================================================================= *)

Lemma cmap_get_nonneg : forall c m,
  Forall (fun p => 0 <= snd p) m ->
  0 <= cmap_get c m.
Proof.
  intros c m H.
  induction m as [| [k v] rest IH].
  - simpl. lia.
  - inversion H as [| ? ? Hv Hrest]. simpl in Hv.
    simpl. destruct (Z.eqb k c). exact Hv. apply IH. exact Hrest.
Qed.

Lemma cmap_get_set_same : forall c v m,
  cmap_get c (cmap_set c v m) = v.
Proof.
  intros c v m.
  induction m as [| [k w] rest IH].
  - simpl. rewrite Z.eqb_refl. reflexivity.
  - simpl. destruct (Z.eqb k c) eqn:Hkc.
    + apply Z.eqb_eq in Hkc. subst k. simpl. rewrite Z.eqb_refl. reflexivity.
    + simpl. rewrite Hkc. exact IH.
Qed.

Lemma cmap_get_set_diff : forall c c' v m,
  c <> c' ->
  cmap_get c' (cmap_set c v m) = cmap_get c' m.
Proof.
  intros c c' v m Hne.
  assert (Hcc' : Z.eqb c c' = false) by (apply Z.eqb_neq; exact Hne).
  induction m as [| [k w] rest IH].
  - simpl. rewrite Hcc'. reflexivity.
  - simpl. destruct (Z.eqb k c) eqn:Hkc.
    + apply Z.eqb_eq in Hkc. subst k. simpl. rewrite Hcc'. reflexivity.
    + simpl. rewrite IH. reflexivity.
Qed.

Lemma Forall_cmap_set : forall c v m,
  0 <= v ->
  Forall (fun p => 0 <= snd p) m ->
  Forall (fun p => 0 <= snd p) (cmap_set c v m).
Proof.
  intros c v m Hv Hm.
  induction m as [| [k w] rest IH].
  - simpl. constructor. simpl. exact Hv. constructor.
  - inversion Hm as [| ? ? Hw Hrest]. simpl in Hw.
    simpl. destruct (Z.eqb k c).
    + constructor. simpl. exact Hv. exact Hrest.
    + constructor. simpl. exact Hw. apply IH. exact Hrest.
Qed.

Lemma Forall_cmap_set_le : forall c v m,
  v <= 10000 ->
  Forall (fun p => snd p <= 10000) m ->
  Forall (fun p => snd p <= 10000) (cmap_set c v m).
Proof.
  intros c v m Hv Hm.
  induction m as [| [k w] rest IH].
  - simpl. constructor. simpl. exact Hv. constructor.
  - inversion Hm as [| ? ? Hw Hrest]. simpl in Hw.
    simpl. destruct (Z.eqb k c).
    + constructor. simpl. exact Hv. exact Hrest.
    + constructor. simpl. exact Hw. apply IH. exact Hrest.
Qed.

(* =========================================================================
   § staker_map helpers
   ========================================================================= *)

Lemma staker_sum_nonneg_forall : forall m,
  Forall (fun p => 0 <= snd p) m ->
  0 <= staker_sum m.
Proof.
  intros m H.
  induction m as [| [k v] rest IH].
  - cbn [staker_sum]. change Z.zero with 0. lia.
  - inversion H as [| ? ? Hv Hrest]. simpl in Hv.
    cbn [staker_sum]. change Z.add with Z.add.
    assert (0 <= staker_sum rest) by (apply IH; exact Hrest). lia.
Qed.

Lemma staker_lookup_le_sum : forall a m,
  Forall (fun p => 0 <= snd p) m ->
  staker_lookup a m <= staker_sum m.
Proof.
  intros a m H.
  induction m as [| [k v] rest IH].
  - cbn [staker_lookup staker_sum]. change Z.zero with 0. lia.
  - inversion H as [| ? ? Hv Hrest]. simpl in Hv.
    cbn [staker_lookup staker_sum].
    destruct (address_eqb a k).
    + assert (0 <= staker_sum rest) by (apply staker_sum_nonneg_forall; exact Hrest). lia.
    + assert (staker_lookup a rest <= staker_sum rest) by (apply IH; exact Hrest). lia.
Qed.

(* =========================================================================
   § do_redeem helpers
   ========================================================================= *)

Lemma do_redeem_nonneg : forall u sf ts,
  0 <= u -> 0 <= sf -> 0 <= ts ->
  0 <= do_redeem u sf ts.
Proof.
  intros u sf ts Hu Hsf Hts.
  unfold do_redeem.
  destruct (Z.eqb ts 0). lia.
  apply Z_div_nonneg_nonneg. apply Z.mul_nonneg_nonneg; assumption. lia.
Qed.

Lemma do_redeem_le_sf : forall u sf ts,
  0 <= u -> u <= ts -> 0 <= sf ->
  do_redeem u sf ts <= sf.
Proof.
  intros u sf ts Hu Huts Hsf.
  unfold do_redeem.
  destruct (Z.eqb ts 0) eqn:Hts. { apply Z.eqb_eq in Hts. lia. }
  apply Z.eqb_neq in Hts.
  apply Z.div_le_upper_bound. lia.
  apply Z.mul_le_mono_nonneg_r; assumption.
Qed.

(** shares_of_tez returns a non-negative count when inputs are non-negative. *)
Lemma shares_of_tez_nonneg : forall tau sf ts,
  0 <= tau -> 0 < sf -> 0 < ts ->
  0 <= shares_of_tez tau sf ts.
Proof.
  intros tau sf ts Htau Hsf Hts.
  unfold shares_of_tez.
  set (u0 := Z.min (ceil_div (tau * ts) sf) ts).
  assert (Hu0 : 0 <= u0).
  { unfold u0. apply Z.min_glb.
    apply ceil_div_nonneg. apply Z.mul_nonneg_nonneg; lia. lia.
    lia. }
  destruct (Z.ltb tau (do_redeem u0 sf ts)) eqn:Hlt. 2: lia.
  apply Z.ltb_lt in Hlt.
  assert (Hdr : 0 < do_redeem u0 sf ts) by lia.
  assert (Hts0 : Z.eqb ts 0 = false) by (apply Z.eqb_neq; lia).
  unfold do_redeem in Hdr. rewrite Hts0 in Hdr.
  destruct (Z.eq_dec u0 0) as [Hz | Hnz].
  - assert (Hzero : (u0 * sf) / ts = 0).
    { rewrite Hz. rewrite Z.mul_0_l. apply Z.div_0_l. lia. }
    lia.
  - lia.
Qed.

(* =========================================================================
   § do_payout helpers
   ========================================================================= *)

Lemma sum_deductions_nonneg : forall t c h,
  0 <= t ->
  Forall (fun p => 0 <= snd p) h ->
  0 <= sum_deductions t c h.
Proof.
  intros t c h Ht Hh.
  induction h as [| [m e] rest IH].
  - simpl. lia.
  - inversion Hh as [| ? ? He Hrest]. simpl in He.
    simpl.
    destruct ((c - 1 <=? m) && (m <=? c + Sp)).
    + assert (0 <= ceil_div (t * e) 10000).
      { apply ceil_div_nonneg. apply Z.mul_nonneg_nonneg; assumption. lia. }
      assert (0 <= sum_deductions t c rest) by (apply IH; exact Hrest). lia.
    + assert (0 <= sum_deductions t c rest) by (apply IH; exact Hrest). lia.
Qed.

Lemma do_payout_nonneg : forall sigma t c,
  0 <= do_payout sigma t c.
Proof.
  intros sigma t c. unfold ConsensusStakingSpec.do_payout. apply Z.le_max_l.
Qed.

Lemma do_payout_le_tez : forall sigma t c,
  0 <= t ->
  Forall (fun p => 0 <= snd p) (stk_slash_hist sigma) ->
  do_payout sigma t c <= t.
Proof.
  intros sigma t c Ht Hhist.
  unfold ConsensusStakingSpec.do_payout.
  assert (Hsd : 0 <= sum_deductions t c (stk_slash_hist sigma))
    by (apply sum_deductions_nonneg; assumption).
  apply Z.max_lub; lia.
Qed.

(* =========================================================================
   § queue helpers
   ========================================================================= *)

Lemma queue_find_in : forall staker c q r,
  queue_find staker c q = Some r -> In r q.
Proof.
  intros staker c q r H.
  induction q as [| h rest IH].
  - simpl in H. discriminate.
  - simpl in H. destruct (address_eqb (ureq_staker h) staker && Z.eqb (ureq_cycle h) c).
    + injection H as <-. left. reflexivity.
    + right. apply IH. exact H.
Qed.

(** Removing the first (staker, c) entry decreases queue_tez_for c by ureq_tez r. *)
Lemma queue_tez_remove_same : forall staker c q r,
  queue_find staker c q = Some r ->
  queue_tez_for c (queue_remove_one staker c q) + ureq_tez r =
  queue_tez_for c q.
Proof.
  intros staker c q r Hf.
  induction q as [| h rest IH].
  - simpl in Hf. discriminate.
  - simpl in Hf.
    destruct (address_eqb (ureq_staker h) staker && Z.eqb (ureq_cycle h) c) eqn:Hcond.
    + injection Hf as <-.
      apply andb_prop in Hcond as [Hadr Hceq].
      cbn [queue_remove_one queue_tez_for].
      assert (Hcond2 : address_eqb (ureq_staker h) staker && Z.eqb (ureq_cycle h) c = true).
      { apply andb_true_intro; split; assumption. }
      rewrite Hcond2. rewrite Hceq. lia.
    + cbn [queue_remove_one]. rewrite Hcond.
      cbn [queue_tez_for].
      assert (IH' := IH Hf).
      destruct (Z.eqb (ureq_cycle h) c); lia.
Qed.

(** Removing a (staker, c) entry leaves queue_tez_for c' unchanged for c' ≠ c. *)
Lemma queue_tez_remove_diff : forall staker c c' q,
  c <> c' ->
  queue_tez_for c' (queue_remove_one staker c q) = queue_tez_for c' q.
Proof.
  intros staker c c' q Hne.
  assert (Hcc' : Z.eqb c c' = false) by (apply Z.eqb_neq; exact Hne).
  induction q as [| h rest IH].
  - simpl. reflexivity.
  - simpl.
    destruct (address_eqb (ureq_staker h) staker && Z.eqb (ureq_cycle h) c) eqn:Hcond.
    + apply andb_prop in Hcond as [_ Hceq].
      (* ureq_cycle h = c, so doesn't contribute to c' *)
      simpl.
      assert (Hne' : Z.eqb (ureq_cycle h) c' = false).
      { apply Z.eqb_neq. intro Heq.
        apply Z.eqb_eq in Hceq. rewrite Hceq in Heq. exact (Hne Heq). }
      rewrite Hne'. lia.
    + simpl. rewrite IH. reflexivity.
Qed.

Lemma queue_tez_for_nonneg : forall c q,
  Forall (fun r => 0 <= ureq_tez r) q ->
  0 <= queue_tez_for c q.
Proof.
  intros c q H.
  induction q as [| h rest IH].
  - simpl. lia.
  - inversion H as [|? ? Hh Hrest]. simpl.
    assert (0 <= queue_tez_for c rest) by (apply IH; exact Hrest).
    destruct (Z.eqb (ureq_cycle h) c); lia.
Qed.

Lemma Forall_queue_remove : forall (Q : unstake_req -> Prop) staker c q,
  Forall Q q -> Forall Q (queue_remove_one staker c q).
Proof.
  intros Q staker c q H.
  induction q as [| h rest IH].
  - simpl. constructor.
  - inversion H as [|? ? Hh Hrest]. simpl.
    destruct (address_eqb (ureq_staker h) staker && Z.eqb (ureq_cycle h) c).
    + exact Hrest.
    + constructor. exact Hh. apply IH. exact Hrest.
Qed.

(* =========================================================================
   § Flatten do_reward_split: explicit formula
   ========================================================================= *)

(** Both sides are definitionally equal; proved by [reflexivity].
    Stage B (2026-05-01): formula reflects snap-based [do_reward_split] —
    (frozen, wdel) come from the supplied [snap : Z*Z] directly; the
    cmap_pair_get cycle lookup is now the responsibility of the network-level
    wrapper. *)
Lemma do_reward_split_formula : forall snap sigma rho,
  do_reward_split snap sigma rho =
  (let '(frozen, wdel) := snap in
   let total := frozen + wdel in
   let tf    := if Z.eqb total 0 then 0
                else rho - rho * wdel / total in
   let F := stk_self_stake sigma in
   let A := allowed_ext sigma in
   if Z.eqb (F + A) 0 then (0, 0, 0)
   else
     let baker_inc    := ceil_div (tf * F) (F + A) in
     let stakers_part := tf - baker_inc in
     let edge_inc     := ceil_div (stakers_part * E) 1000000000 in
     (baker_inc, edge_inc, stakers_part - edge_inc)).
Proof.
  intros snap sigma rho. unfold do_reward_split. reflexivity.
Qed.

(* =========================================================================
   § Reward split: all components are >= 0

   Stage B (2026-05-01): non-negativity of (frozen, wdel) is now supplied by
   the caller as explicit [0 <= fst snap] and [0 <= snd snap] hypotheses,
   replacing the C12-via-[cmap_pair_get_nonneg] derivation that used the
   per-baker snap field.  Hypotheses HL, HW are kept for backwards
   compatibility — they're ignored.
   ========================================================================= *)

Lemma reward_split_nonneg : forall cycle snap sigma rho,
  0 <= fst snap -> 0 <= snd snap ->
  0 <= rho ->
  0 <= G -> 0 <= K -> 0 <= L -> 1 <= W ->
  0 <= E -> E <= 1000000000 ->
  wf_state cycle sigma ->
  let '(bi, ei, si) := do_reward_split snap sigma rho in
  0 <= bi /\ 0 <= ei /\ 0 <= si /\ bi + ei + si <= rho.
Proof.
  intros cycle snap sigma rho Hfr_in Hwdel_in Hrho HG HK HL HW HElo HEhi
         [HC1 [_ [HC3 [_ [_ [_ [_ [_ [_ [_ [HC11 _]]]]]]]]]]].
  unfold do_reward_split.
  destruct snap as [frozen wdel].
  simpl in Hfr_in, Hwdel_in.
  rename Hfr_in into Hfr. rename Hwdel_in into Hwdel.
  cbv zeta.
  set (F    := stk_self_stake sigma) in *.
  set (A    := allowed_ext sigma) in *.
  set (total := frozen + wdel) in *.
  set (tf   := if Z.eqb total 0 then 0 else rho - rho * wdel / total) in *.
  assert (HA : 0 <= A).
  { unfold A, ConsensusStakingSpec.allowed_ext.
    apply Z.min_glb. exact HC1.
    apply Z_div_nonneg_nonneg.
    - apply Z.mul_nonneg_nonneg. exact HC3.
      apply Z.min_glb. apply Z.mul_nonneg_nonneg; lia. exact HK.
    - lia. }
  assert (Htotal : 0 <= total) by (unfold total; lia).
  assert (Hwle : wdel <= total) by (unfold total; lia).
  assert (Htf : 0 <= tf).
  { unfold tf.
    destruct (Z.eqb total 0) eqn:Htot. { lia. }
    apply Z.eqb_neq in Htot.
    assert (Hdiv : rho * wdel / total <= rho).
    { apply Z.div_le_upper_bound. lia.
      rewrite (Z.mul_comm rho wdel). apply Z.mul_le_mono_nonneg_r; assumption. }
    lia. }
  assert (HtfBound : tf <= rho).
  { unfold tf.
    destruct (Z.eqb total 0) eqn:Htot. { exact Hrho. }
    assert (0 <= rho * wdel / total).
    { apply Z_div_nonneg_nonneg.
      apply Z.mul_nonneg_nonneg; assumption. lia. }
    lia. }
  (* Case: F + A = 0 → all outputs are 0. *)
  destruct (Z.eqb (F + A) 0) eqn:HFA.
  { simpl. repeat split; lia. }
  apply Z.eqb_neq in HFA.
  set (baker_inc    := ceil_div (tf * F) (F + A)) in *.
  set (stakers_part := tf - baker_inc) in *.
  set (edge_inc     := ceil_div (stakers_part * E) 1000000000) in *.
  assert (Hbi : 0 <= baker_inc).
  { unfold baker_inc.
    apply ceil_div_nonneg; [apply Z.mul_nonneg_nonneg; lia | lia]. }
  assert (HbiTf : baker_inc <= tf).
  { unfold baker_inc.
    apply ceil_div_le; [lia|]. nia. }
  assert (Hsp : 0 <= stakers_part) by (unfold stakers_part; lia).
  assert (Hei : 0 <= edge_inc).
  { unfold edge_inc. apply ceil_div_nonneg. apply Z.mul_nonneg_nonneg; assumption. lia. }
  assert (HeiSp : edge_inc <= stakers_part).
  { unfold edge_inc.
    apply ceil_div_le. lia.
    apply Z.mul_le_mono_nonneg_l; assumption. }
  simpl. repeat split.
  - exact Hbi.
  - exact Hei.
  - unfold stakers_part in *. lia.
  - unfold stakers_part in *. lia.
Qed.

(* =========================================================================
   § apply_reward helper lemmas
   Proof rule: always isolate "transition preserves wf_state" and
   "transition preserves budget_ok" as standalone lemmas before proving the
   combined model_wf corollary.  This separates record-literal reduction
   (an engineering problem) from the invariant arithmetic (the real content)
   and avoids fighting [model_wf]'s wrapper at the same time.
   ========================================================================= *)

(** apply_reward adds non-negative increments to three fields and leaves
    all others unchanged, so wf_state is preserved.

    Stage B (2026-05-01): takes [snap : Z*Z] explicitly along with the
    pre-resolved nonneg hypotheses; cycle no longer threads through the
    apply_reward call. *)
Lemma apply_reward_wf : forall cycle snap sigma rho,
  0 <= fst snap -> 0 <= snd snap ->
  0 <= rho ->
  param_wf ->
  wf_state cycle sigma ->
  wf_state cycle (apply_reward snap sigma rho).
Proof.
  intros cycle snap sigma rho Hfr Hwdel Hrho Hpw Hwf.
  destruct Hpw as [_ [_ [_ [_ [_ [_ [HG [HL [HW [HK [HElo [HEhi _]]]]]]]]]]]].
  pose proof (reward_split_nonneg cycle snap sigma rho Hfr Hwdel Hrho HG HK HL HW HElo HEhi Hwf) as Hn.
  unfold wf_state in Hwf.
  destruct Hwf as [HC1 [HC2 [HC3 [HC5 [HC6 [HC7 [HC8 [HC9 [HC10 [HC11 [HC12 HC13]]]]]]]]]]].
  unfold wf_state, ConsensusStakingSpec.apply_reward.
  destruct (do_reward_split snap sigma rho) as [[bi ei] si].
  cbv iota in Hn.
  destruct Hn as [Hbi Hn]. destruct Hn as [Hei Hn]. destruct Hn as [Hsi Hsum].
  (* Option B (2026-05-04): raw [to_spendable] is added to [stk_delegated];
     non-negativity follows from [bi + ei + si <= rho]. *)
  assert (Hto_raw : 0 <= rho - (bi + ei + si)) by lia.
  simpl.
  repeat split; try lia; assumption.
Qed.

Lemma apply_reward_budget_ok : forall snap sigma rho,
  budget_ok sigma ->
  budget_ok (apply_reward snap sigma rho).
Proof.
  intros snap sigma rho H.
  unfold ConsensusStakingSpec.apply_reward.
  destruct (do_reward_split snap sigma rho) as [[bi ei] si].
  exact H.
Qed.

(* =========================================================================
   § P1/T3: do_reward preserves model_wf
   ========================================================================= *)

Lemma do_reward_model_wf : forall cycle snap rho sigma sigma',
  0 <= fst snap -> 0 <= snd snap ->
  model_wf cycle sigma ->
  do_reward snap rho sigma = Some sigma' ->
  model_wf cycle sigma'.
Proof.
  intros cycle snap rho sigma sigma' Hfr Hwdel Hm Hstep.
  unfold do_reward in Hstep.
  destruct (Z.ltb rho 0) eqn:Hrho.
  - cbv iota in Hstep. discriminate.
  - cbv iota in Hstep.
    apply ltb_false_nonneg in Hrho.
    assert (Heq : sigma' = apply_reward snap sigma rho) by congruence.
    subst sigma'.
    destruct Hm as [Hwf [Hpwf [Hbgt [Hcyc [Hhist Hpend]]]]].
    unfold model_wf.
    refine (conj (apply_reward_wf cycle snap sigma rho Hfr Hwdel Hrho Hpwf Hwf)
            (conj Hpwf
             (conj (apply_reward_budget_ok snap sigma rho Hbgt)
              (conj Hcyc (conj _ _))))).
    { (* slash_hist unchanged *)
      unfold ConsensusStakingSpec.apply_reward.
      destruct (do_reward_split snap sigma rho) as [[bi ei] si]. simpl.
      exact Hhist. }
    { (* pending unchanged *)
      unfold ConsensusStakingSpec.apply_reward.
      destruct (do_reward_split snap sigma rho) as [[bi ei] si]. simpl.
      exact Hpend. }
Qed.

(* =========================================================================
   § Initial state satisfies model_wf
   ========================================================================= *)

Lemma initial_budget_ok : budget_ok initial_staking_state.
Proof.
  unfold budget_ok, initial_staking_state. simpl.
  intros c. reflexivity.
Qed.

Lemma initial_model_wf : forall cycle,
  0 <= cycle -> param_wf -> model_wf cycle initial_staking_state.
Proof.
  intros cycle Hcyc Hpw. unfold model_wf.
  exact (conj (initial_state_wf cycle Hcyc)
         (conj Hpw
          (conj initial_budget_ok
           (conj Hcyc
            (conj (Forall_nil _)
             (conj (Forall_nil _)
              (Forall_nil _))))))).
Qed.

(* =========================================================================
   § P1 for T1: do_stake preserves model_wf
   ========================================================================= *)

(** do_stake only modifies stk_self_stake (Case 1: self-stake) or
    stk_staked_frozen / stk_total_shares / stk_ledger (Case 2: external).
    Neither case touches stk_queue, stk_unstaked_frz, stk_slash_hist,
    stk_pending, or stk_cycle, so budget_ok, hist_nn, hist_le, pending_nn,
    and the cycle bound are all trivially preserved. *)
Lemma do_stake_model_wf : forall cycle del cal delta sigma sigma',
  model_wf cycle sigma ->
  do_stake del cal delta sigma = Some sigma' ->
  model_wf cycle sigma'.
Proof.
  intros cycle del cal delta sigma sigma' Hm Hstep.
  destruct Hm as [Hwf [Hpw [Hbud [Hcyc [Hhist_nn [Hpend_nn Hhist_le]]]]]].
  destruct Hwf as [HC1 [HC2 [HC3 [HC5 [HC6 [HC7 [HC8 [HC9 [HC10 [HC11 [HC12 HC13]]]]]]]]]]].
  unfold do_stake in Hstep.
  destruct (Z.ltb delta 0) eqn:Hd. { discriminate. }
  apply ltb_false_nonneg in Hd.
  destruct (stk_forbidden sigma) eqn:Hfbdn. { discriminate. }
  (* Finding 7f (2026-05-05): do_stake no longer updates stk_min — that's
     now apply_reward's end-of-block job.  C11 discharged via Z.le_max_l;
     C12 / C13 pass through unchanged. *)
  assert (Hnew_nn : 0 <= Z.max 0 (stk_delegated sigma - delta))
    by apply Z.le_max_l.
  destruct (address_eqb cal del).
  - (* Case 1: self-stake — stk_self_stake increases; stk_delegated
       decreases by delta (clamped). *)
    injection Hstep as <-.
    unfold model_wf; simpl.
    refine (conj _ (conj Hpw (conj Hbud (conj Hcyc (conj Hhist_nn (conj Hpend_nn Hhist_le)))))).
    unfold wf_state; simpl.
    exact (conj HC1 (conj HC2 (conj (Z.add_nonneg_nonneg _ _ HC3 Hd)
           (conj HC5 (conj HC6 (conj HC7 (conj HC8 (conj HC9
           (conj HC10 (conj Hnew_nn (conj HC12 HC13))))))))))).
  - (* Case 2: external staker. *)
    destruct (Z.eqb K 0). { discriminate. }
    destruct (negb (list_contains cal (stk_delegated_set sigma))). { discriminate. }
    destruct (Z.eqb (stk_staked_frozen sigma) 0 && Z.ltb 0 (stk_total_shares sigma)). { discriminate. }
    injection Hstep as <-.
    set (sf  := stk_staked_frozen sigma).
    set (ts  := stk_total_shares sigma).
    set (p   := do_mint delta sf ts).
    set (bal := staker_lookup cal (stk_ledger sigma)).
    assert (Hp : 0 <= p).
    { unfold p, do_mint.
      destruct (Z.eqb ts 0).
      - exact Hd.
      - apply Z_div_nonneg_nonneg;
          [apply Z.mul_nonneg_nonneg; [exact Hd | exact HC2] | lia]. }
    assert (Hbal : 0 <= bal)
      by (apply staker_lookup_nonneg_forall; exact HC5).
    unfold model_wf; simpl.
    refine (conj _ (conj Hpw (conj Hbud (conj Hcyc (conj Hhist_nn (conj Hpend_nn Hhist_le)))))).
    unfold wf_state; simpl.
    refine (conj (Z.add_nonneg_nonneg _ _ HC1 Hd)
           (conj (Z.add_nonneg_nonneg _ _ HC2 Hp)
           (conj HC3
           (conj (Forall_staker_update _ _ _ _ (Z.add_nonneg_nonneg _ _ Hbal Hp) HC5)
           (conj _ (conj HC7 (conj HC8 (conj HC9 (conj HC10 (conj Hnew_nn (conj HC12 HC13))))))))))).
    rewrite staker_sum_update_eq. unfold bal. lia.
Qed.

(* =========================================================================
   § P1 for T2, T4–T7: stubs (proofs pending budget/slash invariants)
   ========================================================================= *)

Lemma do_request_unstake_model_wf : forall cycle del cal tau sigma sigma',
  model_wf cycle sigma ->
  do_request_unstake del cal tau cycle sigma = Some sigma' ->
  model_wf cycle sigma'.
Proof.
  intros cycle del cal tau sigma sigma' Hm Hstep.
  destruct Hm as [Hwf [Hpwf [Hbgt [Hcyc [Hhist Hpend]]]]].
  destruct Hwf as [HC1 [HC2 [HC3 [HC5 [HC6 [HC7 [HC8 [HC9 [HC10 [HC11 [HC12 HC13]]]]]]]]]]].
  unfold do_request_unstake in Hstep. cbv zeta in Hstep.
  destruct (Z.ltb tau 0) eqn:Htau. { discriminate. }
  pose proof Htau as Htau_bool.
  apply ltb_false_nonneg in Htau.
  set (c   := cycle).
  set (sf  := stk_staked_frozen sigma).
  set (ts  := stk_total_shares sigma).
  set (bal := staker_lookup cal (stk_ledger sigma)).
  assert (Hbal : 0 <= bal)   by (apply staker_lookup_nonneg_forall; exact HC5).
  assert (Hblts : bal <= ts).
  { apply (Z.le_trans _ (staker_sum (stk_ledger sigma))).
    - unfold bal. apply staker_lookup_le_sum. exact HC5.
    - apply Z.eq_le_incl. exact HC6. }
  assert (Hold_uf_nn : 0 <= cmap_get c (stk_unstaked_frz sigma))
    by (apply cmap_get_nonneg; exact HC7).
  destruct (address_eqb cal del) eqn:Hcaldel.
  - (* Case 1: delegate self-stake *)
    destruct (Z.ltb (stk_self_stake sigma) tau) eqn:Hself. { discriminate. }
    apply ltb_false_le in Hself.
    injection Hstep as <-.
    fold c sf ts bal.
    unfold model_wf.
    refine (conj _ (conj Hpwf (conj _ (conj Hcyc (conj Hhist Hpend))))).
    + unfold wf_state; simpl. fold c sf ts bal.
      refine (conj HC1 (conj HC2 (conj _ (conj HC5 (conj HC6 (conj _ (conj _ (conj HC9 (conj HC10 (conj _ (conj HC12 HC13))))))))))).
      * lia.
      * apply Forall_cmap_set. lia. exact HC7.
      * constructor. { repeat split. exact Htau. exact Hcyc. apply Z.le_refl. } exact HC8.
      * (* C11 (F-39 closure): 0 <= stk_delegated sigma + tau *) lia.
    + (* budget_ok: new request adds tau to both queue[c] and uf[c] *)
      unfold budget_ok; simpl; fold c; intros c';
      destruct (Z.eq_dec c c') as [Heqcc'|Hne].
      * (* c = c' *)
        subst c'.
        rewrite cmap_get_set_same; simpl; rewrite Z.eqb_refl; cbv iota.
        specialize (Hbgt c); lia.
      * (* c <> c' *)
        rewrite cmap_get_set_diff; [|exact Hne]; simpl;
        replace (Z.eqb c c') with false by (symmetry; apply Z.eqb_neq; exact Hne);
        cbv iota; exact (Hbgt c').
  - (* Case 2: external staker *)
    (* Reduce all stacked if-false redexes, then refold set-vars that destruct unfolded *)
    cbv iota in Hstep.
    fold sf in Hstep. fold ts in Hstep. fold bal in Hstep. fold c in Hstep.
    case_eq (Z.eqb sf 0); intro Hsf0.
    + (* Sub-case A: sf = 0, burn shares, ureq_tez = 0 *)
      rewrite Hsf0 in Hstep. cbv iota in Hstep. injection Hstep as <-.
      unfold model_wf.
      refine (conj _ (conj Hpwf (conj _ (conj Hcyc (conj Hhist Hpend))))).
      * unfold wf_state; simpl. fold c sf ts bal.
        refine (conj HC1 (conj _ (conj HC3 (conj _ (conj _ (conj HC7 (conj _ (conj HC9 (conj HC10 (conj HC11 (conj HC12 HC13))))))))))).
        { lia. }
        { apply Forall_staker_update. lia. exact HC5. }
        { rewrite staker_sum_update_eq. unfold bal. lia. }
        { constructor. { simpl. repeat split. lia. exact Hcyc. lia. } exact HC8. }
      * (* budget_ok: ureq_tez=0, stk_unstaked_frz unchanged — trivially preserved *)
        unfold budget_ok; simpl; fold c; intros c'.
        generalize (Hbgt c'); destruct (Z.eqb c c'); simpl; lia.
    + (* sf ≠ 0 *)
      pose proof Hsf0 as Hsf0_eq.
      apply Z.eqb_neq in Hsf0.
      assert (Hsf_pos : 0 < sf) by lia.
      assert (Hmt_nn : 0 <= do_redeem bal sf ts) by (apply do_redeem_nonneg; lia).
      assert (Hmt_le : do_redeem bal sf ts <= sf) by (apply do_redeem_le_sf; lia).
      (* Reduce the sf=0 guard, then use destruct (which substitutes into Hstep) for leb *)
      rewrite Hsf0_eq in Hstep. cbv iota in Hstep.
      destruct (Z.leb (do_redeem bal sf ts) tau) eqn:Hfull.
      * (* Sub-case B: full unstake — do_redeem bal sf ts <= tau *)
        cbv iota in Hstep. injection Hstep as <-.
        set (max_tez := do_redeem bal sf ts).
        apply Z.leb_le in Hfull.
        unfold model_wf.
        refine (conj _ (conj Hpwf (conj _ (conj Hcyc (conj Hhist Hpend))))).
        { unfold wf_state; simpl. fold c sf ts bal max_tez.
          refine (conj _ (conj _ (conj HC3 (conj _ (conj _ (conj _ (conj _ (conj HC9 (conj HC10 (conj _ (conj HC12 HC13))))))))))).
          - lia.
          - lia.
          - apply Forall_staker_update. lia. exact HC5.
          - rewrite staker_sum_update_eq. unfold bal. lia.
          - apply Forall_cmap_set. lia. exact HC7.
          - constructor. { simpl. repeat split. exact Hmt_nn. exact Hcyc. lia. } exact HC8.
          - (* C11 (F-39 closure): 0 <= stk_delegated sigma + max_tez *) lia. }
        { (* budget_ok: adds max_tez to queue and to uf[c] *)
          unfold budget_ok; simpl; fold c; intros c'.
          destruct (Z.eq_dec c c') as [Heqcc'|Hne].
          - subst c'.
            rewrite cmap_get_set_same; simpl; rewrite Z.eqb_refl; cbv iota.
            specialize (Hbgt c); lia.
          - rewrite cmap_get_set_diff; [|exact Hne]; simpl;
            replace (Z.eqb c c') with false by (symmetry; apply Z.eqb_neq; exact Hne);
            cbv iota; exact (Hbgt c'). }
      * (* Sub-case C: partial unstake — do_redeem bal sf ts > tau *)
        cbv iota in Hstep. injection Hstep as <-.
        apply Z.leb_nle in Hfull.
        assert (Hts_pos : 0 < ts).
        { assert (Hmt_pos : 0 < do_redeem bal sf ts) by lia.
          unfold do_redeem in Hmt_pos.
          destruct (Z.eqb ts 0) eqn:Ets. apply Z.eqb_eq in Ets. lia.
          apply Z.eqb_neq in Ets. lia. }
        set (u := Z.min (shares_of_tez tau sf ts) bal).
        set (t := do_redeem u sf ts).
        assert (Hu_le_bal : u <= bal) by (unfold u; apply Z.le_min_r).
        assert (Hu_nn : 0 <= u).
        { apply Z.min_glb.
          apply shares_of_tez_nonneg; lia.
          exact Hbal. }
        assert (Hu_le_ts : u <= ts) by lia.
        assert (Ht_nn : 0 <= t)  by (apply do_redeem_nonneg; lia).
        assert (Ht_le : t <= sf) by (apply do_redeem_le_sf; lia).
        unfold model_wf.
        refine (conj _ (conj Hpwf (conj _ (conj Hcyc (conj Hhist Hpend))))).
        { unfold wf_state; simpl. fold c sf ts bal u t.
          refine (conj _ (conj _ (conj HC3 (conj _ (conj _ (conj _ (conj _ (conj HC9 (conj HC10 (conj _ (conj HC12 HC13))))))))))).
          - lia.
          - lia.
          - apply Forall_staker_update. lia. exact HC5.
          - rewrite staker_sum_update_eq. unfold bal. lia.
          - apply Forall_cmap_set. lia. exact HC7.
          - constructor. { simpl. repeat split. exact Ht_nn. exact Hcyc. lia. } exact HC8.
          - (* C11 (F-39 closure): 0 <= stk_delegated sigma + t *) lia. }
        { (* budget_ok: adds t to queue and to uf[c] *)
          unfold budget_ok; simpl; fold c; intros c'.
          destruct (Z.eq_dec c c') as [Heqcc'|Hne].
          - subst c'.
            rewrite cmap_get_set_same; simpl; rewrite Z.eqb_refl; cbv iota.
            specialize (Hbgt c); lia.
          - rewrite cmap_get_set_diff; [|exact Hne]; simpl;
            replace (Z.eqb c c') with false by (symmetry; apply Z.eqb_neq; exact Hne);
            cbv iota; exact (Hbgt c'). }
Qed.

(* =========================================================================
   § apply_one_pending: field-preservation helpers (no invariants needed)
   ========================================================================= *)

(* [apply_one_pending_stk_cycle] removed (Stage A+C, 2026-04-30): the
   [stk_cycle] field is gone — cycle now lives on [network_state]. *)

Lemma apply_one_pending_stk_pending : forall sigma mp,
  stk_pending (apply_one_pending sigma mp) = stk_pending sigma.
Proof.
  intros sigma mp.
  unfold ConsensusStakingSpec.apply_one_pending, ConsensusStakingSpec.apply_slash_amounts.
  cbv zeta.
  destruct (@ConsensusStakingSpec.do_slash_split G K sigma _) as [a_own a_ext].
  reflexivity.
Qed.

Lemma apply_one_pending_stk_forbidden : forall sigma mp,
  stk_forbidden (apply_one_pending sigma mp) = stk_forbidden sigma.
Proof.
  intros sigma mp.
  unfold ConsensusStakingSpec.apply_one_pending, ConsensusStakingSpec.apply_slash_amounts.
  cbv zeta.
  destruct (@ConsensusStakingSpec.do_slash_split G K sigma _) as [a_own a_ext].
  reflexivity.
Qed.

(* [fold_apply_pending_stk_cycle] removed (Stage A+C, 2026-04-30): the
   [stk_cycle] field is gone — cycle now lives on [network_state]. *)

Lemma fold_apply_pending_stk_pending : forall pending sigma,
  stk_pending (fold_left apply_one_pending pending sigma) = stk_pending sigma.
Proof.
  induction pending as [|mp rest IH]; intros sigma.
  - simpl. reflexivity.
  - simpl. rewrite IH. apply apply_one_pending_stk_pending.
Qed.

Lemma fold_apply_pending_stk_forbidden : forall pending sigma,
  stk_forbidden (fold_left apply_one_pending pending sigma) = stk_forbidden sigma.
Proof.
  induction pending as [|mp rest IH]; intros sigma.
  - simpl. reflexivity.
  - simpl. rewrite IH. apply apply_one_pending_stk_forbidden.
Qed.

(** bc - e*bc/10000 ≥ 0 when 0 ≤ bc and e ≤ 10000.
    Finding 7m closure (session 59): scale shifted from 100 (1%) to
    10000 (0.01%) to match proto's [Percentage.t] precision. *)
Lemma slash_bucket_step_nonneg : forall bc e,
  0 <= bc -> e <= 10000 -> 0 <= bc - e * bc / 10000.
Proof.
  intros bc e Hbc He.
  assert (H : e * bc / 10000 <= bc).
  { apply Z.div_le_upper_bound. lia. nia. }
  lia.
Qed.

(** slash_buckets_n preserves non-negativity of the cycle map. *)
Lemma slash_buckets_n_nonneg : forall fuel lo hi e uf,
  e <= 10000 ->
  Forall (fun p => 0 <= snd p) uf ->
  Forall (fun p => 0 <= snd p) (ConsensusStakingSpec.slash_buckets_n fuel lo hi e uf).
Proof.
  induction fuel as [|n IH]; intros lo hi e uf He Huf.
  - simpl. exact Huf.
  - simpl. destruct (Z.ltb hi lo) eqn:Hlt.
    + exact Huf.
    + apply IH. exact He.
      apply Forall_cmap_set.
      * apply slash_bucket_step_nonneg.
        { apply cmap_get_nonneg. exact Huf. }
        { exact He. }
      * exact Huf.
Qed.

(** slash_buckets preserves non-negativity of the cycle map. *)
Lemma slash_buckets_nonneg : forall lo hi e uf,
  e <= 10000 ->
  Forall (fun p => 0 <= snd p) uf ->
  Forall (fun p => 0 <= snd p) (ConsensusStakingSpec.slash_buckets lo hi e uf).
Proof.
  intros lo hi e uf He Huf.
  unfold ConsensusStakingSpec.slash_buckets.
  apply slash_buckets_n_nonneg. exact He. exact Huf.
Qed.

(** The a_own component from do_slash_split is at most stk_self_stake sigma. *)
Lemma do_slash_split_a_own_le : forall sigma a_tot a_own a_ext,
  0 <= stk_self_stake sigma ->
  @ConsensusStakingSpec.do_slash_split G K sigma a_tot = (a_own, a_ext) ->
  a_own <= stk_self_stake sigma.
Proof.
  intros sigma a_tot a_own a_ext HC3 Heq.
  unfold ConsensusStakingSpec.do_slash_split in Heq.
  set (F := stk_self_stake sigma) in *.
  destruct (Z.eqb (F + @ConsensusStakingSpec.allowed_ext G K sigma) 0) eqn:HFX.
  - injection Heq as <- <-. lia.
  - destruct (Z.eqb F 0) eqn:HF.
    + injection Heq as <- <-. lia.
    + injection Heq as <- <-.
      apply Z.le_min_l.
Qed.

(** do_eff_pct sigma m p ≤ 10000 (= 100% at 0.01% precision)
    when 0 ≤ cmap_get m (stk_slash_hist sigma).
    Finding 7m closure (session 59): bound rescaled from 100 to 10000. *)
Lemma do_eff_pct_le_10000 : forall sigma m p,
  0 <= cmap_get m (stk_slash_hist sigma) ->
  ConsensusStakingSpec.do_eff_pct sigma m p <= 10000.
Proof.
  intros sigma m p Hh.
  unfold ConsensusStakingSpec.do_eff_pct.
  apply Z.le_trans with (10000 - cmap_get m (stk_slash_hist sigma)).
  - apply Z.sub_le_mono_r. apply Z.le_min_l.
  - lia.
Qed.

(* =========================================================================
   § slash_buckets point queries
   ========================================================================= *)

(** slash_buckets_n does not change c outside [lo, hi]. *)
Lemma slash_buckets_n_get_out : forall (fuel : nat) lo hi e uf c,
  ~(lo <= c /\ c <= hi) ->
  cmap_get c (ConsensusStakingSpec.slash_buckets_n fuel lo hi e uf) = cmap_get c uf.
Proof.
  induction fuel as [|n IH]; intros lo hi e uf c Hout.
  - simpl. reflexivity.
  - simpl. destruct (Z.ltb hi lo) eqn:Hlt.
    + reflexivity.
    + apply Z.ltb_ge in Hlt.
      rewrite IH.
      * rewrite cmap_get_set_diff. reflexivity.
        intro Heq. apply Hout. split. lia. lia.
      * intros [Hlo Hhi]; apply Hout; split; lia.
Qed.

(** slash_buckets does not change c outside [lo, hi]. *)
Lemma slash_buckets_get_out : forall lo hi e uf c,
  ~(lo <= c /\ c <= hi) ->
  cmap_get c (ConsensusStakingSpec.slash_buckets lo hi e uf) = cmap_get c uf.
Proof.
  intros lo hi e uf c Hout.
  unfold ConsensusStakingSpec.slash_buckets.
  apply slash_buckets_n_get_out. exact Hout.
Qed.

(** slash_buckets reduces the entry at c ∈ [lo, hi] by e/100 of its original value. *)
Lemma slash_buckets_n_get_in : forall (fuel : nat) lo hi e uf c,
  lo <= c -> c <= hi ->
  (Z.to_nat (hi - lo + 1) <= fuel)%nat ->
  cmap_get c (ConsensusStakingSpec.slash_buckets_n fuel lo hi e uf) =
  cmap_get c uf - e * cmap_get c uf / 10000.
Proof.
  induction fuel as [|n IH]; intros lo hi e uf c Hlo Hhi Hfuel.
  - (* fuel = 0 ⟹ hi < lo, contradicts lo ≤ c ≤ hi *)
    simpl in Hfuel.
    assert (Hlt : hi < lo) by (apply Z2Nat.inj_lt; lia).
    lia.
  - simpl. destruct (Z.ltb hi lo) eqn:Hlt.
    + apply Z.ltb_lt in Hlt. lia.
    + apply Z.ltb_ge in Hlt.
      set (uf' := cmap_set lo (cmap_get lo uf - e * cmap_get lo uf / 10000) uf).
      destruct (Z.eq_dec lo c) as [Heq|Hne].
      * (* c = lo: the entry was set in this step; subsequent steps skip lo *)
        subst lo.
        rewrite slash_buckets_n_get_out.
        { unfold uf'. rewrite cmap_get_set_same. reflexivity. }
        { intros [H1 H2]; lia. }
      * (* c > lo: not yet processed; processed in recursive call *)
        rewrite IH.
        { unfold uf'. rewrite cmap_get_set_diff. reflexivity. exact Hne. }
        { lia. }
        { exact Hhi. }
        { (* Z.to_nat (hi - (lo+1) + 1) <= n *)
          assert (H1 : hi - (lo + 1) + 1 = hi - lo) by lia.
          rewrite H1.
          assert (H2 : (Z.to_nat (hi - lo + 1) = Z.to_nat (hi - lo) + 1)%nat).
          { rewrite Z2Nat.inj_add by lia. simpl. reflexivity. }
          lia. }
Qed.

Lemma slash_buckets_get_in : forall lo hi e uf c,
  lo <= c -> c <= hi ->
  cmap_get c (ConsensusStakingSpec.slash_buckets lo hi e uf) =
  cmap_get c uf - e * cmap_get c uf / 10000.
Proof.
  intros lo hi e uf c Hlo Hhi.
  unfold ConsensusStakingSpec.slash_buckets.
  apply slash_buckets_n_get_in. exact Hlo. exact Hhi.
  rewrite Z.max_r by lia. apply Nat.le_refl.
Qed.

(* =========================================================================
   § sum_deductions monotonicity under cmap_set
   ========================================================================= *)

(** Replacing hist[m] with a larger value weakly increases sum_deductions. *)
Lemma sum_deductions_cmap_set_ge : forall t c m h_new hist,
  h_new >= cmap_get m hist ->
  0 <= t ->
  0 <= h_new ->
  sum_deductions t c (cmap_set m h_new hist) >= sum_deductions t c hist.
Proof.
  intros t c m h_new hist Hge Ht Hh.
  induction hist as [|(k, v) rest IH].
  - (* hist = [] → cmap_set appends (m, h_new); get m [] = 0; h_new >= 0 *)
    simpl. destruct ((c - 1 <=? m) && (m <=? c + Sp)) eqn:Happ.
    + assert (Hcd : 0 <= ceil_div (t * h_new) 10000).
      { apply ceil_div_nonneg. apply Z.mul_nonneg_nonneg. exact Ht. exact Hh. lia. }
      lia.
    + lia.
  - simpl. destruct (Z.eqb k m) eqn:Hkm.
    + (* k = m: replace the entry; Hge simplifies to h_new >= v *)
      apply Z.eqb_eq in Hkm. subst k.
      simpl in Hge. rewrite Z.eqb_refl in Hge.
      simpl. destruct ((c - 1 <=? m) && (m <=? c + Sp)) eqn:Happ.
      * assert (Hcd : ceil_div (t * v) 10000 <= ceil_div (t * h_new) 10000).
        { unfold ceil_div. apply Z.div_le_mono. lia. nia. }
        lia.
      * lia.
    + (* k ≠ m: skip *)
      simpl. simpl in IH.
      assert (Hge' : h_new >= cmap_get m rest).
      { simpl in Hge. rewrite Hkm in Hge. exact Hge. }
      assert (IH' := IH Hge').
      destruct ((c - 1 <=? k) && (k <=? c + Sp)); lia.
Qed.

(** Replacing hist[m] has no effect on sum_deductions at c when m ∉ [c-1, c+Sp]. *)
Lemma sum_deductions_cmap_set_out : forall t c m h_new hist,
  (c - 1 <=? m) && (m <=? c + Sp) = false ->
  sum_deductions t c (cmap_set m h_new hist) = sum_deductions t c hist.
Proof.
  intros t c m h_new hist Hout.
  induction hist as [|(k, v) rest IH].
  - simpl. rewrite Hout. reflexivity.
  - simpl. destruct (Z.eqb k m) eqn:Hkm.
    + apply Z.eqb_eq in Hkm. subst k.
      simpl. rewrite Hout. reflexivity.
    + simpl. rewrite IH.
      destruct ((c - 1 <=? k) && (k <=? c + Sp)); reflexivity.
Qed.

(* =========================================================================
   § do_slash_split: a_ext ≤ stk_staked_frozen (with capped a_tot)
   ========================================================================= *)

(** When a_tot ≤ F + sf, the external portion a_ext ≤ sf.
    No non-negativity precondition on a_tot: if a_tot < 0 then a_ext ≤ 0 ≤ sf. *)
Lemma do_slash_split_a_ext_le : forall sigma a_tot a_own a_ext,
  0 <= G -> 0 <= K ->
  0 <= stk_self_stake sigma ->
  0 <= stk_staked_frozen sigma ->
  a_tot <= stk_self_stake sigma + stk_staked_frozen sigma ->
  @ConsensusStakingSpec.do_slash_split G K sigma a_tot = (a_own, a_ext) ->
  a_ext <= stk_staked_frozen sigma.
Proof.
  intros sigma a_tot a_own a_ext HG HK HC3 HC1 Ha_cap Heq.
  unfold ConsensusStakingSpec.do_slash_split in Heq.
  set (F := stk_self_stake sigma) in *.
  set (sf := stk_staked_frozen sigma) in *.
  set (X := @ConsensusStakingSpec.allowed_ext G K sigma) in *.
  assert (HX_le : X <= sf) by (unfold X; apply allowed_ext_le_sf).
  assert (HX_nn : 0 <= X).
  { unfold X. apply allowed_ext_nonneg; assumption. }
  destruct (Z.eqb (F + X) 0) eqn:HFX.
  - (* F + X = 0 → a_own = 0, a_ext = 0 *)
    injection Heq as <- <-. lia.
  - apply Z.eqb_neq in HFX.
    assert (HFX_pos : 0 < F + X) by lia.
    destruct (Z.eqb F 0) eqn:HF.
    + (* F = 0 → a_own = 0, a_ext = a_tot ≤ 0 + sf = sf *)
      apply Z.eqb_eq in HF. subst F. simpl in Ha_cap.
      injection Heq as <- <-. lia.
    + (* F > 0 *)
      apply Z.eqb_neq in HF.
      assert (HF_pos : 0 < F) by lia.
      injection Heq as <- <-.
      (* a_own = Z.min F (ceil_div (a_tot * F) (F + X)) *)
      set (cd := ceil_div (a_tot * F) (F + X)).
      (* ceil_div(a_tot * F, F+X) * (F+X) ≥ a_tot * F *)
      assert (Hcd_lb : cd * (F + X) >= a_tot * F).
      { unfold cd, ceil_div.
        set (n := a_tot * F). set (d := F + X).
        assert (Hmod : (n + d - 1) mod d < d) by (apply Z.mod_pos_bound; lia).
        assert (Hdiv : n + d - 1 = d * ((n + d - 1) / d) + (n + d - 1) mod d)
          by (apply Z.div_mod; lia).
        nia. }
      destruct (Z.le_gt_cases 0 a_tot) as [Ha_nn | Ha_neg].
      * (* a_tot ≥ 0: standard case *)
        destruct (Z.le_gt_cases F cd) as [HFcd | HcdF].
        -- (* a_own = F *)
           assert (Hown : Z.min F cd = F) by (apply Z.min_l; exact HFcd).
           rewrite Hown. lia.
        -- (* a_own = cd < F *)
           assert (Hown : Z.min F cd = cd) by (apply Z.min_r; lia).
           rewrite Hown.
           apply (Z.mul_le_mono_pos_r _ _ (F + X) HFX_pos).
           assert (H1 : (a_tot - cd) * (F + X) <= a_tot * X) by nia.
           assert (H2 : a_tot * X <= (F + sf) * X) by nia.
           assert (H3 : (F + sf) * X <= sf * (F + X)) by nia.
           lia.
      * (* a_tot < 0: cd * (F+X) ≥ a_tot * F ≥ a_tot * (F+X), so cd ≥ a_tot,
           hence a_ext = a_tot - Z.min F cd ≤ a_tot - cd ≤ 0 ≤ sf *)
        assert (Hcd_ge_atot : cd >= a_tot) by nia.
        assert (Hown_le : Z.min F cd <= cd) by apply Z.le_min_r.
        lia.
Qed.

(** apply_one_pending preserves model_wf. *)
Lemma apply_one_pending_model_wf : forall cycle sigma mp,
  model_wf cycle sigma ->
  0 <= fst (snd mp) ->
  model_wf cycle (apply_one_pending sigma mp).
Proof.
  intros cycle sigma mp Hm Hmp.
  destruct Hm as [Hwf [Hpwf [Hbgt [Hcyc [Hhist [Hact_pend Hhist_le]]]]]].
  destruct Hwf as [HC1 [HC2 [HC3 [HC5 [HC6 [HC7 [HC8 [HC9 [HC10 [HC11 [HC12 HC13]]]]]]]]]]].
  unfold apply_one_pending, ConsensusStakingSpec.apply_slash_amounts.
  cbv zeta.
  destruct (@ConsensusStakingSpec.do_slash_split G K sigma _) as [a_own a_ext] eqn:Hsp.
  (* Establish key bounds before the record unfolds further *)
  set (e := ConsensusStakingSpec.do_eff_pct sigma (fst mp) (fst (snd mp))).
  assert (Hh_nn : 0 <= cmap_get (fst mp) (stk_slash_hist sigma))
    by (apply cmap_get_nonneg; exact Hhist).
  assert (He_le : e <= 10000) by (unfold e; apply do_eff_pct_le_10000; exact Hh_nn).
  assert (Ha_own_le : a_own <= stk_self_stake sigma)
    by (eapply do_slash_split_a_own_le; [exact HC3 | exact Hsp]).
  (* The argument to do_slash_split is Z.min net (F+sf) where net is either
     gross or gross*(G+1)/(G+2) depending on the is_self_denounce flag (F-12
     closure).  Only the cap matters for [a_ext]'s bound, so we leave [net]
     as-is and use [Z.le_min_r]. *)
  set (gross := ConsensusStakingSpec.do_eff_pct sigma (fst mp) (fst (snd mp)) *
                cmap_get (fst mp) (stk_initial_frz sigma) / 10000).
  set (a_tot_full :=
         if snd (snd mp) then (gross * (G + 1)) / (G + 2) else gross).
  assert (Ha_tot_min_cap : Z.min a_tot_full (stk_self_stake sigma + stk_staked_frozen sigma)
                           <= stk_self_stake sigma + stk_staked_frozen sigma)
    by apply Z.le_min_r.
  assert (Ha_ext_le : a_ext <= stk_staked_frozen sigma).
  { destruct Hpwf as [_ [_ [_ [_ [_ [_ [HG [_ [_ [HK _]]]]]]]]]].
    apply (do_slash_split_a_ext_le sigma
             (Z.min a_tot_full (stk_self_stake sigma + stk_staked_frozen sigma))
             a_own a_ext HG HK);
      try assumption. }
  (* h + e = Z.min 10000 (h+p) ≥ 0  and  ≤ 10000 *)
  assert (Hhe_nn : 0 <= cmap_get (fst mp) (stk_slash_hist sigma) + e).
  { unfold e, ConsensusStakingSpec.do_eff_pct.
    set (h := cmap_get (fst mp) (stk_slash_hist sigma)).
    assert (H : 0 <= Z.min 10000 (h + fst (snd mp))) by (apply Z.min_glb; lia).
    lia. }
  assert (Hhe_le : cmap_get (fst mp) (stk_slash_hist sigma) + e <= 10000).
  { unfold e, ConsensusStakingSpec.do_eff_pct.
    set (h := cmap_get (fst mp) (stk_slash_hist sigma)).
    assert (H : Z.min 10000 (h + fst (snd mp)) <= 10000) by apply Z.le_min_l.
    lia. }
  unfold model_wf.
  refine (conj _ (conj Hpwf (conj _ (conj Hcyc (conj _ (conj _ _)))))).
  - (* wf_state: 11 components; only C1 (staked_frozen) and C3 (self_stake) change *)
    unfold wf_state; simpl.
    refine (conj _ (conj HC2 (conj _ (conj HC5 (conj HC6 (conj HC7 (conj HC8
             (conj HC9 (conj HC10 (conj HC11 (conj HC12 HC13))))))))))).
    + lia.   (* C1: 0 ≤ stk_staked_frozen sigma - a_ext *)
    + lia.   (* C3: 0 ≤ stk_self_stake sigma - a_own *)
  - (* budget_ok: queue and uf unchanged by apply_one_pending *)
    simpl. exact Hbgt.
  - (* hist_nn: new slash_hist = cmap_set m (h+e) old; h+e ≥ 0 *)
    apply Forall_cmap_set. exact Hhe_nn. exact Hhist.
  - (* pending_nn: stk_pending unchanged *)
    simpl. exact Hact_pend.
  - (* hist_le: cmap_set m (h+e) old; h+e ≤ 100 *)
    apply Forall_cmap_set_le. exact Hhe_le. exact Hhist_le.
Qed.

(** fold_left over apply_one_pending preserves model_wf, by induction. *)
Lemma fold_left_apply_pending_model_wf : forall cycle pending sigma,
  model_wf cycle sigma ->
  Forall (fun mp => 0 <= fst (snd mp)) pending ->
  model_wf cycle (fold_left apply_one_pending pending sigma).
Proof.
  intros cycle pending. induction pending as [|mp rest IH]; intros sigma Hm Hfp.
  - simpl. exact Hm.
  - simpl. inversion Hfp as [|? ? Hmp Hrest].
    apply IH.
    + apply apply_one_pending_model_wf. exact Hm. exact Hmp.
    + exact Hrest.
Qed.

(** Forall preserved under filter (filter only removes elements). *)
Lemma Forall_filter_subset : forall (A : Type) (Q : A -> Prop) (f : A -> bool) (l : list A),
  Forall Q l -> Forall Q (filter f l).
Proof.
  intros A Q f l H.
  induction l as [|h rest IH].
  - simpl. constructor.
  - inversion H as [|? ? Hh Hrest]. simpl.
    destruct (f h).
    + constructor. exact Hh. apply IH. exact Hrest.
    + apply IH. exact Hrest.
Qed.

(** Stage A+C (2026-04-30): renamed from [do_tick_cycle_model_wf].
    [tick_baker_cycle_end] does NOT bump the cycle counter — that happens
    in [NetworkStakingSpec.do_global_tick].  So the post-state is
    [model_wf cycle], not [model_wf (cycle + 1)]; C8 and C9 use the same
    [cycle] parameter, no [+ 1] lifting needed.

    Stage B (2026-05-01): takes [snap : Z*Z] explicitly along with the
    pre-resolved nonneg hypotheses; the per-baker snap_pair write is gone
    (it now lives at network level on [net_selection]), so the C12
    preservation block is dropped. *)
Lemma tick_baker_cycle_end_model_wf : forall cycle snap rho sigma sigma',
  0 <= fst snap -> 0 <= snd snap ->
  model_wf cycle sigma ->
  tick_baker_cycle_end snap cycle rho sigma = Some sigma' ->
  model_wf cycle sigma'.
Proof.
  intros cycle snap rho sigma sigma' Hfr Hwdel Hm Hstep.
  destruct Hm as [Hwf [Hpwf [Hbgt [Hcyc [Hhist Hpend]]]]].
  destruct Hwf as [HC1 [HC2 [HC3 [HC5 [HC6 [HC7 [HC8 [HC9 [HC10 [HC11 [HC12 HC13]]]]]]]]]]].
  unfold tick_baker_cycle_end in Hstep.
  destruct (Z.ltb rho 0) eqn:Hrho. { discriminate. }
  apply ltb_false_nonneg in Hrho.
  cbv zeta in Hstep.
  injection Hstep as <-.
  set (s1 := apply_reward snap sigma rho).
  set (applicable :=
    filter (fun entry => Z.ltb (fst entry) cycle) (stk_pending s1)).
  set (remaining :=
    filter (fun entry => negb (Z.ltb (fst entry) cycle)) (stk_pending s1)).
  set (s2 := fold_left apply_one_pending applicable s1).
  (* ---- model_wf for s1 ---- *)
  assert (Hm1 : model_wf cycle s1).
  { unfold model_wf.
    refine (conj (apply_reward_wf cycle snap sigma rho Hfr Hwdel Hrho Hpwf
                   (conj HC1 (conj HC2 (conj HC3 (conj HC5 (conj HC6
                    (conj HC7 (conj HC8 (conj HC9 (conj HC10 (conj HC11 (conj HC12 HC13))))))))))))
            (conj Hpwf
             (conj (apply_reward_budget_ok snap sigma rho Hbgt)
              (conj Hcyc (conj _ _))))).
    - unfold s1, ConsensusStakingSpec.apply_reward.
      destruct (do_reward_split snap sigma rho) as [[bi ei] si]. simpl.
      exact Hhist.
    - unfold s1, ConsensusStakingSpec.apply_reward.
      destruct (do_reward_split snap sigma rho) as [[bi ei] si]. simpl.
      exact Hpend. }
  (* ---- model_wf for s2 via fold lemma ---- *)
  assert (Hm2 : model_wf cycle s2).
  { unfold s2. apply fold_left_apply_pending_model_wf.
    - exact Hm1.
    - assert (Hps1 : stk_pending s1 = stk_pending sigma).
      { unfold s1, ConsensusStakingSpec.apply_reward.
        destruct (do_reward_split snap sigma rho) as [[bi ei] si].
        reflexivity. }
      unfold applicable. rewrite Hps1.
      apply Forall_filter_subset. exact (proj1 Hpend). }
  destruct Hm2 as [Hwf2 [Hpwf2 [Hbgt2 [Hcyc2 [Hhist2 Hpend2]]]]].
  destruct Hwf2 as [H1 [H2 [H3 [H5 [H6 [H7 [H8 [H9 [H10 [H11 [H12 H13]]]]]]]]]]].
  (* ---- structural equalities: pending / forbidden / queue pass through ---- *)
  assert (Hpend_s2 : stk_pending s2 = stk_pending sigma).
  { unfold s2. rewrite fold_apply_pending_stk_pending.
    unfold s1, ConsensusStakingSpec.apply_reward.
    destruct (do_reward_split snap sigma rho) as [[bi ei] si]. reflexivity. }
  assert (Hforbid_s2 : stk_forbidden s2 = stk_forbidden sigma).
  { unfold s2. rewrite fold_apply_pending_stk_forbidden.
    unfold s1, ConsensusStakingSpec.apply_reward.
    destruct (do_reward_split snap sigma rho) as [[bi ei] si]. reflexivity. }
  assert (Hpend_s1 : stk_pending s1 = stk_pending sigma).
  { unfold s1, ConsensusStakingSpec.apply_reward.
    destruct (do_reward_split snap sigma rho) as [[bi ei] si]. reflexivity. }
  (* ---- remaining ⊆ pending sigma; all entries have fst ≤ cycle ---- *)
  assert (Hrem_sub : Forall (fun mp => fst mp <= cycle) remaining).
  { unfold remaining. rewrite Hpend_s1.
    apply Forall_filter_subset. exact HC9. }
  (* ---- prove model_wf cycle of the final state ---- *)
  unfold model_wf. cbv beta iota.
  refine (conj _ (conj Hpwf2 (conj Hbgt2 (conj Hcyc (conj Hhist2 _))))).
  - (* wf_state of the final record *)
    unfold wf_state. cbv beta iota.
    refine (conj H1 (conj H2 (conj H3 (conj H5 (conj H6
             (conj H7 (conj _ (conj _ (conj _ (conj H11 (conj _ _))))))))))).
    + (* C8: queue preserved through reward+slash; cycle parameter unchanged *)
      change (Forall (fun r => 0 <= ureq_tez r /\ 0 <= ureq_cycle r /\
                               ureq_cycle r <= cycle)
                     (stk_queue s2)).
      exact H8.
    + (* C9: fst mp <= cycle for all remaining *)
      change (Forall (fun mp => fst mp <= cycle) remaining).
      exact Hrem_sub.
    + (* C10: new_forbidden = false → remaining = [] *)
      intro Hnf.
      destruct (stk_forbidden s2) eqn:Hfsig2.
      * cbv iota in Hnf.
        apply negb_false_iff in Hnf.
        apply andb_prop in Hnf as [Hpc _].
        destruct remaining eqn:Hrem_eq.
        { reflexivity. }
        { discriminate. }
      * clear Hnf Hfsig2.
        assert (Hfsig_sigma : stk_forbidden sigma = false)
          by exact (eq_sym Hforbid_s2).
        assert (Hpnil : stk_pending sigma = []) by exact (HC10 Hfsig_sigma).
        unfold remaining. rewrite Hpend_s1. rewrite Hpnil. simpl. reflexivity.
    + (* C12 (Finding 7f, 2026-05-05): post.stk_min := stk_delegated s2
         (cycle-end reset); non-negative by H11. *)
      exact H11.
    + (* C13: post.stk_snap_min := stk_min_delegated_in_cycle s2 (captured
         pre-reset); non-negative by H12. *)
      exact H12.
  - (* pending_nn /\ hist_le for the final state *)
    split.
    + unfold remaining.
      apply Forall_filter_subset.
      change (Forall (fun mp => 0 <= fst (snd mp)) (stk_pending s1)).
      rewrite Hpend_s1.
      exact (proj1 Hpend).
    + change (Forall (fun p => snd p <= 10000) (stk_slash_hist s2)).
      exact (proj2 Hpend2).
Qed.

Lemma do_denounce_model_wf : forall cycle m level round mb is_self sigma sigma',
  model_wf cycle sigma ->
  do_denounce m level round mb is_self cycle sigma = Some sigma' ->
  model_wf cycle sigma'.
Proof.
  intros cycle m level round mb is_self sigma sigma' Hm Hstep.
  destruct Hm as [Hwf [Hpwf [Hbgt [Hcyc [Hhist [Hact_pend Hhist_le]]]]]].
  destruct Hwf as [HC1 [HC2 [HC3 [HC5 [HC6 [HC7 [HC8 [HC9 [HC10 [HC11 [HC12 HC13]]]]]]]]]]].
  unfold do_denounce in Hstep.
  destruct (Z.ltb cycle m) eqn:H1. { discriminate. }
  apply ltb_false_le in H1.
  destruct (Z.leb (m + R) cycle) eqn:H2. { discriminate. }
  destruct (Z.leb 10000 (cmap_get m (stk_slash_hist sigma))) eqn:H3. { discriminate. }
  destruct (stk_deactivated sigma) eqn:H4. { discriminate. }
  destruct (stk_forbidden sigma) eqn:H5. { discriminate. }
  destruct (already_denounced m level round (mb_kind_of mb)
              (stk_already_denounced sigma)) eqn:H6. { discriminate. }
  injection Hstep as <-.
  unfold model_wf.
  refine (conj _ (conj Hpwf (conj Hbgt (conj Hcyc (conj Hhist _))))).
  - unfold wf_state; simpl.
    refine (conj HC1 (conj HC2 (conj HC3 (conj HC5 (conj HC6 (conj HC7 (conj HC8
             (conj _ (conj _ (conj HC11 (conj HC12 HC13))))))))))).
    + constructor. simpl. exact H1. exact HC9.
    + intro Hf. discriminate.
  - (* pending_nn /\ hist_le: pending gets a new head; slash_hist unchanged.
       Finding 7m closure (session 59): [Double_attestation] branch now
       uses [ceil_div]; nonneg discharged via [ceil_div_nonneg]. *)
    split.
    + constructor.
      * simpl.
        destruct Hpwf as [_ [_ [_ [_ [_ [_ [_ [_ [_ [_ [_ [_ [Hpdb [HpdbP HPle]]]]]]]]]]]]]].
        unfold ConsensusStakingSpec.do_slash_pct.
        (* F-09 cosmetic-axis closure (2026-05-08): 3 misbehaviour
           constructors; Double_attestation and Double_preattestation
           share the same proof. *)
        destruct mb as [| n | n].
        { exact Hpdb. }
        { destruct (Z.eqb (1 + ((N - 1) / 3)) 0) eqn:Ht.
          { lia. }
          { apply Z.eqb_neq in Ht.
            assert (HT2_pos : 0 < (1 + ((N - 1) / 3)) * (1 + ((N - 1) / 3))).
            { destruct (Z.lt_total 0 (1 + ((N - 1) / 3))) as
                [HT_pos | [HT_zero | HT_neg]].
              - apply Z.mul_pos_pos; exact HT_pos.
              - lia.
              - replace ((1 + ((N - 1) / 3)) * (1 + ((N - 1) / 3)))
                  with ((-(1 + ((N - 1) / 3))) * (-(1 + ((N - 1) / 3))))
                  by ring.
                apply Z.mul_pos_pos; lia. }
            apply Z.min_glb. lia.
            apply ceil_div_nonneg. nia. exact HT2_pos. } }
        { (* Double_preattestation n — same formula as Double_attestation. *)
          destruct (Z.eqb (1 + ((N - 1) / 3)) 0) eqn:Ht.
          { lia. }
          { apply Z.eqb_neq in Ht.
            assert (HT2_pos : 0 < (1 + ((N - 1) / 3)) * (1 + ((N - 1) / 3))).
            { destruct (Z.lt_total 0 (1 + ((N - 1) / 3))) as
                [HT_pos | [HT_zero | HT_neg]].
              - apply Z.mul_pos_pos; exact HT_pos.
              - lia.
              - replace ((1 + ((N - 1) / 3)) * (1 + ((N - 1) / 3)))
                  with ((-(1 + ((N - 1) / 3))) * (-(1 + ((N - 1) / 3))))
                  by ring.
                apply Z.mul_pos_pos; lia. }
            apply Z.min_glb. lia.
            apply ceil_div_nonneg. nia. exact HT2_pos. } }
      * exact Hact_pend.
    + exact Hhist_le.
Qed.

Lemma do_finalize_model_wf : forall cycle staker c sigma sigma',
  model_wf cycle sigma ->
  do_finalize staker c cycle sigma = Some sigma' ->
  model_wf cycle sigma'.
Proof.
  intros cycle staker c sigma sigma' Hm Hstep.
  destruct Hm as [Hwf [Hpwf [Hbgt [Hcyc [Hhist Hpend]]]]].
  destruct Hwf as [HC1 [HC2 [HC3 [HC5 [HC6 [HC7 [HC8 [HC9 [HC10 [HC11 [HC12 HC13]]]]]]]]]]].
  unfold do_finalize in Hstep.
  destruct (queue_find staker c (stk_queue sigma)) as [r|] eqn:Hfound.
  2: discriminate.
  destruct (Z.ltb cycle (c + D + R)) eqn:Hdelay. { discriminate. }
  injection Hstep as <-.
  set (pay := do_payout sigma (ureq_tez r) c).
  (* Key: r is in the queue, so ureq_tez r ≥ 0 *)
  assert (Hrin : In r (stk_queue sigma)) by (apply queue_find_in in Hfound; exact Hfound).
  assert (HC8_tez : Forall (fun r => 0 <= ureq_tez r) (stk_queue sigma)).
  { apply Forall_impl with (fun r => 0 <= ureq_tez r /\ 0 <= ureq_cycle r /\ ureq_cycle r <= cycle).
    intros x [H _]. exact H. exact HC8. }
  assert (Htez_r : 0 <= ureq_tez r).
  { rewrite Forall_forall in HC8_tez. apply HC8_tez. exact Hrin. }
  assert (Hpay_le : pay <= ureq_tez r) by (apply do_payout_le_tez; assumption).
  assert (Hpay_nn : 0 <= pay) by (apply do_payout_nonneg).
  (* queue_tez_for c after removal: decreases by ureq_tez r *)
  assert (Hrm_eq : queue_tez_for c (queue_remove_one staker c (stk_queue sigma)) +
                   ureq_tez r = queue_tez_for c (stk_queue sigma))
    by (apply queue_tez_remove_same; exact Hfound).
  assert (Hrm_nn : 0 <= queue_tez_for c (queue_remove_one staker c (stk_queue sigma))).
  { apply queue_tez_for_nonneg.
    apply Forall_queue_remove. exact HC8_tez. }
  (* cmap_get c uf - pay ≥ 0 *)
  assert (Hold : 0 <= cmap_get c (stk_unstaked_frz sigma)) by (apply cmap_get_nonneg; exact HC7).
  specialize (Hbgt c) as Hbgt_c.
  assert (Hpay_uf : pay <= cmap_get c (stk_unstaked_frz sigma)) by lia.
  unfold model_wf.
  refine (conj _ (conj Hpwf (conj _ (conj Hcyc (conj Hhist Hpend))))).
  - (* wf_state *)
    unfold wf_state; simpl.
    refine (conj HC1 (conj HC2 (conj HC3 (conj HC5 (conj HC6 (conj _ (conj _ (conj HC9 (conj HC10 (conj _ (conj HC12 HC13))))))))))).
    + (* C7: Forall (cmap_set c (old - pay) uf) *)
      apply Forall_cmap_set. lia. exact HC7.
    + (* C8: Forall on queue_remove_one *)
      apply Forall_queue_remove. exact HC8.
    + (* C11 (F-39 closure): 0 <= Z.max 0 (stk_delegated sigma - ureq_tez r) *)
      apply Z.le_max_l.
  - (* budget_ok *)
    unfold budget_ok; simpl. intros c'.
    destruct (Z.eq_dec c c') as [Hcc'|Hcc'].
    + subst c'. rewrite cmap_get_set_same. lia.
    + rewrite cmap_get_set_diff; [|exact Hcc'].
      rewrite queue_tez_remove_diff; [|exact Hcc'].
      exact (Hbgt c').
Qed.

Lemma do_change_delegate_model_wf : forall cycle caller sigma sigma',
  model_wf cycle sigma ->
  do_change_delegate caller cycle sigma = Some sigma' ->
  model_wf cycle sigma'.
Proof.
  intros cycle caller sigma sigma' Hm Hstep.
  destruct Hm as [Hwf [Hpwf [Hbgt [Hcyc [Hhist Hpend]]]]].
  destruct Hwf as [HC1 [HC2 [HC3 [HC5 [HC6 [HC7 [HC8 [HC9 [HC10 [HC11 [HC12 HC13]]]]]]]]]]].
  unfold do_change_delegate in Hstep. cbv zeta in Hstep.
  set (sf  := stk_staked_frozen sigma).
  set (ts  := stk_total_shares sigma).
  set (bal := staker_lookup caller (stk_ledger sigma)).
  set (c   := cycle).
  assert (Hbal   : 0 <= bal) by (apply staker_lookup_nonneg_forall; exact HC5).
  assert (Hblts  : bal <= ts).
  { apply (Z.le_trans _ (staker_sum (stk_ledger sigma))).
    - unfold bal. apply staker_lookup_le_sum. exact HC5.
    - apply Z.eq_le_incl. exact HC6. }
  assert (Hold_nn : 0 <= cmap_get c (stk_unstaked_frz sigma)) by (apply cmap_get_nonneg; exact HC7).
  (* Fold set-vars into Hstep so that Z.eqb bal 0 / sf 0 is syntactically present for rewrite *)
  fold sf in Hstep. fold ts in Hstep. fold bal in Hstep. fold c in Hstep.
  case_eq (Z.eqb bal 0); intro Hbal0.
  { (* Sub-case Z: bal = 0, pure no-op except delegated_set *)
    rewrite Hbal0 in Hstep. cbv iota in Hstep. injection Hstep as <-.
    unfold model_wf.
    refine (conj _ (conj Hpwf (conj _ (conj Hcyc (conj Hhist Hpend))))).
    - unfold wf_state; simpl.
      repeat split; try assumption.
    - unfold budget_ok; simpl. exact Hbgt. }
  rewrite Hbal0 in Hstep.
  case_eq (Z.eqb sf 0); intro Hsf0.
  - (* Sub-case A: sf = 0, ureq_tez = 0, unstaked_frz unchanged *)
    rewrite Hsf0 in Hstep. cbv iota in Hstep. injection Hstep as <-.
    unfold model_wf.
    refine (conj _ (conj Hpwf (conj _ (conj Hcyc (conj Hhist Hpend))))).
    + unfold wf_state; simpl. fold c sf ts bal.
      refine (conj HC1 (conj _ (conj HC3 (conj _ (conj _ (conj HC7 (conj _ (conj HC9 (conj HC10 (conj HC11 (conj HC12 HC13))))))))))).
      * lia.
      * apply Forall_staker_update. lia. exact HC5.
      * rewrite staker_sum_update_eq. unfold bal. lia.
      * constructor. { simpl. repeat split. lia. exact Hcyc. lia. } exact HC8.
    + unfold budget_ok; simpl. intros c'. specialize (Hbgt c').
      destruct (Z.eqb c c'); lia.
  - (* Sub-case B: sf ≠ 0, t = do_redeem bal sf ts *)
    pose proof Hsf0 as Hsf0_eq.
    apply Z.eqb_neq in Hsf0.
    assert (Ht_nn : 0 <= do_redeem bal sf ts) by (apply do_redeem_nonneg; lia).
    assert (Ht_le : do_redeem bal sf ts <= sf) by (apply do_redeem_le_sf; lia).
    rewrite Hsf0_eq in Hstep. cbv iota in Hstep. injection Hstep as <-.
    set (t := do_redeem bal sf ts).
    unfold model_wf.
    refine (conj _ (conj Hpwf (conj _ (conj Hcyc (conj Hhist Hpend))))).
    + unfold wf_state; simpl. fold c sf ts bal t.
      refine (conj _ (conj _ (conj HC3 (conj _ (conj _ (conj _ (conj _ (conj HC9 (conj HC10 (conj HC11 (conj HC12 HC13))))))))))).
      * lia.
      * lia.
      * apply Forall_staker_update. lia. exact HC5.
      * rewrite staker_sum_update_eq. unfold bal. lia.
      * apply Forall_cmap_set. lia. exact HC7.
      * constructor. { simpl. repeat split. exact Ht_nn. exact Hcyc. lia. } exact HC8.
    + unfold budget_ok; simpl. intros c'.
      specialize (Hbgt c').
      destruct (Z.eq_dec c c') as [Hcc'|Hcc'].
      * subst c'. rewrite cmap_get_set_same. simpl. rewrite Z.eqb_refl. lia.
      * rewrite cmap_get_set_diff; [|exact Hcc']. simpl.
        replace (Z.eqb c c') with false by (symmetry; apply Z.eqb_neq; exact Hcc'). lia.
Qed.

End ConsensusStakingModel.
