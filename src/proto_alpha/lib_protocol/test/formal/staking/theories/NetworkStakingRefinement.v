(** NetworkStakingRefinement — Layer 3.5: Multi-baker forward simulation.

    Lifts the per-baker forward simulation from
    [ConsensusStakingRefinement] to the network state of
    [NetworkStakingSpec] / [NetworkStakingModel].

    α_net = identity (both layers share the same [network_state] type;
    Layer 2 [network_model_wf] is a strict refinement of Layer 1
    [network_wf]).  Each per-baker transition lift is a one-line
    composition of the per-baker simulation step (which is itself
    [model_to_spec ∘ do_*_model_wf]) with the network update
    machinery, equivalently expressed by chaining the network
    versions:
      do_*_net_model_wf : network_model_wf n → ... → network_model_wf n'
      model_to_spec_net : network_model_wf n → network_wf n.

    Stage A+C (2026-04-30): the per-baker [do_tick_cycle_net] is replaced
    by the network-level [do_global_tick]; the simulation entry for
    cycle-end transitions is therefore renamed from
    [sim_step_do_tick_cycle_net] → [sim_step_do_global_tick]. *)

From Stdlib Require Import ZArith List Bool Lia.
Import ListNotations.
Open Scope Z_scope.

Require Import StakingSpec.StakingTypes.
Require Import StakingSpec.Shares.
Require Import StakingSpec.ConsensusStakingSpec.
Require Import StakingSpec.ConsensusStakingModel.
Require Import StakingSpec.ConsensusStakingRefinement.
Require Import StakingSpec.NetworkStakingSpec.
Require Import StakingSpec.NetworkStakingModel.

Section NetworkStakingRefinement.

Variable D R Sp RightsDelay TolerableInactivity : Z.
Variable G L W : Z.
Variable K E : Z.
Variable P p_db N : Z.

Local Notation pool_model_wf := (@ConsensusStakingModel.model_wf
  D R Sp RightsDelay TolerableInactivity G L W K E P p_db).

Local Notation do_stake_net := (@NetworkStakingSpec.do_stake_net K).
Local Notation do_request_unstake_net := (@NetworkStakingSpec.do_request_unstake_net).
(* Path D (2026-05-01): RightsDelay drops from do_reward_net's abstraction. *)
Local Notation do_reward_net := (@NetworkStakingSpec.do_reward_net G K E).
(* Path G (2026-05-01): drops L W from do_global_tick's abstraction.
   Finding 7j (2026-05-05): L re-added since snap_value (called inside
   tick_all_bakers_with_sel) now references L for the over-delegation cap. *)
Local Notation do_global_tick :=
  (@NetworkStakingSpec.do_global_tick RightsDelay TolerableInactivity G L W K E).
(* Note: do_global_tick still references W via tick_all_bakers_with_sel which
   computes snap_value (now W-dependent). *)
Local Notation do_denounce_net := (@NetworkStakingSpec.do_denounce_net R P p_db N).
Local Notation do_finalize_net := (@NetworkStakingSpec.do_finalize_net D R Sp).
Local Notation do_change_delegate_net := (@NetworkStakingSpec.do_change_delegate_net).
(* F-22 + F-23 closure (2026-05-08): the transition body uses no
   section vars (only mutates net_consensus), so the qualified name
   takes the 4 explicit args directly. *)
Local Notation do_register_consensus_update_net :=
  NetworkStakingSpec.do_register_consensus_update_net.
(* F-11 closure (2026-05-08): inherits R P p_db N (same as do_denounce_net,
   via the per-baker do_denounce_baker fold). *)
Local Notation do_denounce_batch_net :=
  (@NetworkStakingSpec.do_denounce_batch_net R P p_db N).

Local Notation network_wf := NetworkStakingSpec.network_wf.
Local Notation network_model_wf := (@NetworkStakingModel.network_model_wf
  D R Sp RightsDelay TolerableInactivity G L W K E P p_db).

(* Per-baker network model_wf lifts (proved in NetworkStakingModel). *)
Local Notation do_stake_net_model_wf := (@NetworkStakingModel.do_stake_net_model_wf
  D R Sp RightsDelay TolerableInactivity G L W K E P p_db N).
Local Notation do_request_unstake_net_model_wf := (@NetworkStakingModel.do_request_unstake_net_model_wf
  D R Sp RightsDelay TolerableInactivity G L W K E P p_db N).
Local Notation do_reward_net_model_wf := (@NetworkStakingModel.do_reward_net_model_wf
  D R Sp RightsDelay TolerableInactivity G L W K E P p_db N).
Local Notation do_global_tick_net_model_wf := (@NetworkStakingModel.do_global_tick_net_model_wf
  D R Sp RightsDelay TolerableInactivity G L W K E P p_db N).
Local Notation do_denounce_net_model_wf := (@NetworkStakingModel.do_denounce_net_model_wf
  D R Sp RightsDelay TolerableInactivity G L W K E P p_db N).
Local Notation do_finalize_net_model_wf := (@NetworkStakingModel.do_finalize_net_model_wf
  D R Sp RightsDelay TolerableInactivity G L W K E P p_db N).
Local Notation do_change_delegate_net_model_wf := (@NetworkStakingModel.do_change_delegate_net_model_wf
  D R Sp RightsDelay TolerableInactivity G L W K E P p_db N).

(* =========================================================================
   § Abstraction function (network level)

   α_net = identity: both layers share the [network_state] type.
   ========================================================================= *)

Definition alpha_net (n : network_state) : network_state := n.

(* =========================================================================
   § Layer inclusion: network_model_wf ⊆ network_wf

   Stage A+C (2026-04-30): both invariants are now [Forall]-based over the
   baker list (plus a [0 <= current_cycle] component).  The lift is per-baker
   [pool_model_wf cycle s → wf_state cycle s] from
   [ConsensusStakingRefinement.model_to_spec], wrapped in [Forall_impl].
   ========================================================================= *)

Lemma model_to_spec_net :
  forall n, network_model_wf n -> network_wf n.
Proof.
  intros n [Hcyc [_ [Hps Hsel]]].
  unfold NetworkStakingSpec.network_wf, NetworkStakingSpec.pools_wf.
  repeat split; [exact Hcyc | | exact Hsel].
  unfold NetworkStakingModel.pools_model_wf in Hps.
  eapply Forall_impl; [| exact Hps].
  intros [b s] H. simpl in H |- *.
  exact (proj1 H).
Qed.

(* =========================================================================
   § Simulation step lemmas (per-baker, T1–T7)

   Each is the composition of [model_to_spec_net] with the network-level
   [do_*_net_model_wf] from NetworkStakingModel.
   ========================================================================= *)

Lemma sim_step_do_stake_net :
  forall b caller delta n n',
    network_model_wf n ->
    do_stake_net b caller delta n = Some n' ->
    network_wf n'.
Proof.
  intros b caller delta n n' Hm Hop.
  apply model_to_spec_net.
  eapply do_stake_net_model_wf; [exact Hm|exact Hop].
Qed.

Lemma sim_step_do_request_unstake_net :
  forall b caller tau n n',
    network_model_wf n ->
    do_request_unstake_net b caller tau n = Some n' ->
    network_wf n'.
Proof.
  intros b caller tau n n' Hm Hop.
  apply model_to_spec_net.
  eapply do_request_unstake_net_model_wf; [exact Hm|exact Hop].
Qed.

Lemma sim_step_do_reward_net :
  forall b rho n n',
    network_model_wf n ->
    do_reward_net b rho n = Some n' ->
    network_wf n'.
Proof.
  intros b rho n n' Hm Hop.
  apply model_to_spec_net.
  eapply do_reward_net_model_wf; [exact Hm|exact Hop].
Qed.

(** T4 (network-level): renamed from [sim_step_do_tick_cycle_net].
    Phase 6.6.7 (2026-05-01): [consensus_rights_delay] threaded as
    explicit param. *)
Lemma sim_step_do_global_tick :
  forall consensus_rights_delay rho n n',
    network_model_wf n ->
    do_global_tick consensus_rights_delay rho n = Some n' ->
    network_wf n'.
Proof.
  intros consensus_rights_delay rho n n' Hm Hop.
  apply model_to_spec_net.
  eapply do_global_tick_net_model_wf; [exact Hm|exact Hop].
Qed.

Lemma sim_step_do_denounce_net :
  forall b m level round mb rewarded n n',
    network_model_wf n ->
    do_denounce_net b m level round mb rewarded n = Some n' ->
    network_wf n'.
Proof.
  intros b m level round mb rewarded n n' Hm Hop.
  apply model_to_spec_net.
  eapply do_denounce_net_model_wf; [exact Hm|exact Hop].
Qed.

Lemma sim_step_do_finalize_net :
  forall b staker c n n',
    network_model_wf n ->
    do_finalize_net b staker c n = Some n' ->
    network_wf n'.
Proof.
  intros b staker c n n' Hm Hop.
  apply model_to_spec_net.
  eapply do_finalize_net_model_wf; [exact Hm|exact Hop].
Qed.

Lemma sim_step_do_change_delegate_net :
  forall b caller n n',
    network_model_wf n ->
    do_change_delegate_net b caller n = Some n' ->
    network_wf n'.
Proof.
  intros b caller n n' Hm Hop.
  apply model_to_spec_net.
  eapply do_change_delegate_net_model_wf; [exact Hm|exact Hop].
Qed.

(** T9 sim — Findings F-22 + F-23 closure (2026-05-08): consensus
    key rotation transition.  Trivial via
    [do_register_consensus_update_net_model_wf] (the transition
    only mutates [net_consensus] which has no wf clause). *)
Lemma sim_step_do_register_consensus_update_net :
  forall delay b new_pkh n n',
    network_model_wf n ->
    do_register_consensus_update_net delay b new_pkh n = Some n' ->
    network_wf n'.
Proof.
  intros delay b new_pkh n n' Hm Hop.
  apply model_to_spec_net.
  eapply NetworkStakingModel.do_register_consensus_update_net_model_wf;
    [exact Hm|exact Hop].
Qed.

(** T10 sim — Finding F-11 closure (2026-05-08): batched
    denunciation transition.  Reduces to
    [do_denounce_batch_net_model_wf] which inducts on the entries
    list, threading network_model_wf through each per-baker
    [do_denounce_baker] step. *)
Lemma sim_step_do_denounce_batch_net :
  forall (m level round : Z) (entries : list (address * Z * address))
         (n n' : network_state),
    network_model_wf n ->
    do_denounce_batch_net m level round entries n = Some n' ->
    network_wf n'.
Proof.
  intros m level round entries n n' Hm Hop.
  apply model_to_spec_net.
  eapply NetworkStakingModel.do_denounce_batch_net_model_wf;
    [exact Hm|exact Hop].
Qed.

(* =========================================================================
   § Summary simulation record
   ========================================================================= *)

Record network_simulation_holds : Prop := {
  net_sim_layer_incl : forall n, network_model_wf n -> network_wf n;
  net_sim_T1 : forall b caller delta n n',
                 network_model_wf n -> do_stake_net b caller delta n = Some n' ->
                 network_wf n';
  net_sim_T2 : forall b caller tau n n',
                 network_model_wf n -> do_request_unstake_net b caller tau n = Some n' ->
                 network_wf n';
  net_sim_T3 : forall b rho n n',
                 network_model_wf n -> do_reward_net b rho n = Some n' ->
                 network_wf n';
  net_sim_T4 : forall consensus_rights_delay rho n n',
                 network_model_wf n ->
                 do_global_tick consensus_rights_delay rho n = Some n' ->
                 network_wf n';
  net_sim_T5 : forall b m level round mb rewarded n n',
                 network_model_wf n ->
                 do_denounce_net b m level round mb rewarded n = Some n' ->
                 network_wf n';
  net_sim_T6 : forall b staker c n n',
                 network_model_wf n -> do_finalize_net b staker c n = Some n' ->
                 network_wf n';
  net_sim_T7 : forall b caller n n',
                 network_model_wf n -> do_change_delegate_net b caller n = Some n' ->
                 network_wf n';
  (* F-22 + F-23 closure (2026-05-08): consensus key rotation. *)
  net_sim_T9 : forall delay b new_pkh n n',
                 network_model_wf n ->
                 do_register_consensus_update_net delay b new_pkh n = Some n' ->
                 network_wf n';
  (* F-11 closure (2026-05-08): batched denunciation. *)
  net_sim_T10 : forall (m level round : Z)
                       (entries : list (address * Z * address))
                       (n n' : network_state),
                  network_model_wf n ->
                  do_denounce_batch_net m level round entries n = Some n' ->
                  network_wf n';
}.

Theorem staking_network_simulation : network_simulation_holds.
Proof.
  refine {|
    net_sim_layer_incl := model_to_spec_net;
    net_sim_T1 := sim_step_do_stake_net;
    net_sim_T2 := sim_step_do_request_unstake_net;
    net_sim_T3 := sim_step_do_reward_net;
    net_sim_T4 := sim_step_do_global_tick;
    net_sim_T5 := sim_step_do_denounce_net;
    net_sim_T6 := sim_step_do_finalize_net;
    net_sim_T7 := sim_step_do_change_delegate_net;
    net_sim_T9 := sim_step_do_register_consensus_update_net;
    net_sim_T10 := sim_step_do_denounce_batch_net;
  |}.
Qed.

End NetworkStakingRefinement.
