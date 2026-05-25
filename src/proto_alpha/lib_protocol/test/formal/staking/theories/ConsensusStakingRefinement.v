(** ConsensusStakingRefinement — Layer 3: Forward simulation.

    Connects ConsensusStakingModel (Layer 2) to ConsensusStakingSpec (Layer 1).

    Since both layers share the same [staking_state] type and the same
    transition functions, the abstraction function α is the identity.
    The simulation diagram is:

      model_wf cycle σ  ---do_T--->  model_wf cycle σ'
           |                              |
           α (= id)                       α (= id)
           |                              |
           v                              v
      wf_state cycle σ  ---do_T--->  wf_state cycle σ'

    Stage A+C (2026-04-30): both [wf_state] and [model_wf] are now
    parameterized by the network-supplied [cycle : Z], and every transition
    threads [cycle] explicitly.  [do_tick_cycle] is renamed to
    [tick_baker_cycle_end] (no internal cycle bump — the network-level
    [do_global_tick] in [NetworkStakingSpec] does that).

    Each simulation step follows immediately from:
      [do_T_model_wf] (Layer 2) + [model_wf_impl_wf] (first projection).

    Note on parameter counts: ConsensusStakingModel's section declares 13 Z
    variables (D R Sp RightsDelay TolerableInactivity G L W K E P p_db N).
    Section abstraction prepends those (or the subset referenced) to each
    exported lemma.  We supply leading underscores below and let Coq infer
    them by unification with the [model_wf] hypothesis. *)

From Stdlib Require Import ZArith List Bool Lia.
Import ListNotations.
Open Scope Z_scope.
Open Scope bool_scope.

Require Import StakingSpec.StakingTypes.
Require Import StakingSpec.Shares.
Require Import StakingSpec.ConsensusStakingSpec.
Require Import StakingSpec.ConsensusStakingModel.

Section ConsensusStakingRefinement.

(** Same protocol parameters as Spec and Model. *)
Variable D R Sp RightsDelay TolerableInactivity : Z.
Variable G L W : Z.
Variable K E : Z.
Variable P p_db N : Z.

(** Transparent abbreviations: spec transition functions with section vars
    pre-applied, matching the Model's Local Notations exactly. *)
Local Notation do_stake             := (@ConsensusStakingSpec.do_stake K).
Local Notation do_request_unstake   := (@ConsensusStakingSpec.do_request_unstake).
(* Stage B (2026-05-01): do_reward / apply_reward / do_reward_split take snap
   directly — the cycle/RightsDelay-based cmap_pair_get lookup moved to the
   network-level wrapper.  RightsDelay drops from do_reward's section
   abstraction; L and W drop from tick_baker_cycle_end (snap_pair write
   removed). *)
(* Phase 6.6.7 (2026-05-01): do_reward references W for the
   [to_spendable / W] credit; abstraction order is G W K E. *)
Local Notation do_reward            := (@ConsensusStakingSpec.do_reward G K E).
Local Notation tick_baker_cycle_end  := (@ConsensusStakingSpec.tick_baker_cycle_end RightsDelay TolerableInactivity G K E).
Local Notation do_denounce          := (@ConsensusStakingSpec.do_denounce R P p_db N).
Local Notation do_finalize          := (@ConsensusStakingSpec.do_finalize D R Sp).
Local Notation do_change_delegate   := (@ConsensusStakingSpec.do_change_delegate).
Local Notation apply_one_pending    := (@ConsensusStakingSpec.apply_one_pending G K).

(** [model_wf] with section vars pre-applied. *)
Local Notation model_wf :=
  (@ConsensusStakingModel.model_wf D R Sp RightsDelay TolerableInactivity G L W K E P p_db).

(* =========================================================================
   § Abstraction function
   ========================================================================= *)

(** α = identity: both layers use the same [staking_state] type. *)
Definition alpha (sigma : staking_state) : staking_state := sigma.

(* =========================================================================
   § Layer inclusion: model_wf ⊆ wf_state
   ========================================================================= *)

(** Every state satisfying [model_wf cycle] also satisfies [wf_state cycle]. *)
Lemma model_to_spec : forall cycle sigma,
  model_wf cycle sigma -> wf_state cycle sigma.
Proof. intros cycle sigma [H _]. exact H. Qed.

(* =========================================================================
   § Simulation step lemmas  (T1–T7, apply_one_pending)
   ========================================================================= *)

(** Section-var counts (from [Check] on the post-Stage-A+C Model.vo):
    most lemmas have 12 named section vars + 1 anonymous [Z] (a Let-binding
    leak — likely [K_eff] or [T_thrs] — that lia/nia generalize during
    section closure).  The anonymous [Z] is unconstrained by [model_wf]'s
    type, so we pass [0] for it.  [do_denounce_model_wf] has 13 named (all
    of [D R Sp RightsDelay TolerableInactivity G L W K E P p_db N]), no
    anonymous slot. *)

(** T1: Stake — simulation step. *)
Lemma sim_step_do_stake : forall cycle del cal delta sigma sigma',
  model_wf cycle sigma ->
  do_stake del cal delta sigma = Some sigma' ->
  wf_state cycle sigma'.
Proof.
  intros cycle del cal delta sigma sigma' Hm Hstep.
  apply model_to_spec with (cycle := cycle).
  exact (ConsensusStakingModel.do_stake_model_wf
           _ _ _ _ _ _ _ _ _ _ _ _ 0
           cycle del cal delta sigma sigma' Hm Hstep).
Qed.

(** T2: Request-unstake — simulation step. *)
Lemma sim_step_do_request_unstake : forall cycle del cal tau sigma sigma',
  model_wf cycle sigma ->
  do_request_unstake del cal tau cycle sigma = Some sigma' ->
  wf_state cycle sigma'.
Proof.
  intros cycle del cal tau sigma sigma' Hm Hstep.
  apply model_to_spec with (cycle := cycle).
  exact (ConsensusStakingModel.do_request_unstake_model_wf
           _ _ _ _ _ _ _ _ _ _ _ _ 0
           cycle del cal tau sigma sigma' Hm Hstep).
Qed.

(** T3: Reward — simulation step.
    Stage B (2026-05-01): takes [snap : Z*Z] explicitly along with
    pre-resolved nonneg hypotheses on its components. *)
Lemma sim_step_do_reward : forall cycle snap rho sigma sigma',
  0 <= fst snap -> 0 <= snd snap ->
  model_wf cycle sigma ->
  do_reward snap rho sigma = Some sigma' ->
  wf_state cycle sigma'.
Proof.
  intros cycle snap rho sigma sigma' Hfr Hwdel Hm Hstep.
  apply model_to_spec with (cycle := cycle).
  exact (ConsensusStakingModel.do_reward_model_wf
           _ _ _ _ _ _ _ _ _ _ _ _ 0
           cycle snap rho sigma sigma' Hfr Hwdel Hm Hstep).
Qed.

(** T4: Tick-pool-cycle-end — simulation step.
    Renamed from [sim_step_do_tick_cycle] (Stage A+C, 2026-04-30); the
    network-level cycle bump now lives in [NetworkStakingSpec.do_global_tick].
    Stage B (2026-05-01): takes snap explicitly. *)
Lemma sim_step_tick_baker_cycle_end : forall cycle snap rho sigma sigma',
  0 <= fst snap -> 0 <= snd snap ->
  model_wf cycle sigma ->
  tick_baker_cycle_end snap cycle rho sigma = Some sigma' ->
  wf_state cycle sigma'.
Proof.
  intros cycle snap rho sigma sigma' Hfr Hwdel Hm Hstep.
  apply model_to_spec with (cycle := cycle).
  exact (ConsensusStakingModel.tick_baker_cycle_end_model_wf
           _ _ _ _ _ _ _ _ _ _ _ _ 0
           cycle snap rho sigma sigma' Hfr Hwdel Hm Hstep).
Qed.

(** T5: Denounce — simulation step.  13 named section vars (D…N), no
    anonymous slot. *)
Lemma sim_step_do_denounce : forall cycle m level round mb is_self sigma sigma',
  model_wf cycle sigma ->
  do_denounce m level round mb is_self cycle sigma = Some sigma' ->
  wf_state cycle sigma'.
Proof.
  intros cycle m level round mb is_self sigma sigma' Hm Hstep.
  apply model_to_spec with (cycle := cycle).
  exact (ConsensusStakingModel.do_denounce_model_wf
           _ _ _ _ _ _ _ _ _ _ _ _ _
           cycle m level round mb is_self sigma sigma' Hm Hstep).
Qed.

(** T6: Finalize — simulation step. *)
Lemma sim_step_do_finalize : forall cycle staker c sigma sigma',
  model_wf cycle sigma ->
  do_finalize staker c cycle sigma = Some sigma' ->
  wf_state cycle sigma'.
Proof.
  intros cycle staker c sigma sigma' Hm Hstep.
  apply model_to_spec with (cycle := cycle).
  exact (ConsensusStakingModel.do_finalize_model_wf
           _ _ _ _ _ _ _ _ _ _ _ _ 0
           cycle staker c sigma sigma' Hm Hstep).
Qed.

(** T7: Change-delegate — simulation step. *)
Lemma sim_step_do_change_delegate : forall cycle caller sigma sigma',
  model_wf cycle sigma ->
  do_change_delegate caller cycle sigma = Some sigma' ->
  wf_state cycle sigma'.
Proof.
  intros cycle caller sigma sigma' Hm Hstep.
  apply model_to_spec with (cycle := cycle).
  exact (ConsensusStakingModel.do_change_delegate_model_wf
           _ _ _ _ _ _ _ _ _ _ _ _ 0
           cycle caller sigma sigma' Hm Hstep).
Qed.

(** Pending-slash application — simulation step.
    apply_one_pending always succeeds (returns staking_state, not option).
    [apply_one_pending_model_wf] requires [0 <= fst (snd mp)] (the
    slash percent component of the [(cycle, (pct, is_self))] triple)
    as an explicit hypothesis; the conclusion embeds the result
    directly. *)
Lemma sim_step_apply_one_pending : forall cycle mp sigma sigma',
  model_wf cycle sigma ->
  0 <= fst (snd mp) ->
  apply_one_pending sigma mp = sigma' ->
  wf_state cycle sigma'.
Proof.
  intros cycle mp sigma sigma' Hm H_nn Heq.
  apply model_to_spec with (cycle := cycle).
  subst sigma'.
  exact (ConsensusStakingModel.apply_one_pending_model_wf
           _ _ _ _ _ _ _ _ _ _ _ _ 0
           cycle sigma mp Hm H_nn).
Qed.

(* =========================================================================
   § Summary simulation theorem
   ========================================================================= *)

(** Collected: the Layer 2 → Layer 1 forward simulation for all transitions.
    For each T, a [model_wf cycle] pre-state and a successful transition step
    guarantee a [wf_state cycle] post-state — and the transition function is
    the same object in both layers (α = id). *)
Record simulation_holds : Prop := {
  sim_layer_incl : forall cycle sigma, model_wf cycle sigma -> wf_state cycle sigma;
  sim_T1  : forall cycle del cal delta sigma sigma',
              model_wf cycle sigma -> do_stake del cal delta sigma = Some sigma' ->
              wf_state cycle sigma';
  sim_T2  : forall cycle del cal tau sigma sigma',
              model_wf cycle sigma -> do_request_unstake del cal tau cycle sigma = Some sigma' ->
              wf_state cycle sigma';
  sim_T3  : forall cycle snap rho sigma sigma',
              0 <= fst snap -> 0 <= snd snap ->
              model_wf cycle sigma -> do_reward snap rho sigma = Some sigma' ->
              wf_state cycle sigma';
  sim_T4  : forall cycle snap rho sigma sigma',
              0 <= fst snap -> 0 <= snd snap ->
              model_wf cycle sigma -> tick_baker_cycle_end snap cycle rho sigma = Some sigma' ->
              wf_state cycle sigma';
  sim_T5  : forall cycle m level round mb is_self sigma sigma',
              model_wf cycle sigma ->
              do_denounce m level round mb is_self cycle sigma = Some sigma' ->
              wf_state cycle sigma';
  sim_T6  : forall cycle staker c sigma sigma',
              model_wf cycle sigma -> do_finalize staker c cycle sigma = Some sigma' ->
              wf_state cycle sigma';
  sim_T7  : forall cycle caller sigma sigma',
              model_wf cycle sigma -> do_change_delegate caller cycle sigma = Some sigma' ->
              wf_state cycle sigma';
  sim_pend : forall cycle mp sigma sigma',
              model_wf cycle sigma -> 0 <= fst (snd mp) ->
              apply_one_pending sigma mp = sigma' ->
              wf_state cycle sigma';
}.

Theorem staking_simulation : simulation_holds.
Proof.
  refine {|
    sim_layer_incl := model_to_spec;
    sim_T1   := sim_step_do_stake;
    sim_T2   := sim_step_do_request_unstake;
    sim_T3   := sim_step_do_reward;
    sim_T4   := sim_step_tick_baker_cycle_end;
    sim_T5   := sim_step_do_denounce;
    sim_T6   := sim_step_do_finalize;
    sim_T7   := sim_step_do_change_delegate;
    sim_pend := sim_step_apply_one_pending;
  |}.
Qed.

End ConsensusStakingRefinement.
