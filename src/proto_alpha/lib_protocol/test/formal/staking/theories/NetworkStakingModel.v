(** NetworkStakingModel — Layer 2.5: Multi-baker model wrapper.

    Lifts the executable model's [model_wf] invariant to the
    network state defined in [NetworkStakingSpec].  Per-baker
    [do_*_model_wf] lemmas from [ConsensusStakingModel] lift to
    [do_*_net_model_wf] lemmas via the same wrapper pattern as
    [NetworkStakingSpec]: apply the per-baker result on
    [net_lookup b n], close with [network_model_wf_update].

    Stage A+C (2026-04-30): the per-baker [model_wf] now takes [cycle]
    explicitly, so [network_model_wf] requires
    [0 <= current_cycle n] plus a [Forall] over the baker list.  We
    factor [param_wf] up to network level so that lookup-of-absent-baker
    can be discharged via [initial_model_wf] without per-baker dependencies.
    The per-baker [do_tick_cycle_net] is replaced by the network-level
    [do_global_tick]; its [model_wf] preservation is proved here with the
    same [pools_*_wf] machinery as [do_global_tick_wf]. *)

From Stdlib Require Import ZArith List Bool Lia.
Import ListNotations.
Open Scope Z_scope.

Require Import StakingSpec.StakingTypes.
Require Import StakingSpec.Shares.
Require Import StakingSpec.ConsensusStakingSpec.
Require Import StakingSpec.ConsensusStakingModel.
Require Import StakingSpec.NetworkStakingSpec.

Section NetworkStakingModel.

Variable D R Sp RightsDelay TolerableInactivity : Z.
Variable G L W : Z.
Variable K E : Z.
Variable P p_db N : Z.

(* Per-baker model invariant exported with all 12 section vars. *)
Local Notation pool_model_wf := (@ConsensusStakingModel.model_wf
  D R Sp RightsDelay TolerableInactivity G L W K E P p_db).

Local Notation pool_param_wf :=
  (@ConsensusStakingModel.param_wf D R Sp RightsDelay TolerableInactivity G L W K E P p_db).

(* Per-baker transitions (same Local Notations as the model file).
   Stage B (2026-05-01): do_reward_baker drops RightsDelay; tick_baker_cycle_end_baker
   drops L, W. *)
Local Notation do_stake_baker := (@ConsensusStakingSpec.do_stake K).
Local Notation do_request_unstake_baker := (@ConsensusStakingSpec.do_request_unstake).
(* Phase 6.6.7 (2026-05-01): do_reward references W; abstraction G W K E. *)
Local Notation do_reward_baker := (@ConsensusStakingSpec.do_reward G K E).
Local Notation tick_baker_cycle_end_baker :=
  (@ConsensusStakingSpec.tick_baker_cycle_end RightsDelay TolerableInactivity G K E).
Local Notation do_denounce_baker := (@ConsensusStakingSpec.do_denounce R P p_db N).
Local Notation do_denounce_batch_baker :=
  (@NetworkStakingSpec.do_denounce_batch_baker R P p_db N).
Local Notation do_denounce_batch_net :=
  (@NetworkStakingSpec.do_denounce_batch_net R P p_db N).
Local Notation do_register_consensus_update_net :=
  (@NetworkStakingSpec.do_register_consensus_update_net).
Local Notation do_finalize_baker := (@ConsensusStakingSpec.do_finalize D R Sp).
Local Notation do_change_delegate_baker := (@ConsensusStakingSpec.do_change_delegate).
Local Notation do_apply_limits_baker := (@ConsensusStakingSpec.do_apply_limits G L W K).

(* Per-baker model wf lemmas — each takes 12 named Zs + 1 anon Z (= N).
   do_denounce_model_wf is the exception: 13 named Zs, no anon. *)
Local Notation do_stake_model_wf := (@ConsensusStakingModel.do_stake_model_wf
  D R Sp RightsDelay TolerableInactivity G L W K E P p_db N).
Local Notation do_request_unstake_model_wf := (@ConsensusStakingModel.do_request_unstake_model_wf
  D R Sp RightsDelay TolerableInactivity G L W K E P p_db N).
Local Notation do_reward_model_wf := (@ConsensusStakingModel.do_reward_model_wf
  D R Sp RightsDelay TolerableInactivity G L W K E P p_db N).
Local Notation tick_baker_cycle_end_model_wf := (@ConsensusStakingModel.tick_baker_cycle_end_model_wf
  D R Sp RightsDelay TolerableInactivity G L W K E P p_db N).
Local Notation do_denounce_model_wf := (@ConsensusStakingModel.do_denounce_model_wf
  D R Sp RightsDelay TolerableInactivity G L W K E P p_db N).
Local Notation do_finalize_model_wf := (@ConsensusStakingModel.do_finalize_model_wf
  D R Sp RightsDelay TolerableInactivity G L W K E P p_db N).
Local Notation do_change_delegate_model_wf := (@ConsensusStakingModel.do_change_delegate_model_wf
  D R Sp RightsDelay TolerableInactivity G L W K E P p_db N).

Local Notation initial_model_wf := (@ConsensusStakingModel.initial_model_wf
  D R Sp RightsDelay TolerableInactivity G L W K E P p_db).

(* =========================================================================
   § Network-level model_wf
   ========================================================================= *)

(** Per-baker-list model wf: every (address, staking_state) pair in the list
    satisfies [pool_model_wf cycle].  Mirrors [NetworkStakingSpec.pools_wf]
    in shape.  Stage A+C (2026-04-30). *)
Definition pools_model_wf (cycle : Z) (ps : list (address * staking_state)) : Prop :=
  Forall (fun p => pool_model_wf cycle (snd p)) ps.

(** Network-level model_wf: nonneg cycle, [param_wf] (factored to the top
    so absent-baker lookups can use [initial_model_wf]), pointwise pool
    model_wf at the current cycle, AND [net_selection_wf] on the network
    selection (Stage B, 2026-05-01: the C12-style invariant for the lifted
    snap field). *)
Definition network_model_wf (n : network_state) : Prop :=
  0 <= current_cycle n /\ pool_param_wf /\
  pools_model_wf (current_cycle n) (bakers n) /\
  NetworkStakingSpec.net_selection_wf (net_selection n).

(** Lookup any baker in a wf network: present in baker list → use head;
    absent → [initial_staking_state] which is [model_wf] at every nonneg
    cycle under [param_wf]. *)
Lemma pools_model_wf_lookup :
  forall cycle ps,
    0 <= cycle ->
    pool_param_wf ->
    pools_model_wf cycle ps ->
    forall b, pool_model_wf cycle (net_lookup_bakers b ps).
Proof.
  intros cycle ps Hcyc Hpwf Hwf b. induction ps as [|[k s] rest IH].
  - simpl. apply initial_model_wf; [exact Hcyc | exact Hpwf].
  - simpl. inversion Hwf as [|? ? Hh Hr]; subst. simpl in Hh.
    destruct (address_eqb k b).
    + exact Hh.
    + apply IH. exact Hr.
Qed.

Lemma network_model_wf_lookup :
  forall n b,
    network_model_wf n ->
    pool_model_wf (current_cycle n) (net_lookup b n).
Proof.
  intros n b [Hcyc [Hpwf [Hps _]]]. unfold net_lookup.
  apply pools_model_wf_lookup; assumption.
Qed.

(** [pools_model_wf] is preserved by [net_update_bakers]. *)
Lemma pools_model_wf_net_update_bakers :
  forall cycle b s ps,
    pools_model_wf cycle ps ->
    pool_model_wf cycle s ->
    pools_model_wf cycle (net_update_bakers b s ps).
Proof.
  intros cycle b s ps Hps Hs. induction ps as [|[k t] rest IH].
  - simpl. constructor; [exact Hs | constructor].
  - simpl. inversion Hps as [|? ? Hh Hr]; subst.
    destruct (address_eqb k b).
    + constructor; [exact Hs | exact Hr].
    + constructor; [exact Hh | apply IH; exact Hr].
Qed.

Lemma network_model_wf_update :
  forall n b s,
    network_model_wf n ->
    pool_model_wf (current_cycle n) s ->
    network_model_wf (net_update b s n).
Proof.
  intros n b s [Hcyc [Hpwf [Hps Hsel]]] Hs.
  unfold network_model_wf, net_update. simpl.
  split; [exact Hcyc|]. split; [exact Hpwf|]. split.
  - apply pools_model_wf_net_update_bakers; assumption.
  - exact Hsel.
Qed.

(* Network-level wrappers.
   Stage B (2026-05-01): do_reward_net keeps RightsDelay (used for snap-key
   read offset); do_global_tick keeps all 7 (RightsDelay/TolerableInactivity/
   G/L/W/K/E) — the L, W are now needed inside the fan-out for
   do_apply_limits_baker when computing the new snap_out. *)
Local Notation do_stake_net := (@NetworkStakingSpec.do_stake_net K).
Local Notation do_request_unstake_net := (@NetworkStakingSpec.do_request_unstake_net).
(* Path D (2026-05-01): do_reward_net no longer references RightsDelay (snap
   read at current_cycle, no offset).
   Phase 6.6.7 (2026-05-01): do_reward references W; abstraction G W K E. *)
Local Notation do_reward_net := (@NetworkStakingSpec.do_reward_net G K E).
(* Path G (2026-05-01): tick_all_bakers_with_sel + do_global_tick drop L
   from their section abstractions because the snap-write moved from
   do_apply_limits (which uses L W) to snap_value (no section vars).
   Phase 6.6.7 (2026-05-01): tick path now references W via apply_reward;
   abstraction RightsDelay TolerableInactivity G W K E. *)
Local Notation do_global_tick :=
  (@NetworkStakingSpec.do_global_tick RightsDelay TolerableInactivity G L W K E).
Local Notation do_denounce_net := (@NetworkStakingSpec.do_denounce_net R P p_db N).
Local Notation do_finalize_net := (@NetworkStakingSpec.do_finalize_net D R Sp).
Local Notation do_change_delegate_net := (@NetworkStakingSpec.do_change_delegate_net).

(* =========================================================================
   § Per-baker model_wf lifts
   ========================================================================= *)

Lemma do_stake_net_model_wf :
  forall n b caller delta n',
    network_model_wf n ->
    do_stake_net b caller delta n = Some n' ->
    network_model_wf n'.
Proof.
  intros n b caller delta n' Hwf Hop.
  unfold NetworkStakingSpec.do_stake_net in Hop.
  destruct (do_stake_baker b caller delta (net_lookup b n)) as [s'|] eqn:Hp;
    [|discriminate].
  injection Hop as <-.
  apply network_model_wf_update; [exact Hwf|].
  pose proof (network_model_wf_lookup n b Hwf) as Hb.
  eapply do_stake_model_wf; [exact Hb | exact Hp].
Qed.

Lemma do_request_unstake_net_model_wf :
  forall n b caller tau n',
    network_model_wf n ->
    do_request_unstake_net b caller tau n = Some n' ->
    network_model_wf n'.
Proof.
  intros n b caller tau n' Hwf Hop.
  unfold NetworkStakingSpec.do_request_unstake_net in Hop.
  destruct (do_request_unstake_baker b caller tau (current_cycle n) (net_lookup b n))
    as [s'|] eqn:Hp; [|discriminate].
  injection Hop as <-.
  apply network_model_wf_update; [exact Hwf|].
  pose proof (network_model_wf_lookup n b Hwf) as Hb.
  eapply do_request_unstake_model_wf; [exact Hb | exact Hp].
Qed.

(** Stage B (2026-05-01): do_reward_net body resolves snap from
    net_selection at read-time key cycle - (RightsDelay - 1).  Snap nonneg
    follows from the [net_selection_wf] component of [network_model_wf]. *)
Lemma do_reward_net_model_wf :
  forall n b rho n',
    network_model_wf n ->
    do_reward_net b rho n = Some n' ->
    network_model_wf n'.
Proof.
  intros n b rho n' Hwf Hop.
  unfold NetworkStakingSpec.do_reward_net in Hop.
  set (snap := cmap_pair_get (current_cycle n)
                             (NetworkStakingSpec.net_sel_lookup b n)) in *.
  destruct (do_reward_baker snap rho (net_lookup b n))
    as [s'|] eqn:Hp; [|discriminate].
  injection Hop as <-.
  pose proof (network_model_wf_lookup n b Hwf) as Hb.
  pose proof Hwf as Hwf'.
  destruct Hwf' as [_ [_ [_ Hsel]]].
  apply network_model_wf_update; [exact Hwf|].
  pose proof (NetworkStakingSpec.net_sel_lookup_nonneg
                b (current_cycle n) n Hsel)
    as [Hfr Hwdel]. fold snap in Hfr, Hwdel.
  (* F-44 closure (2026-05-08): post-reward state has stk_last_activity
     bumped; lift via model_wf_set_last_activity. *)
  apply ConsensusStakingModel.model_wf_set_last_activity.
  eapply do_reward_model_wf;
    [exact Hfr | exact Hwdel | exact Hb | exact Hp].
Qed.

Lemma do_denounce_net_model_wf :
  forall n b m level round mb rewarded n',
    network_model_wf n ->
    do_denounce_net b m level round mb rewarded n = Some n' ->
    network_model_wf n'.
Proof.
  intros n b m level round mb rewarded n' Hwf Hop.
  unfold NetworkStakingSpec.do_denounce_net in Hop.
  destruct (do_denounce_baker m level round mb (address_eqb b rewarded)
              (current_cycle n) (net_lookup b n))
    as [s'|] eqn:Hp; [|discriminate].
  injection Hop as <-.
  apply network_model_wf_update; [exact Hwf|].
  pose proof (network_model_wf_lookup n b Hwf) as Hb.
  eapply do_denounce_model_wf; [exact Hb | exact Hp].
Qed.

Lemma do_finalize_net_model_wf :
  forall n b staker c n',
    network_model_wf n ->
    do_finalize_net b staker c n = Some n' ->
    network_model_wf n'.
Proof.
  intros n b staker c n' Hwf Hop.
  unfold NetworkStakingSpec.do_finalize_net in Hop.
  destruct (do_finalize_baker staker c (current_cycle n) (net_lookup b n))
    as [s'|] eqn:Hp; [|discriminate].
  injection Hop as <-.
  apply network_model_wf_update; [exact Hwf|].
  pose proof (network_model_wf_lookup n b Hwf) as Hb.
  eapply do_finalize_model_wf; [exact Hb | exact Hp].
Qed.

Lemma do_change_delegate_net_model_wf :
  forall n b caller n',
    network_model_wf n ->
    do_change_delegate_net b caller n = Some n' ->
    network_model_wf n'.
Proof.
  intros n b caller n' Hwf Hop.
  unfold NetworkStakingSpec.do_change_delegate_net in Hop.
  destruct (do_change_delegate_baker caller (current_cycle n) (net_lookup b n))
    as [s'|] eqn:Hp; [|discriminate].
  injection Hop as <-.
  apply network_model_wf_update; [exact Hwf|].
  pose proof (network_model_wf_lookup n b Hwf) as Hb.
  eapply do_change_delegate_model_wf; [exact Hb | exact Hp].
Qed.

(** T9 — Findings F-22 + F-23 closure (2026-05-08).
    [do_register_consensus_update_net] only mutates [net_consensus],
    which has no [network_model_wf] clause; the existing four
    conjuncts (cycle nonneg, pool_param_wf, pools_model_wf,
    net_selection_wf) are preserved verbatim. *)
Lemma do_register_consensus_update_net_model_wf :
  forall delay b new_pkh n n',
    network_model_wf n ->
    do_register_consensus_update_net delay b new_pkh n = Some n' ->
    network_model_wf n'.
Proof.
  intros delay b new_pkh n n' Hwf Hop.
  unfold NetworkStakingSpec.do_register_consensus_update_net in Hop.
  injection Hop as <-.
  exact Hwf.
Qed.

(** T10 — Finding F-11 closure (2026-05-08).
    [do_denounce_batch_net] folds [do_denounce_baker] across entries,
    each step preserving [network_model_wf] via the existing
    [do_denounce_model_wf].  Helper lemma threads cycle invariance
    so the fold's recursive call sees the same cycle as its
    operation argument. *)
Lemma do_denounce_batch_baker_preserves_model :
  forall (m level round combined_n c : Z)
         (entries : list (address * Z * address))
         (n n' : network_state),
    network_model_wf n ->
    c = current_cycle n ->
    do_denounce_batch_baker m level round combined_n c entries n = Some n' ->
    network_model_wf n' /\ current_cycle n' = current_cycle n.
Proof.
  intros m level round combined_n c entries.
  induction entries as [|[[b _n_i] rewarded] rest IH];
    intros n n' Hwf Hc_eq Hop.
  - simpl in Hop. injection Hop as <-. split; [exact Hwf | reflexivity].
  - simpl in Hop. subst c.
    destruct (do_denounce_baker m level round (Double_attestation combined_n)
                               (address_eqb b rewarded)
                               (current_cycle n) (net_lookup b n))
      as [s'|] eqn:Hp; [|discriminate].
    pose proof (network_model_wf_lookup n b Hwf) as Hb_wf.
    assert (Hupd_wf : network_model_wf (net_update b s' n)).
    { apply network_model_wf_update; [exact Hwf|].
      eapply do_denounce_model_wf; [exact Hb_wf|exact Hp]. }
    assert (Hupd_cyc : current_cycle (net_update b s' n) = current_cycle n)
      by reflexivity.
    rewrite <- Hupd_cyc in Hop at 1.
    destruct (IH _ _ Hupd_wf eq_refl Hop) as [Hwf' Hcyc'].
    split; [exact Hwf' | rewrite Hcyc'; exact Hupd_cyc].
Qed.

Lemma do_denounce_batch_net_model_wf :
  forall (m level round : Z) (entries : list (address * Z * address))
         (n n' : network_state),
    network_model_wf n ->
    do_denounce_batch_net m level round entries n = Some n' ->
    network_model_wf n'.
Proof.
  intros m level round entries n n' Hwf Hop.
  unfold NetworkStakingSpec.do_denounce_batch_net in Hop.
  destruct (do_denounce_batch_baker_preserves_model
              m level round (NetworkStakingSpec.sum_rights_entries entries)
              (current_cycle n) entries n n' Hwf eq_refl Hop)
    as [Hwf' _].
  exact Hwf'.
Qed.

(* =========================================================================
   § Network-level tick: do_global_tick preserves network_model_wf

   Each baker's [model_wf] survives [tick_baker_cycle_end] at the same cycle
   (via [tick_baker_cycle_end_model_wf]); the network cycle bumps from
   [c] to [c+1].  The model_wf components other than [wf_state] don't
   depend on cycle, so they pass through unchanged.  The [wf_state]
   component is monotone in cycle (Spec lemma [wf_state_cycle_monotone]
   from [ConsensusStakingSpec]).
   ========================================================================= *)

(** Auxiliary: [model_wf cycle s] is monotone in cycle. *)
Lemma model_wf_cycle_monotone :
  forall c c' s,
    c <= c' ->
    pool_model_wf c s -> pool_model_wf c' s.
Proof.
  intros c c' s Hle [Hwf [Hpwf [Hbgt [Hcyc [Hhist [Hpend Hhle]]]]]].
  unfold ConsensusStakingModel.model_wf.
  refine (conj _ (conj Hpwf (conj Hbgt (conj _ (conj Hhist (conj Hpend Hhle)))))).
  - eapply ConsensusStakingSpec.wf_state_cycle_monotone; [exact Hle | exact Hwf].
  - lia.
Qed.

(** Stage B (2026-05-01): tick_all_bakers_with_sel preserves both pools_model_wf
    and net_selection_wf simultaneously.  Each per-baker tick reads snap from
    sel (with non-negativity from net_sel_lookup_nonneg) and produces a new
    state at the same cycle (via tick_baker_cycle_end_model_wf); the new
    snap_out from do_apply_limits_baker is non-negative via the corresponding
    Spec lemmas. *)
Lemma tick_all_bakers_with_sel_bakers_model_wf :
  forall consensus_rights_delay cycle rho ps sel ps' sel',
    0 <= cycle ->
    0 <= rho ->
    pool_param_wf ->
    pools_model_wf cycle ps ->
    NetworkStakingSpec.net_selection_wf sel ->
    NetworkStakingSpec.tick_all_bakers_with_sel
      RightsDelay TolerableInactivity G L W K E
      consensus_rights_delay cycle rho ps sel = Some (ps', sel') ->
    pools_model_wf cycle ps' /\ NetworkStakingSpec.net_selection_wf sel'.
Proof.
  intros consensus_rights_delay cycle rho ps.
  induction ps as [|[k s] rest IH];
    intros sel ps' sel' Hcyc Hrho Hpwf Hwf Hsel Hstep.
  - simpl in Hstep. injection Hstep as <- <-. split; [constructor | exact Hsel].
  - simpl in Hstep.
    set (snap_in :=
      cmap_pair_get cycle
                    (NetworkStakingSpec.net_sel_lookup_entries k sel)) in *.
    destruct (tick_baker_cycle_end_baker snap_in cycle rho s) as [s'|] eqn:Hps;
      [|discriminate].
    (* Path G (2026-05-01): snap_out is snap_value (uncapped), not
       do_apply_limits (capped/W-divided baking-power form). *)
    set (snap_out := ConsensusStakingSpec.snap_value G L W K s') in *.
    set (inner := NetworkStakingSpec.net_sel_lookup_entries k sel) in *.
    set (inner' :=
      cmap_pair_set (cycle + 1 + consensus_rights_delay) snap_out inner) in *.
    set (sel'' := NetworkStakingSpec.net_sel_update_entries k inner' sel) in *.
    destruct (NetworkStakingSpec.tick_all_bakers_with_sel
                RightsDelay TolerableInactivity G L W K E
                consensus_rights_delay cycle rho rest sel'')
      as [[rest'' sel'''']|] eqn:Hrec; [|discriminate].
    injection Hstep as <- <-.
    inversion Hwf as [|? ? Hh Hr]; subst.
    simpl in Hh.
    assert (Hsnap_nn : 0 <= fst snap_in /\ 0 <= snd snap_in).
    { unfold snap_in. apply ConsensusStakingSpec.cmap_pair_get_nonneg.
      apply (NetworkStakingSpec.net_sel_lookup_wf k _ Hsel). }
    destruct Hsnap_nn as [Hfr Hwdel].
    assert (Hwf_s' : pool_model_wf cycle s').
    { eapply tick_baker_cycle_end_model_wf;
        [exact Hfr | exact Hwdel | exact Hh | exact Hps]. }
    assert (Hsnap_out_nn : 0 <= fst snap_out /\ 0 <= snd snap_out).
    { unfold snap_out.
      destruct Hwf_s' as [Hwfs'_state [Hpwf'_baker _]].
      split.
      (* Finding 7j (2026-05-05): full 12 section vars closed over
         (param_wf dependency); leading [0] = anon Z slot from
         [K_eff] Let-binding leak. *)
      - apply (ConsensusStakingSpec.snap_value_fst_nonneg
          D R Sp RightsDelay TolerableInactivity G L W K E P p_db
          0 cycle s' Hpwf'_baker Hwfs'_state).
      - apply (ConsensusStakingSpec.snap_value_snd_nonneg
          D R Sp RightsDelay TolerableInactivity G L W K E P p_db
          0 cycle s' Hpwf'_baker Hwfs'_state). }
    destruct Hsnap_out_nn as [Hfo Hso].
    assert (Hsel''_wf : NetworkStakingSpec.net_selection_wf sel'').
    { unfold sel''. apply NetworkStakingSpec.net_sel_update_entries_wf; [| exact Hsel].
      unfold inner'. apply ConsensusStakingSpec.Forall_cmap_pair_set;
        [exact Hfo | exact Hso |].
      unfold inner. apply (NetworkStakingSpec.net_sel_lookup_wf k _ Hsel). }
    destruct (IH sel'' rest'' sel'''' Hcyc Hrho Hpwf Hr Hsel''_wf Hrec)
      as [Hps_rec Hsel_rec].
    split.
    + constructor; [simpl; exact Hwf_s' | exact Hps_rec].
    + exact Hsel_rec.
Qed.

Lemma do_global_tick_net_model_wf :
  forall consensus_rights_delay n rho n',
    network_model_wf n ->
    do_global_tick consensus_rights_delay rho n = Some n' ->
    network_model_wf n'.
Proof.
  intros consensus_rights_delay n rho n' Hwf Hop.
  unfold NetworkStakingSpec.do_global_tick in Hop.
  destruct (Z.ltb rho 0) eqn:Hrho; [discriminate|].
  apply Z.ltb_ge in Hrho.
  destruct (NetworkStakingSpec.tick_all_bakers_with_sel
              RightsDelay TolerableInactivity G L W K E
              consensus_rights_delay
              (current_cycle n) rho (bakers n) (net_selection n))
    as [[ps' sel']|] eqn:Htick; [|discriminate].
  injection Hop as <-.
  destruct Hwf as [Hcyc [Hpwf [Hps Hselpre]]].
  pose proof (tick_all_bakers_with_sel_bakers_model_wf
                consensus_rights_delay
                (current_cycle n) rho (bakers n) (net_selection n) ps' sel'
                Hcyc Hrho Hpwf Hps Hselpre Htick) as [Hppost Hselpost].
  unfold network_model_wf, pools_model_wf in *. simpl.
  split; [lia|]. split; [exact Hpwf|]. split.
  - eapply Forall_impl; [| exact Hppost].
    intros [b s] Hbs. simpl in Hbs |- *.
    eapply model_wf_cycle_monotone; [| exact Hbs]. lia.
  - exact Hselpost.
Qed.

End NetworkStakingModel.
