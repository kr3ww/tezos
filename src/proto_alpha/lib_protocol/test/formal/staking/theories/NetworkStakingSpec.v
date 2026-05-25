(** NetworkStakingSpec — Layer 1.5: Multi-baker wrapper.

    The proto_alpha protocol manages SEVERAL active bakers in parallel.
    Each pool runs the per-baker transitions T1–T7 of
    [ConsensusStakingSpec] independently — bakers are isolated at the
    staking layer; cross-baker semantics belongs to one layer up
    (consensus rights / adaptive issuance), which we deliberately do
    not model here.

    Stage A+C (2026-04-30): the [stk_cycle] field has been lifted from
    each per-baker [staking_state] to a single network-level
    [current_cycle : Z] on the new [network_state] record.
    [do_tick_cycle_net] (per-baker tick that bumped one baker's cycle)
    is replaced by [do_global_tick] which bumps the network cycle and
    fans the per-baker [tick_baker_cycle_end] across all bakers at once,
    matching proto_alpha's [Stake_distribution.snapshot_at_cycle_end]
    that updates every active delegate's [Stake_repr.t] together at
    cycle_end.

    What this file provides:

    - [network_state] is a record of [bakers : list (address * staking_state)]
      and [current_cycle : Z].
    - Per-baker transition wrappers ([do_stake_net] etc.) thread
      [current_cycle n] into the per-baker transitions.
    - [do_global_tick rho n] is the network-level cycle-end transition.
    - [network_wf n] = [0 <= current_cycle n] AND
      [forall b, wf_state (current_cycle n) (net_lookup b n)].
    - Per-baker wf lemmas from [ConsensusStakingSpec] lift to per-baker
      [do_*_net_wf] lemmas via [network_wf_update].

    Network-level invariants (e.g. baking rights proportional to
    stake, supply equilibrium) are NOT specified here; they live at
    the consensus / adaptive-issuance layer.  The point of this
    wrapper is to STATE that the world has multiple bakers so the
    existing per-baker conformance is not implicitly assuming a
    single-baker universe. *)

From Stdlib Require Import ZArith List Bool Lia.
Import ListNotations.
Open Scope Z_scope.

Require Import StakingSpec.StakingTypes.
Require Import StakingSpec.Shares.
Require Import StakingSpec.ConsensusStakingSpec.
Require Import StakingSpec.ConsensusStakingModel.

(* =========================================================================
   § Network state — outside the section: type doesn't depend on
     section variables.

   Stage A+C (2026-04-30): record-with-cycle replaces a bare list.
   The lifted [current_cycle] is the single source of truth for "the
   network's current consensus cycle"; each [tick_baker_cycle_end] call
   reads it as a parameter rather than from a per-baker field.
   ========================================================================= *)

(** Stage B (2026-05-01): the per-cycle stake-distribution snapshot
    [(frozen, weighted_delegated)] that [do_reward_split] consumes is
    lifted from the per-baker [staking_state.stk_active_stake_snap] field
    to the network-level [net_selection : list (address * cmap_pair)]
    field below.  All bakers' snapshots refresh atomically when
    [do_global_tick] runs, mirroring proto's
    [Stake_distribution.snapshot_at_cycle_end] storage update.  Closes
    the residual baker_2 undershoot from Phase 2v3. *)

(** [consensus_history]: per-baker cycle → consensus_pkh map.
    Encodes both past activations (cycles ≤ current) and future
    pending activations (cycles > current).  When
    [do_register_consensus_update_net] runs at cycle [C], it writes
    [(C + ConsensusKeyActivationDelay + 1) ↦ new_pkh] into the
    baker's history; the entry takes effect at the activation cycle
    by virtue of [historical_consensus_pkh]'s "largest key ≤ cycle"
    lookup.  Closure of Findings F-22 + F-23 (lens-1 top-5,
    2026-05-08): proto's [Delegate_consensus_key.active_pubkey_for_
    cycle] resolves the active consensus pkh at the misbehaviour
    cycle when [punish_double_signing] is applied.

    A baker [b] with no entries in their consensus history defaults
    to [b] itself (= the delegate is its own consensus key, the
    initial / trivial case). *)
Definition consensus_history := list (Z * address).

Record network_state := {
  bakers         : list (address * staking_state);
  current_cycle : Z;
  net_selection : list (address * cmap_pair);
  net_consensus : list (address * consensus_history);
}.

Definition initial_network_state : network_state :=
  {| bakers := []; current_cycle := 0;
     net_selection := []; net_consensus := []; |}.

Fixpoint net_lookup_bakers (b : address) (ps : list (address * staking_state))
    : staking_state :=
  match ps with
  | [] => initial_staking_state
  | (k, s) :: rest =>
      if address_eqb k b then s else net_lookup_bakers b rest
  end.

Definition net_lookup (b : address) (n : network_state) : staking_state :=
  net_lookup_bakers b (bakers n).

Fixpoint net_update_bakers (b : address) (s : staking_state)
    (ps : list (address * staking_state))
    : list (address * staking_state) :=
  match ps with
  | [] => [(b, s)]
  | (k, t) :: rest =>
      if address_eqb k b then (k, s) :: rest
      else (k, t) :: net_update_bakers b s rest
  end.

Definition net_update (b : address) (s : staking_state) (n : network_state)
    : network_state :=
  {| bakers := net_update_bakers b s (bakers n);
     current_cycle := current_cycle n;
     net_selection := net_selection n;
     net_consensus := net_consensus n; |}.

(* -----------------------------------------------------------------
   Stage B: net_selection lookup / update — parallel to net_lookup_bakers
   / net_update_bakers but on the per-baker [cmap_pair] entries.
   ----------------------------------------------------------------- *)

Fixpoint net_sel_lookup_entries (b : address) (sel : list (address * cmap_pair))
    : cmap_pair :=
  match sel with
  | [] => []
  | (k, m) :: rest =>
      if address_eqb k b then m else net_sel_lookup_entries b rest
  end.

Definition net_sel_lookup (b : address) (n : network_state) : cmap_pair :=
  net_sel_lookup_entries b (net_selection n).

Fixpoint net_sel_update_entries (b : address) (m : cmap_pair)
    (sel : list (address * cmap_pair))
    : list (address * cmap_pair) :=
  match sel with
  | [] => [(b, m)]
  | (k, m0) :: rest =>
      if address_eqb k b then (k, m) :: rest
      else (k, m0) :: net_sel_update_entries b m rest
  end.

(** Write the snap pair [v] for baker [b] at cycle key [c] in the network
    selection: looks up the baker's existing per-cycle cmap (or [] if
    absent), sets the [c |-> v] entry on it, and writes the updated cmap
    back.  Mirrors the per-baker [cmap_pair_set] pattern from Phase 2v2,
    now applied at network level. *)
Definition net_sel_set (b : address) (c : Z) (v : Z * Z) (n : network_state)
    : network_state :=
  let m  := net_sel_lookup b n in
  let m' := cmap_pair_set c v m in
  {| bakers := bakers n;
     current_cycle := current_cycle n;
     net_selection := net_sel_update_entries b m' (net_selection n);
     net_consensus := net_consensus n; |}.

(* -----------------------------------------------------------------
   Lookup / update lemmas
   ----------------------------------------------------------------- *)

Lemma net_lookup_update_same :
  forall b s n, net_lookup b (net_update b s n) = s.
Proof.
  intros b s n. unfold net_lookup, net_update. simpl.
  induction (bakers n) as [|[k t] rest IH]; simpl.
  - rewrite address_eqb_refl. reflexivity.
  - destruct (address_eqb k b) eqn:Hk; simpl.
    + rewrite Hk. reflexivity.
    + rewrite Hk. apply IH.
Qed.

Lemma net_lookup_update_other :
  forall b b' s n,
    address_eqb b b' = false ->
    net_lookup b' (net_update b s n) = net_lookup b' n.
Proof.
  intros b b' s n Hne. unfold net_lookup, net_update. simpl.
  induction (bakers n) as [|[k t] rest IH]; simpl.
  - rewrite Hne. reflexivity.
  - destruct (address_eqb k b) eqn:Hk; simpl.
    + destruct (address_eqb k b') eqn:Hkb'.
      * apply address_eqb_eq in Hk. apply address_eqb_eq in Hkb'.
        subst. rewrite address_eqb_refl in Hne. discriminate.
      * reflexivity.
    + destruct (address_eqb k b') eqn:Hkb'.
      * reflexivity.
      * apply IH.
Qed.

Lemma net_update_preserves_cycle :
  forall b s n, current_cycle (net_update b s n) = current_cycle n.
Proof. intros. unfold net_update. simpl. reflexivity. Qed.

(* =========================================================================
   § Network well-formedness

   Stage A+C (2026-04-30): [network_wf] requires [0 <= current_cycle n]
   plus structural [pools_wf]: a [Forall (wf_state cycle ∘ snd)] over the
   baker list.  This list-level invariant is robust to duplicate-key
   shadowing in lookups (which our harness never produces, since
   [net_update] replaces in place, but which is harder to rule out via a
   pure [forall b, wf_state ...] form).

   The convenient per-address corollary [network_wf_lookup] is below. *)

(** Per-baker-list well-formedness: every (address, staking_state) pair in
    the list has a wf staking_state at the given [cycle]. *)
Definition pools_wf (cycle : Z) (ps : list (address * staking_state)) : Prop :=
  Forall (fun p => wf_state cycle (snd p)) ps.

(** Stage B (2026-05-01): non-negativity invariant for the network-level
    selection.  Every per-baker cmap_pair entry has both components of
    every (cycle, (frozen, wdel)) tuple non-negative.  Two-level Forall
    (outer over baker entries, inner is exactly the old per-baker C12
    shape from Phase 2v2). *)
Definition net_selection_wf (sel : list (address * cmap_pair)) : Prop :=
  Forall (fun e =>
    Forall (fun p => 0 <= fst (snd p) /\ 0 <= snd (snd p))
           (snd e))
    sel.

Definition network_wf (n : network_state) : Prop :=
  0 <= current_cycle n /\
  pools_wf (current_cycle n) (bakers n) /\
  net_selection_wf (net_selection n).

Lemma network_wf_initial : network_wf initial_network_state.
Proof.
  unfold network_wf, pools_wf, net_selection_wf, initial_network_state. simpl.
  repeat split; [apply Z.le_refl | constructor | constructor].
Qed.

(** Lookup any baker in a wf network: present in baker list → use
    [Forall_forall] head match; absent → falls through to
    [initial_staking_state] which is wf at every nonneg cycle. *)
Lemma pools_wf_lookup :
  forall cycle ps,
    0 <= cycle ->
    pools_wf cycle ps ->
    forall b, wf_state cycle (net_lookup_bakers b ps).
Proof.
  intros cycle ps Hcyc Hwf b. induction ps as [|[k s] rest IH].
  - simpl. apply initial_state_wf. exact Hcyc.
  - simpl. inversion Hwf as [|? ? Hh Hr]; subst. simpl in Hh.
    destruct (address_eqb k b).
    + exact Hh.
    + apply IH. exact Hr.
Qed.

Lemma network_wf_lookup :
  forall n b, network_wf n -> wf_state (current_cycle n) (net_lookup b n).
Proof.
  intros n b [Hcyc [Hwf _]]. unfold net_lookup.
  apply pools_wf_lookup; assumption.
Qed.

(** Stage B: per-baker selection-cmap is C12-shaped (non-neg pairs)
    when the network selection is wf. *)
Lemma net_sel_lookup_wf : forall b sel,
  net_selection_wf sel ->
  Forall (fun p => 0 <= fst (snd p) /\ 0 <= snd (snd p))
         (net_sel_lookup_entries b sel).
Proof.
  intros b sel Hsel. induction sel as [|[k m] rest IH].
  - simpl. constructor.
  - simpl. inversion Hsel as [|? ? Hh Hr]; subst. simpl in Hh.
    destruct (address_eqb k b).
    + exact Hh.
    + apply IH. exact Hr.
Qed.

(** Stage B: snap pair looked up from a wf network selection has both
    components non-negative.  Default (0,0) on missing key satisfies
    this trivially. *)
Lemma net_sel_lookup_nonneg : forall b c n,
  net_selection_wf (net_selection n) ->
  0 <= fst (cmap_pair_get c (net_sel_lookup b n)) /\
  0 <= snd (cmap_pair_get c (net_sel_lookup b n)).
Proof.
  intros b c n Hsel. unfold net_sel_lookup.
  apply cmap_pair_get_nonneg.
  apply net_sel_lookup_wf. exact Hsel.
Qed.

(** Stage B: net_sel_update_entries preserves the outer Forall when the
    new per-baker cmap is well-formed. *)
Lemma net_sel_update_entries_wf : forall b m sel,
  Forall (fun p => 0 <= fst (snd p) /\ 0 <= snd (snd p)) m ->
  net_selection_wf sel ->
  net_selection_wf (net_sel_update_entries b m sel).
Proof.
  intros b m sel Hm Hsel. induction sel as [|[k m0] rest IH].
  - simpl. constructor; [simpl; exact Hm | constructor].
  - simpl. inversion Hsel as [|? ? Hh Hr]; subst.
    destruct (address_eqb k b).
    + constructor; [simpl; exact Hm | exact Hr].
    + constructor; [exact Hh | apply IH; exact Hr].
Qed.

(** Stage B: net_sel_set preserves net_selection_wf when the new pair
    [v] has both components non-negative. *)
Lemma net_sel_set_wf : forall b c v n,
  0 <= fst v -> 0 <= snd v ->
  net_selection_wf (net_selection n) ->
  net_selection_wf (net_selection (net_sel_set b c v n)).
Proof.
  intros b c v n Hf Hs Hsel.
  unfold net_sel_set, net_selection. simpl.
  apply net_sel_update_entries_wf; [| exact Hsel].
  apply Forall_cmap_pair_set; [exact Hf | exact Hs |].
  apply net_sel_lookup_wf. exact Hsel.
Qed.

(** [pools_wf] is preserved by [net_update_bakers]: in the replace case,
    the head entry is overwritten with a wf state; in the append case,
    a new wf entry is appended to a wf list. *)
Lemma pools_wf_net_update_bakers :
  forall cycle b s ps,
    pools_wf cycle ps ->
    wf_state cycle s ->
    pools_wf cycle (net_update_bakers b s ps).
Proof.
  intros cycle b s ps Hps Hs. induction ps as [|[k t] rest IH].
  - simpl. constructor; [exact Hs | constructor].
  - simpl. inversion Hps as [|? ? Hh Hr]; subst.
    destruct (address_eqb k b).
    + constructor; [exact Hs | exact Hr].
    + constructor; [exact Hh | apply IH; exact Hr].
Qed.

Lemma network_wf_update :
  forall n b s,
    network_wf n ->
    wf_state (current_cycle n) s ->
    network_wf (net_update b s n).
Proof.
  intros n b s [Hcyc [Hps Hsel]] Hs. unfold network_wf, net_update. simpl.
  repeat split.
  - exact Hcyc.
  - apply pools_wf_net_update_bakers; assumption.
  - exact Hsel.
Qed.

(* =========================================================================
   § Per-baker transition wrappers

   Stage A+C (2026-04-30): wrappers thread [current_cycle n] into the
   per-baker transitions that read cycle (request_unstake, reward,
   tick, denounce, finalize, change_delegate, reactivate).  do_stake
   and do_set_delegate are cycle-free.
   ========================================================================= *)

Section NetworkConsensusStaking.

Variable D R Sp RightsDelay TolerableInactivity : Z.
Variable G L W : Z.
Variable K E : Z.
Variable P p_db N : Z.

Local Notation do_stake_baker := (@ConsensusStakingSpec.do_stake K).
Local Notation do_request_unstake_baker := (@ConsensusStakingSpec.do_request_unstake).
(* Stage B (2026-05-01): do_reward_baker / tick_baker_cycle_end_baker now take
   [snap : Z*Z] explicitly (no cmap_pair_get inside).  RightsDelay drops
   from do_reward_baker's section abstraction; L and W drop from
   tick_baker_cycle_end_baker (snap_pair := do_apply_limits s2 was the only
   L/W reference, now computed by the network-level fan-out). *)
(* Phase 6.6.7 (2026-05-01): do_reward references W; abstraction G W K E. *)
Local Notation do_reward_baker := (@ConsensusStakingSpec.do_reward G K E).
Local Notation tick_baker_cycle_end_baker :=
  (@ConsensusStakingSpec.tick_baker_cycle_end RightsDelay TolerableInactivity G K E).
Local Notation do_denounce_baker := (@ConsensusStakingSpec.do_denounce R P p_db N).
Local Notation do_finalize_baker := (@ConsensusStakingSpec.do_finalize D R Sp).
Local Notation do_change_delegate_baker := (@ConsensusStakingSpec.do_change_delegate).
Local Notation do_set_delegate_baker := (@ConsensusStakingSpec.do_set_delegate).
Local Notation do_reactivate_baker := (@ConsensusStakingSpec.do_reactivate).
Local Notation do_apply_limits_baker := (@ConsensusStakingSpec.do_apply_limits G L W K).
(* Path G (2026-05-01): snap_value returns the UNCAPPED (frozen, wdel)
   pair stored in proto's selected_distribution.  Distinct from
   do_apply_limits which applies the L/W cap for baking power.
   No section vars — its abstraction is empty. *)
(* Finding 7j (session 50, 2026-05-05): snap_value now applies both
   over-staking (via [allowed_ext]) and over-delegation ([F * L])
   caps; references G, L, W, K (and the K_eff Let-binding leak from
   allowed_ext).  Local Notation pre-applies all four section vars. *)
Local Notation snap_value_baker := (@ConsensusStakingSpec.snap_value G L W K).

(* T1 *)
Definition do_stake_net (b caller : address) (delta : Z) (n : network_state)
    : option network_state :=
  match do_stake_baker b caller delta (net_lookup b n) with
  | None => None
  | Some s' => Some (net_update b s' n)
  end.

(* T2 *)
Definition do_request_unstake_net (b caller : address) (tau : Z) (n : network_state)
    : option network_state :=
  match do_request_unstake_baker b caller tau (current_cycle n) (net_lookup b n) with
  | None => None
  | Some s' => Some (net_update b s' n)
  end.

(* T3 — Stage B (2026-05-01) + Path D (2026-05-01): looks up the per-baker
   snap pair from net_selection at the CURRENT cycle key (no [RightsDelay - 1]
   shift) and passes it into the per-baker [do_reward].  This matches proto's
   per-block reward path ([shared_stake.ml::pay_rewards] when called without
   [~active_stake] reads [stake_distribution_for_current_cycle ctxt]) and
   proto's per-cycle attesting reward path ([delegate_cycles.ml::distribute_attesting_rewards]
   for cycle K reads [get_selected_distribution K-1] — same value as the
   per-block path read during cycle K-1).  The lookup-on-empty case yields
   (0, 0) which short-circuits to a zero reward — acceptable cold-start
   behavior; production callers seed the network selection in build()
   and refresh per-cycle via [do_global_tick]. *)
(** F-42 closure (lens-1 second-pass top-5, 2026-05-08):
    cycle-end attestation reward with participation gate.  Mirrors
    proto's [delegate_cycles::distribute_attesting_rewards] which
    pays each baker their cycle's accumulated attestation reward
    iff [sufficient_participation] holds, otherwise routes the
    reward to [Lost_attesting_rewards] (= burnt).

    Spec gate (Path-2 simplification): [stk_last_activity baker]
    must equal [current_cycle n - 1] (baker proposed at least one
    block in the cycle that just ended).  The bump happened
    per-block via [do_reward_net] (F-44 closure) so any baker who
    proposed at least once last cycle has their activity at
    [last_cycle = current_cycle - 1].

    Unlike [do_reward_net], this transition does NOT bump
    [stk_last_activity] — proto's
    [distribute_attesting_rewards::Token.transfer] credits the
    reward without calling [Stake_storage.set_active], so the
    activity counter is unaffected at cycle-end.

    Harness pattern: harness's [inject_cycle_end_attesting_rewards]
    should call [do_attesting_reward_net] for each baker; the
    spec-side gate decision should agree with proto's cycle-end
    metadata (the harness already inspects
    [Lost_attesting_rewards] events; F-42 closure makes the spec
    self-contained on this gate). *)
Definition do_attesting_reward_net (b : address) (rho : Z) (n : network_state)
    : option network_state :=
  let baker_state := net_lookup b n in
  let last_cycle := current_cycle n - 1 in
  if Z.eqb (stk_last_activity baker_state) last_cycle then
    (* Gate passes: baker participated; credit reward via do_reward_baker. *)
    let snap := cmap_pair_get (current_cycle n) (net_sel_lookup b n) in
    match do_reward_baker snap rho baker_state with
    | None => None
    | Some s' => Some (net_update b s' n)
    end
  else
    (* Gate fails: reward is forfeited. Return network unchanged. *)
    Some n.

(** F-44 closure (lens-1 second-pass top-5, 2026-05-08): per-block
    reward injection on [b]'s state also bumps [stk_last_activity :=
    current_cycle n].  Mirrors proto's
    [delegate_missed_attestations_storage::record_baking_activity_
    and_pay_rewards_and_fees] which calls [Stake_storage.set_active]
    on the payload_producer / block_producer paths.  Spec models
    "this baker just produced a block" by virtue of [do_reward_net]
    being invoked on this baker's state — so participation is
    proposer-only here.  Attester-only participation (a baker who
    never proposes but always attests) is out of scope under the
    Path-2 simplification: spec would auto-deactivate such a baker
    by the cycle-end deactivation gate (Z.ltb TolerableInactivity
    (new_cycle - stk_last_activity)) while proto would keep them
    active.  The harness today exercises proposer-rotation
    scenarios where every bootstrap baker proposes some blocks per
    cycle, so the simplification is non-restrictive in practice. *)
Definition do_reward_net (b : address) (rho : Z) (n : network_state)
    : option network_state :=
  let snap := cmap_pair_get (current_cycle n) (net_sel_lookup b n) in
  match do_reward_baker snap rho (net_lookup b n) with
  | None => None
  | Some s' =>
      let s'' :=
        {| stk_staked_frozen := stk_staked_frozen s';
           stk_total_shares  := stk_total_shares s';
           stk_self_stake    := stk_self_stake s';
           stk_delegated     := stk_delegated s';
           stk_min_delegated_in_cycle := stk_min_delegated_in_cycle s';
           stk_snap_min := stk_snap_min s';
           stk_ledger        := stk_ledger s';
           stk_queue         := stk_queue s';
           stk_unstaked_frz  := stk_unstaked_frz s';
           stk_initial_frz   := stk_initial_frz s';
           stk_forbidden     := stk_forbidden s';
           stk_pending       := stk_pending s';
           stk_slash_hist    := stk_slash_hist s';
           stk_last_activity := current_cycle n;   (* F-44 closure *)
           stk_deactivated   := stk_deactivated s';
           stk_delegated_set := stk_delegated_set s';

           stk_already_denounced := stk_already_denounced s';        |}
      in
      Some (net_update b s'' n)
  end.

(* T5 — Finding F-12 closure (lens-1 top-5, 2026-05-08): added
   [rewarded : address] parameter mirroring proto's
   [punish_double_signing rewarded:_].  The [is_self] flag passed to
   [do_denounce_baker] is computed by [address_eqb b rewarded] — when
   the misbehaving baker is also the [rewarded] address (self-
   denouncer claims their own reward), [apply_one_pending] reduces
   the net deduction from full-slash to burn-only (matching proto's
   net effect on the misbehaving baker post-reward refund of
   [1/(G+2)]).  Cross-baker reward credit (rewarded ≠ b) is
   out-of-scope at the staking layer per F-7k composition; spec
   under-credits the rewarded address's spendable balance, which
   lives in the delegation/token bridge layer. *)
Definition do_denounce_net (b : address) (m level round : Z)
    (mb : misbehaviour) (rewarded : address) (n : network_state)
    : option network_state :=
  let is_self := address_eqb b rewarded in
  match do_denounce_baker m level round mb is_self (current_cycle n)
          (net_lookup b n) with
  | None => None
  | Some s' => Some (net_update b s' n)
  end.

(* T6 *)
Definition do_finalize_net (b staker : address) (c : Z) (n : network_state)
    : option network_state :=
  match do_finalize_baker staker c (current_cycle n) (net_lookup b n) with
  | None => None
  | Some s' => Some (net_update b s' n)
  end.

(* T7 *)
Definition do_change_delegate_net (b caller : address) (n : network_state)
    : option network_state :=
  match do_change_delegate_baker caller (current_cycle n) (net_lookup b n) with
  | None => None
  | Some s' => Some (net_update b s' n)
  end.

(* T8 *)
Definition do_set_delegate_net (b caller : address) (n : network_state)
    : option network_state :=
  match do_set_delegate_baker b caller (net_lookup b n) with
  | None => None
  | Some s' => Some (net_update b s' n)
  end.

(* T5b *)
Definition do_reactivate_net (b : address) (n : network_state)
    : option network_state :=
  match do_reactivate_baker (current_cycle n) (net_lookup b n) with
  | None => None
  | Some s' => Some (net_update b s' n)
  end.

(* =========================================================================
   § T9 — Batched denunciation aggregation
          (Finding F-11 closure, lens-1 top-5, 2026-05-08)

   Models proto's [Slash_percentage.for_double_attestation] which
   sums attesting rights across ALL co-denounced delegates at the
   same [(level, round, kind)] and applies the QUADRATIC slash
   formula on the combined total.  Spec's per-baker denunciation
   path (do_denounce_net, T5) computes [do_slash_pct (Double_
   attestation individual_n)] on each baker's own slot count,
   under-rating the slash by the well-known quadratic
   fragmentation deterrent: [(Σn_i)² ≥ Σ(n_i²)] with equality
   iff one [n_i] absorbs all the rights (= no fragmentation).

   T9 closes F-11 by recording denunciations as a SINGLE BATCH
   sharing one combined percentage, so the fragmentation
   deterrent is preserved at the spec level.  Callers (= the
   harness) pass the list of co-denounced
   [(baker, individual_rights, rewarded)] triples; the transition
   computes [combined_N = Σ individual_rights] once, then runs
   [do_denounce_baker] on each baker's state with
   [Double_attestation combined_N] as the misbehaviour kind.  All
   denounced bakers share the same [combined_p] in their
   [stk_pending] entry, so [apply_one_pending] at cycle end
   applies the same percent to each baker's frozen — verbatim
   matching proto's effect of [punish_double_signing
   for_double_attestation_amount] applied per-delegate.
   ========================================================================= *)

(** Sum the per-entry attesting rights across a batch.  Used to
    aggregate [combined_N] for [do_denounce_batch_net]. *)
Fixpoint sum_rights_entries
    (entries : list (address * Z * address)) : Z :=
  match entries with
  | [] => 0
  | (_, n_i, _) :: rest => n_i + sum_rights_entries rest
  end.

(** Per-baker fold: apply [do_denounce_baker] on each batch entry
    with [Double_attestation combined_n] as the kind (NOT each
    entry's individual [n_i]).  Atomic: any per-baker [None]
    propagates to a network-level [None]. *)
Fixpoint do_denounce_batch_baker
    (m level round combined_n cycle : Z)
    (entries : list (address * Z * address))
    (n : network_state)
    : option network_state :=
  match entries with
  | [] => Some n
  | (b, _, rewarded) :: rest =>
      let is_self := address_eqb b rewarded in
      match do_denounce_baker m level round (Double_attestation combined_n)
                             is_self cycle (net_lookup b n) with
      | None => None
      | Some s' =>
          do_denounce_batch_baker m level round combined_n cycle rest
            (net_update b s' n)
      end
  end.

(** [do_denounce_batch_net m entries n]: T9 batched denunciation.
    Closes Finding F-11.  Computes [combined_N = Σ individual_n_i],
    then folds [do_denounce_baker] across [entries] with
    [Double_attestation combined_N] as the misbehaviour kind, so
    every denounced baker's pending entry carries the SAME
    combined percent [do_slash_pct (Double_attestation combined_N)].
    Spec-level fragmentation deterrent: see lemma
    [slash_pct_combined_ge_sum] below for the [combined_N² ≥
    Σ(n_i²)] inequality that backs the safety property. *)
Definition do_denounce_batch_net
    (m level round : Z)
    (entries : list (address * Z * address))
    (n : network_state)
    : option network_state :=
  let combined_n := sum_rights_entries entries in
  do_denounce_batch_baker m level round combined_n (current_cycle n) entries n.

(* =========================================================================
   § T8 — Consensus key rotation (Findings F-22 + F-23 closure,
                                  lens-1 top-5, 2026-05-08)

   Models proto's
   [Delegate_consensus_key.register_update] +
   [Delegate_consensus_key.activate] flow through a single
   per-baker [consensus_history : list (Z * address)] map.
   Registering at cycle [C] with [new_pkh] writes the entry
   [(C + ConsensusKeyActivationDelay + 1) ↦ new_pkh] into the
   baker's history; the entry "becomes active" automatically when
   queried for any cycle ≥ activation_cycle, by virtue of
   [historical_consensus_pkh]'s "largest key ≤ cycle" semantics.

   F-22 closure: rotation modelled as a network-level transition.
   F-23 closure: [historical_consensus_pkh b m n] returns the
   consensus pkh active for baker [b] at cycle [m], so a
   denunciation framework can resolve "which baker signed this
   evidence at cycle m" given the signing pkh — by scanning all
   bakers and matching against [historical_consensus_pkh b m n]
   (inverse map; out-of-scope for this transition's surface).

   The harness today does not propagate signing pkhs into
   denunciation construction (S17 et al. set [rewarded] explicitly
   and identify the misbehaving baker by address).  Wiring the
   inverse lookup into [do_denounce_net] is a downstream task once
   the harness exposes the signing-pkh axis.  Spec-side capability
   is in place via [historical_consensus_pkh].
   ========================================================================= *)

(** [consensus_lookup_entries b ces]: lookup baker [b]'s consensus
    history in the network's [net_consensus] map.  Returns [] if
    absent (= no rotations registered yet; default = b itself). *)
Fixpoint consensus_lookup_entries (b : address)
    (ces : list (address * consensus_history))
    : consensus_history :=
  match ces with
  | [] => []
  | (k, h) :: rest =>
      if address_eqb k b then h
      else consensus_lookup_entries b rest
  end.

Fixpoint consensus_update_entries (b : address) (h : consensus_history)
    (ces : list (address * consensus_history))
    : list (address * consensus_history) :=
  match ces with
  | [] => [(b, h)]
  | (k, h0) :: rest =>
      if address_eqb k b then (k, h) :: rest
      else (k, h0) :: consensus_update_entries b h rest
  end.

(** [consensus_at_or_before cycle h fallback]: largest-key-≤-cycle
    lookup over an unsorted [consensus_history], falling back to
    [fallback] when no entry has key ≤ [cycle].  Linear scan, accumulator
    holds the best-match-so-far as [(key, value)] with [-1] sentinel for
    "no match yet". *)
Fixpoint consensus_at_or_before_aux (cycle : Z) (h : consensus_history)
    (best_key : Z) (best_val : address) : address :=
  match h with
  | [] => best_val
  | (k, v) :: rest =>
      if Z.leb k cycle then
        if orb (Z.ltb best_key 0) (Z.ltb best_key k)
        then consensus_at_or_before_aux cycle rest k v
        else consensus_at_or_before_aux cycle rest best_key best_val
      else
        consensus_at_or_before_aux cycle rest best_key best_val
  end.

Definition consensus_at_or_before (cycle : Z) (h : consensus_history)
    (fallback : address) : address :=
  consensus_at_or_before_aux cycle h (-1) fallback.

(** [historical_consensus_pkh b cycle n]: spec-side analogue of
    proto's [Delegate_consensus_key.active_pubkey_for_cycle b cycle].
    Returns the consensus pkh active for baker [b] at the requested
    cycle.  When no rotation has been registered (or none has
    matured by [cycle]), returns [b] itself — the trivial initial
    case where a delegate is its own consensus key. *)
Definition historical_consensus_pkh (b : address) (cycle : Z)
    (n : network_state) : address :=
  let h := consensus_lookup_entries b (net_consensus n) in
  consensus_at_or_before cycle h b.

(** Section variable for proto's [consensus_key_activation_delay].
    Concrete values come in via the parameterised section vars; for
    F-22 / F-23's purposes the closure depends only on the formula
    [activation_cycle = current + ConsensusKeyActivationDelay + 1]. *)

(** [do_register_consensus_update_net b new_pkh n]: F-22 closure.
    Registers a pending consensus key update for baker [b] —
    [new_pkh] becomes the active consensus key for [b] at cycle
    [current_cycle n + ConsensusKeyActivationDelay + 1] (mirroring
    proto's [register_update] which writes to
    [Pending_consensus_keys] keyed by [update_cycle]).  No guard at
    this layer beyond the trivial cycle non-negativity; production
    callers should ensure [b] is a registered baker (= present in
    [bakers n]) and that no prior pending entry overwrites a fresh
    rotation in flight (proto enforces "no concurrent pendings" via
    [Pending_consensus_keys] storage; spec's set-on-existing-history
    semantics permits overwrite, which is a known approximation
    tracked under F-22's closure record). *)
Definition do_register_consensus_update_net
    (ConsensusKeyActivationDelay : Z)
    (b new_pkh : address) (n : network_state)
    : option network_state :=
  let activation_cycle := current_cycle n + ConsensusKeyActivationDelay + 1 in
  let h := consensus_lookup_entries b (net_consensus n) in
  let h' := (activation_cycle, new_pkh) :: h in
  Some {| bakers := bakers n;
          current_cycle := current_cycle n;
          net_selection := net_selection n;
          net_consensus :=
            consensus_update_entries b h' (net_consensus n); |}.

(* =========================================================================
   § T4 — Network-level cycle tick

   [do_global_tick rho n] runs [tick_baker_cycle_end (current_cycle n) rho]
   on every baker in the network and bumps [current_cycle] by 1.

   Per Stage A+C design (2026-04-30):
   - All bakers see the SAME rho.  Per-baker reward variation is handled
     by separate [do_reward_net] calls BEFORE [do_global_tick 0] (mirrors
     proto's [inject_block_reward] pattern: reward issuance per block is
     decoupled from the cycle-end housekeeping).
   - The only failure mode is [rho < 0]; we hoist that check to the entry
     so per-baker [tick_baker_cycle_end] failures are unreachable.
   ========================================================================= *)

(** Stage B (2026-05-01) + Path D (2026-05-01) + Phase 6.6.7 (2026-05-01):
    network-level fan-out over the baker list.  For each baker: (1) read its
    current snap from [sel] at the CURRENT cycle key (matching proto's
    per-block reward path which reads [stake_distribution_for_current_cycle]);
    (2) run [tick_baker_cycle_end_baker] with that snap (consumes cycle K's
    snap for the cycle K → K+1 transition); (3) compute the new snap pair
    from the post-tick state via [snap_value_baker] and write it to [sel]
    at the NEW cycle key [cycle + RightsDelay].

    Phase 6.6.7 (2026-05-01): write key changed from [cycle + 1] to
    [cycle + RightsDelay].  Proto's [Stake_distribution.snapshot_at_cycle_end]
    stores the snap taken at end of cycle K under key K + consensus_rights_delay
    — i.e., the snap is consumed [consensus_rights_delay] cycles later for
    rights computation.  The Path D simplification "write at cycle + 1"
    implicitly assumed [RightsDelay = 1], which was masked under Stage D(b)'s
    [do_global_tick rho=0] warm-up where every snap_map entry held the
    same LIVE state value (build()-time idempotent fan-out).  Phase 6.6.7
    Fix B-faithful makes the model state evolve per cycle during build's
    warm-up via per-block reward replay, exposing the [cycle + 1] vs
    [cycle + RightsDelay] mismatch on the Phase 6.4 reproducer (baker_0
    with stakers, ≈ 6,771 mutez gap) — closed by this offset change.
    See STATUS.md §"Phase 6.6.7" and CONFORMANCE_POLICY.md §Phase 2 for
    the full Finding 7b sub-status / closure path.  Returns BOTH the
    updated baker list AND the updated selection — they advance together
    so all bakers see the same atomic refresh. *)
(** Phase 6.6.7 (2026-05-01) follow-up: snap-key offset is now an
    explicit [consensus_rights_delay : Z] parameter, separate from the
    section's [RightsDelay] (which models proto's combined
    [consensus_rights_delay + slashing_delay + 1] used by slashing's
    [stk_initial_frz] read offset).  Proto's
    [Delegate_sampler.select_new_distribution_at_cycle_end] writes for
    cycle [new_cycle + consensus_rights_delay] when [cycle_end] runs at
    the boundary out of [last_cycle = new_cycle - 1]; the harness threads
    [test_constants.consensus_rights_delay] (= 2 in test_constants and
    mainnet) here.

    Finding 7j alignment (2026-05-05, session 50): the formula encodes
    proto's [new_cycle + consensus_rights_delay] directly as
    [(cycle + 1) + consensus_rights_delay], where the local [cycle]
    parameter has [last_cycle] semantics (= [current_cycle n] before the
    bump in [do_global_tick]).  Pre-fix the spec wrote at
    [cycle + consensus_rights_delay] and the harness compensated by
    passing [crd + 1]; that left the parameter name a misnomer.  After
    alignment, the harness passes raw [consensus_rights_delay].  The
    end-to-end snap key [cycle + 1 + crd] is unchanged. *)
Fixpoint tick_all_bakers_with_sel
    (consensus_rights_delay : Z) (cycle rho : Z)
    (ps : list (address * staking_state))
    (sel : list (address * cmap_pair))
    : option (list (address * staking_state) * list (address * cmap_pair)) :=
  match ps with
  | [] => Some ([], sel)
  | (b, s) :: rest =>
      let snap_in :=
        cmap_pair_get cycle
                      (net_sel_lookup_entries b sel) in
      match tick_baker_cycle_end_baker snap_in cycle rho s with
      | None => None
      | Some s' =>
          let snap_out := snap_value_baker s' in
          let inner := net_sel_lookup_entries b sel in
          let inner' :=
            cmap_pair_set (cycle + 1 + consensus_rights_delay) snap_out inner
          in
          let sel'   := net_sel_update_entries b inner' sel in
          match tick_all_bakers_with_sel
                  consensus_rights_delay cycle rho rest sel'
          with
          | None => None
          | Some (rest', sel'') => Some ((b, s') :: rest', sel'')
          end
      end
  end.

Definition do_global_tick
    (consensus_rights_delay : Z) (rho : Z) (n : network_state)
    : option network_state :=
  if Z.ltb rho 0 then None
  else
    match tick_all_bakers_with_sel
            consensus_rights_delay (current_cycle n) rho
            (bakers n) (net_selection n)
    with
    | None => None
    | Some (ps', sel') =>
        Some {| bakers := ps';
                current_cycle := current_cycle n + 1;
                net_selection := sel';
                net_consensus := net_consensus n |}
    end.

(* =========================================================================
   § Per-baker well-formedness lifts
   ========================================================================= *)

(* Stage A+C (2026-04-30): all wf lemmas are now parameterized by [cycle].
   The exported anon-Z contamination per lemma is unchanged in shape — it
   still comes from [Let K_eff] and [Let T_thrs] in [ConsensusStakingSpec].
   Notations bind the section vars (and anon Z slots) so the call sites
   below pass [cycle] as the first explicit arg. *)
Local Notation do_stake_wf := (@ConsensusStakingSpec.do_stake_wf G K N).
Local Notation do_request_unstake_wf := (@ConsensusStakingSpec.do_request_unstake_wf G K N).
(* Stage B (2026-05-01): do_reward_wf and tick_baker_cycle_end_wf take snap
   args.  Their section abstractions still include all 13 protocol section
   vars because the [param_wf] hypothesis (transitively, via apply_reward_wf
   → reward_split_nonneg) still references RightsDelay, L, W in its
   statement, so those section vars persist in the lemma's exported type. *)
Local Notation do_reward_wf := (@ConsensusStakingSpec.do_reward_wf D R Sp RightsDelay TolerableInactivity G L W K E P p_db N).
Local Notation tick_baker_cycle_end_wf := (@ConsensusStakingSpec.tick_baker_cycle_end_wf D R Sp RightsDelay TolerableInactivity G L W K E P p_db N).
Local Notation do_denounce_wf := (@ConsensusStakingSpec.do_denounce_wf R P p_db N).
Local Notation do_finalize_wf := (@ConsensusStakingSpec.do_finalize_wf D R Sp G K N).
Local Notation do_change_delegate_wf := (@ConsensusStakingSpec.do_change_delegate_wf G K N).
Local Notation do_reactivate_wf := (@ConsensusStakingSpec.do_reactivate_wf).
(* Building block for GP #10 batch-slash-uniformity: every successful
   [do_denounce] with [Double_attestation combined_n] writes a pending
   entry whose percent is [do_slash_pct (Double_attestation combined_n)]. *)
Local Notation do_slash_pct :=
  (@ConsensusStakingSpec.do_slash_pct P p_db N).
Local Notation do_denounce_combined_head :=
  (@ConsensusStakingSpec.do_denounce_combined_head R P p_db N).
Local Notation wf_state_cycle_monotone := (@ConsensusStakingSpec.wf_state_cycle_monotone).
Local Notation param_wf_baker := (@ConsensusStakingSpec.param_wf D R Sp RightsDelay TolerableInactivity G L W K E P p_db).
(* For do_apply_limits' non-negativity at the network-level fan-out.
   These lemmas live in ConsensusStakingModel and abstract over the 4 spec
   section vars they reference (G L W K), not all 13 protocol vars. *)
Local Notation do_apply_limits_fst_nonneg :=
  (@ConsensusStakingModel.do_apply_limits_fst_nonneg G L W K).
Local Notation do_apply_limits_snd_nonneg :=
  (@ConsensusStakingModel.do_apply_limits_snd_nonneg G L W K).
(* Finding 7j (session 50, 2026-05-05): snap_value now uses [allowed_ext_nonneg]
   internally which pulls in [param_wf]'s full 12-var dependency.  Local
   Notation pre-applies the same 12 vars as [param_wf_baker].  Call sites
   then provide an anon [Z] (K_eff Let-binding leak), cycle, sigma,
   param_wf, wf_state. *)
Local Notation snap_value_fst_nonneg :=
  (@ConsensusStakingSpec.snap_value_fst_nonneg
     D R Sp RightsDelay TolerableInactivity G L W K E P p_db).
Local Notation snap_value_snd_nonneg :=
  (@ConsensusStakingSpec.snap_value_snd_nonneg
     D R Sp RightsDelay TolerableInactivity G L W K E P p_db).

Lemma do_stake_net_wf :
  forall n b caller delta n',
    network_wf n ->
    do_stake_net b caller delta n = Some n' ->
    network_wf n'.
Proof.
  intros n b caller delta n' Hwf Hop.
  unfold do_stake_net in Hop.
  destruct (do_stake_baker b caller delta (net_lookup b n)) as [s'|] eqn:Hp;
    [|discriminate].
  injection Hop as <-.
  apply network_wf_update; [exact Hwf|].
  pose proof (network_wf_lookup n b Hwf) as Hb.
  eapply do_stake_wf; [exact Hb|exact Hp].
Qed.

Lemma do_request_unstake_net_wf :
  forall n b caller tau n',
    network_wf n ->
    do_request_unstake_net b caller tau n = Some n' ->
    network_wf n'.
Proof.
  intros n b caller tau n' Hwf Hop.
  unfold do_request_unstake_net in Hop.
  destruct (do_request_unstake_baker b caller tau (current_cycle n) (net_lookup b n))
    as [s'|] eqn:Hp; [|discriminate].
  injection Hop as <-.
  apply network_wf_update; [exact Hwf|].
  pose proof (network_wf_lookup n b Hwf) as Hb.
  destruct Hwf as [Hcyc _].
  eapply do_request_unstake_wf; [exact Hb|exact Hcyc|exact Hp].
Qed.

Lemma do_reward_net_wf :
  forall n b rho n',
    network_wf n ->
    param_wf_baker ->
    do_reward_net b rho n = Some n' ->
    network_wf n'.
Proof.
  intros n b rho n' Hwf Hpwf Hop.
  unfold do_reward_net in Hop.
  set (snap := cmap_pair_get (current_cycle n) (net_sel_lookup b n)) in *.
  destruct (do_reward_baker snap rho (net_lookup b n))
    as [s'|] eqn:Hp; [|discriminate].
  injection Hop as <-.
  apply network_wf_update; [exact Hwf|].
  pose proof (network_wf_lookup n b Hwf) as Hb.
  destruct Hwf as [_ [_ Hsel]].
  pose proof (net_sel_lookup_nonneg b (current_cycle n) n Hsel)
    as [Hfr Hwdel].
  fold snap in Hfr, Hwdel.
  (* F-44 closure (2026-05-08): the post-reward state is s' with
     stk_last_activity bumped to current_cycle n.  Apply
     [wf_state_set_last_activity] to lift wf_state from s' to s''. *)
  apply ConsensusStakingSpec.wf_state_set_last_activity.
  eapply do_reward_wf; [exact Hb | exact Hfr | exact Hwdel | exact Hpwf | exact Hp].
Qed.

(** F-42 closure (2026-05-08): cycle-end attestation reward
    transition preserves [network_wf].  Two cases:
    - Gate fails: returns [Some n] unchanged → trivially preserves.
    - Gate passes: reduces to [do_reward_baker] + [net_update] (no
      activity bump), so wf preservation matches [do_reward_net_wf]
      sans the [wf_state_set_last_activity] lift. *)
Lemma do_attesting_reward_net_wf :
  forall n b rho n',
    network_wf n ->
    param_wf_baker ->
    do_attesting_reward_net b rho n = Some n' ->
    network_wf n'.
Proof.
  intros n b rho n' Hwf Hpwf Hop.
  unfold do_attesting_reward_net in Hop.
  destruct (Z.eqb (stk_last_activity (net_lookup b n)) (current_cycle n - 1)).
  - (* Gate passes *)
    set (snap := cmap_pair_get (current_cycle n) (net_sel_lookup b n)) in *.
    destruct (do_reward_baker snap rho (net_lookup b n))
      as [s'|] eqn:Hp; [|discriminate].
    injection Hop as <-.
    apply network_wf_update; [exact Hwf|].
    pose proof (network_wf_lookup n b Hwf) as Hb.
    destruct Hwf as [_ [_ Hsel]].
    pose proof (net_sel_lookup_nonneg b (current_cycle n) n Hsel)
      as [Hfr Hwdel].
    fold snap in Hfr, Hwdel.
    eapply do_reward_wf; [exact Hb | exact Hfr | exact Hwdel | exact Hpwf | exact Hp].
  - (* Gate fails: returns Some n unchanged *)
    injection Hop as <-. exact Hwf.
Qed.

Lemma do_denounce_net_wf :
  forall n b m level round mb rewarded n',
    network_wf n ->
    do_denounce_net b m level round mb rewarded n = Some n' ->
    network_wf n'.
Proof.
  intros n b m level round mb rewarded n' Hwf Hop.
  unfold do_denounce_net in Hop.
  destruct (do_denounce_baker m level round mb (address_eqb b rewarded)
              (current_cycle n) (net_lookup b n))
    as [s'|] eqn:Hp; [|discriminate].
  injection Hop as <-.
  apply network_wf_update; [exact Hwf|].
  pose proof (network_wf_lookup n b Hwf) as Hb.
  eapply do_denounce_wf; [exact Hb|exact Hp].
Qed.

Lemma do_finalize_net_wf :
  forall n b staker c n',
    network_wf n ->
    budget_ok (net_lookup b n) ->
    Forall (fun p => 0 <= snd p) (stk_slash_hist (net_lookup b n)) ->
    do_finalize_net b staker c n = Some n' ->
    network_wf n'.
Proof.
  intros n b staker c n' Hwf Hbgt Hhist Hop.
  unfold do_finalize_net in Hop.
  destruct (do_finalize_baker staker c (current_cycle n) (net_lookup b n))
    as [s'|] eqn:Hp; [|discriminate].
  injection Hop as <-.
  apply network_wf_update; [exact Hwf|].
  pose proof (network_wf_lookup n b Hwf) as Hb.
  eapply do_finalize_wf; [exact Hb|exact Hbgt|exact Hhist|exact Hp].
Qed.

Lemma do_change_delegate_net_wf :
  forall n b caller n',
    network_wf n ->
    do_change_delegate_net b caller n = Some n' ->
    network_wf n'.
Proof.
  intros n b caller n' Hwf Hop.
  unfold do_change_delegate_net in Hop.
  destruct (do_change_delegate_baker caller (current_cycle n) (net_lookup b n))
    as [s'|] eqn:Hp; [|discriminate].
  injection Hop as <-.
  apply network_wf_update; [exact Hwf|].
  pose proof (network_wf_lookup n b Hwf) as Hb.
  destruct Hwf as [Hcyc _].
  eapply do_change_delegate_wf; [exact Hb|exact Hcyc|exact Hp].
Qed.

(** [do_set_delegate] preserves [wf_state] trivially (only mutates
    [stk_delegated_set] which [wf_state] does not constrain).  We
    discharge the per-baker lemma inline here rather than amending
    the closed Spec file. *)
Lemma do_set_delegate_baker_wf :
  forall cycle del cal sigma sigma',
    wf_state cycle sigma ->
    do_set_delegate_baker del cal sigma = Some sigma' ->
    wf_state cycle sigma'.
Proof.
  intros cycle del cal sigma sigma' Hwf Hop.
  unfold do_set_delegate in Hop.
  destruct (address_eqb cal del) eqn:H1; [discriminate|].
  destruct (Z.eqb (stk_staked_frozen sigma) 0
            && Z.ltb 0 (stk_total_shares sigma)) eqn:H2;
    [discriminate|].
  injection Hop as <-.
  unfold wf_state in *. simpl. exact Hwf.
Qed.

Lemma do_set_delegate_net_wf :
  forall n b caller n',
    network_wf n ->
    do_set_delegate_net b caller n = Some n' ->
    network_wf n'.
Proof.
  intros n b caller n' Hwf Hop.
  unfold do_set_delegate_net in Hop.
  destruct (do_set_delegate_baker b caller (net_lookup b n))
    as [s'|] eqn:Hp; [|discriminate].
  injection Hop as <-.
  apply network_wf_update; [exact Hwf|].
  pose proof (network_wf_lookup n b Hwf) as Hb.
  eapply do_set_delegate_baker_wf; [exact Hb|exact Hp].
Qed.

Lemma do_reactivate_net_wf :
  forall n b n',
    network_wf n ->
    do_reactivate_net b n = Some n' ->
    network_wf n'.
Proof.
  intros n b n' Hwf Hop.
  unfold do_reactivate_net in Hop.
  destruct (do_reactivate_baker (current_cycle n) (net_lookup b n))
    as [s'|] eqn:Hp; [|discriminate].
  injection Hop as <-.
  apply network_wf_update; [exact Hwf|].
  pose proof (network_wf_lookup n b Hwf) as Hb.
  eapply do_reactivate_wf; [exact Hb|exact Hp].
Qed.

(** T8 — Findings F-22 + F-23 closure (2026-05-08).
    [do_register_consensus_update_net] only mutates [net_consensus],
    which has no [network_wf] clause; [bakers], [current_cycle], and
    [net_selection] are preserved verbatim, so wf is trivially
    preserved. *)
Lemma do_register_consensus_update_net_wf :
  forall delay b new_pkh n n',
    network_wf n ->
    do_register_consensus_update_net delay b new_pkh n = Some n' ->
    network_wf n'.
Proof.
  intros delay b new_pkh n n' [Hcyc [Hps Hsel]] Hop.
  unfold do_register_consensus_update_net in Hop.
  injection Hop as <-.
  unfold network_wf. simpl. repeat split; assumption.
Qed.

(** T9 — Finding F-11 closure (2026-05-08).
    [do_denounce_batch_net] folds [do_denounce_baker] across the
    entries; each per-baker step preserves wf via the existing
    [do_denounce_wf] (the misbehaviour kind we feed —
    [Double_attestation combined_n] — is shape-equivalent to any
    other [Double_attestation _], so [do_denounce_wf] applies
    uniformly).  Atomic semantics: any [None] in the fold
    short-circuits the whole batch.

    Helper [do_denounce_batch_baker_wf] does the induction; the
    top-level [do_denounce_batch_net_wf] dispatches.  Section
    variable [N] (committee size) is fixed per outer
    [NetworkConsensusStaking] section. *)
(** Helper: [do_denounce_batch_baker] preserves [network_wf] AND the
    [current_cycle] field is invariant across the fold (each
    [net_update] preserves cycle, and [do_denounce_baker] doesn't
    touch cycle since the per-baker transition is cycle-free in its
    output state).  Cycle invariance is needed in the inductive
    step so the recursive call sees the same cycle as the
    operation argument [c]. *)
Lemma do_denounce_batch_baker_preserves :
  forall m level round combined_n c entries n n',
    network_wf n ->
    c = current_cycle n ->
    do_denounce_batch_baker m level round combined_n c entries n = Some n' ->
    network_wf n' /\ current_cycle n' = current_cycle n.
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
    pose proof (network_wf_lookup n b Hwf) as Hb_wf.
    assert (Hupd_wf : network_wf (net_update b s' n)).
    { apply network_wf_update; [exact Hwf|].
      eapply do_denounce_wf; [exact Hb_wf|exact Hp]. }
    assert (Hupd_cyc : current_cycle (net_update b s' n) = current_cycle n)
      by reflexivity.
    rewrite <- Hupd_cyc in Hop at 1.
    destruct (IH _ _ Hupd_wf eq_refl Hop) as [Hwf' Hcyc'].
    split; [exact Hwf' | rewrite Hcyc'; exact Hupd_cyc].
Qed.

Lemma do_denounce_batch_net_wf :
  forall m level round entries n n',
    network_wf n ->
    do_denounce_batch_net m level round entries n = Some n' ->
    network_wf n'.
Proof.
  intros m level round entries n n' Hwf Hop.
  unfold do_denounce_batch_net in Hop.
  destruct (do_denounce_batch_baker_preserves
              m level round (sum_rights_entries entries) (current_cycle n)
              entries n n' Hwf eq_refl Hop) as [Hwf' _].
  exact Hwf'.
Qed.

(** F-11 fragmentation deterrent lemma: for a list of non-negative
    attesting-rights counts [n_1; …; n_k], the COMBINED quadratic
    [(Σ n_i)²] dominates the SUM of individual squares [Σ (n_i)²].
    Equality iff all rights concentrate in one entry (= no
    fragmentation).

    Captures the formal property backing F-11's safety guarantee
    in spec: a fragmenting scenario who splits rights across
    multiple delegates faces a strictly higher combined quadratic
    slash than the naive sum of per-delegate slashes — the
    fragmentation-deterrent property proto's
    [Slash_percentage.for_double_attestation] enforces.

    Proof: standard induction; the inductive step expands
    [(n + Σ rest)²] and uses the cross-term [2 × n × Σ rest ≥ 0]. *)
Fixpoint sum_squares_entries (entries : list (address * Z * address)) : Z :=
  match entries with
  | [] => 0
  | (_, n_i, _) :: rest => n_i * n_i + sum_squares_entries rest
  end.

Lemma sum_rights_entries_nonneg :
  forall entries,
    Forall (fun e => 0 <= snd (fst e)) entries ->
    0 <= sum_rights_entries entries.
Proof.
  induction entries as [|[[b n_i] r] rest IH]; intros Hf; simpl.
  - apply Z.le_refl.
  - inversion Hf as [|? ? Hh Hr]. simpl in Hh.
    apply Z.add_nonneg_nonneg; [exact Hh | apply IH; exact Hr].
Qed.

Lemma sum_squares_entries_nonneg :
  forall entries,
    Forall (fun e => 0 <= snd (fst e)) entries ->
    0 <= sum_squares_entries entries.
Proof.
  induction entries as [|[[b n_i] r] rest IH]; intros Hf; simpl.
  - apply Z.le_refl.
  - inversion Hf as [|? ? Hh Hr]. simpl in Hh.
    apply Z.add_nonneg_nonneg.
    + apply Z.mul_nonneg_nonneg; assumption.
    + apply IH; exact Hr.
Qed.

Lemma fragmentation_deterrent :
  forall entries,
    Forall (fun e => 0 <= snd (fst e)) entries ->
    sum_squares_entries entries <=
    sum_rights_entries entries * sum_rights_entries entries.
Proof.
  induction entries as [|[[b n_i] r] rest IH]; intros Hf; simpl.
  - apply Z.le_refl.
  - inversion Hf as [|? ? Hh Hr]. simpl in Hh.
    pose proof (IH Hr) as IHrest.
    pose proof (sum_rights_entries_nonneg rest Hr) as Hsum_nn.
    set (s := sum_rights_entries rest) in *.
    (* Goal: n_i² + sum_squares ≤ (n_i + s) × (n_i + s) =
              n_i² + 2 × n_i × s + s². *)
    nia.
Qed.

(* -------------------------------------------------------------------------
   § Network-level tick: do_global_tick preserves network_wf

   The proof needs:
   1. Each baker's per-baker wf at [current_cycle n] survives
      tick_baker_cycle_end (via [tick_baker_cycle_end_wf]).
   2. The post-tick [current_cycle n + 1] still satisfies
      [wf_state (cycle + 1) s'] — by [wf_state_cycle_monotone] applied
      with [c <= c+1].
   3. The lifted "forall b" form is preserved: if [b] is in the post-pool
      list it's wf at cycle+1 via (1)+(2); if [b] is absent from BOTH
      pre and post lists, [net_lookup_bakers b post = initial_staking_state]
      which is wf at every nonneg cycle (and tick preserves the absent-set).

   Implementation: prove a helper [tick_all_bakers_wf] that says
   [tick_all_bakers cycle rho ps = Some ps'] AND, lifting everywhere,
   pre-baker wf at [cycle] gives post-baker wf at [cycle].  Then bump via
   monotonicity at the entry-point of [do_global_tick].
   ------------------------------------------------------------------------- *)

(** Stage B (2026-05-01): tick_all_bakers_with_sel preserves both pools_wf
    and net_selection_wf simultaneously.  The per-baker snap_in is read from
    [sel] and is non-negative by [net_sel_lookup_nonneg]; the per-baker
    [tick_baker_cycle_end_wf] then yields wf of the post-tick state at the
    same cycle.  The new snap_out = do_apply_limits s' has both components
    non-negative via [do_apply_limits_fst_nonneg] and [_snd_nonneg].
    Selection updates accumulate via [net_sel_update_entries_wf]. *)
Lemma tick_all_bakers_with_sel_wf :
  forall consensus_rights_delay cycle rho ps sel ps' sel',
    0 <= cycle ->
    0 <= rho ->
    param_wf_baker ->
    pools_wf cycle ps ->
    net_selection_wf sel ->
    tick_all_bakers_with_sel
      consensus_rights_delay cycle rho ps sel = Some (ps', sel') ->
    pools_wf cycle ps' /\ net_selection_wf sel'.
Proof.
  intros consensus_rights_delay cycle rho ps.
  induction ps as [|[k s] rest IH];
    intros sel ps' sel' Hcyc Hrho Hpwf Hwf Hsel Hstep.
  - simpl in Hstep. injection Hstep as <- <-. split; [constructor | exact Hsel].
  - simpl in Hstep.
    set (snap_in :=
      cmap_pair_get cycle
                    (net_sel_lookup_entries k sel)) in *.
    destruct (tick_baker_cycle_end_baker snap_in cycle rho s) as [s'|] eqn:Hps;
      [|discriminate].
    (* Path G (2026-05-01): snap_out is the UNCAPPED snap_value, not
       do_apply_limits's capped baking-power form. *)
    set (snap_out := snap_value_baker s') in *.
    set (inner := net_sel_lookup_entries k sel) in *.
    set (inner' :=
      cmap_pair_set (cycle + 1 + consensus_rights_delay) snap_out inner) in *.
    set (sel'' := net_sel_update_entries k inner' sel) in *.
    destruct (tick_all_bakers_with_sel
                consensus_rights_delay cycle rho rest sel'')
      as [[rest'' sel'''']|]
      eqn:Hrec; [|discriminate].
    injection Hstep as <- <-.
    inversion Hwf as [|? ? Hh Hr]; subst.
    simpl in Hh.
    (* Per-baker tick preserves wf at same cycle, given snap nonneg. *)
    assert (Hsnap_nn : 0 <= fst snap_in /\ 0 <= snd snap_in).
    { unfold snap_in. apply cmap_pair_get_nonneg.
      apply (net_sel_lookup_wf k _ Hsel). }
    destruct Hsnap_nn as [Hfr Hwdel].
    assert (Hwf_s' : wf_state cycle s').
    { eapply tick_baker_cycle_end_wf;
        [exact Hh | exact Hfr | exact Hwdel | exact Hpwf | exact Hps]. }
    (* Path G (2026-05-01): snap_value's components are non-negative under
       wf_state via simpler lemmas (snap_value_fst_nonneg / _snd_nonneg in
       ConsensusStakingSpec — no section vars, no anonymous Z slot to skip). *)
    assert (Hsnap_out_nn : 0 <= fst snap_out /\ 0 <= snd snap_out).
    { unfold snap_out.
      split.
      (* Finding 7j (2026-05-05): the leading [0] is the anon Z slot
         from [K_eff]'s Let-binding leak (same as other Spec lemmas
         that touch [K_eff]; cf. MEMORY.md Stage A+C lessons). *)
      - apply (snap_value_fst_nonneg 0 cycle s' Hpwf Hwf_s').
      - apply (snap_value_snd_nonneg 0 cycle s' Hpwf Hwf_s'). }
    destruct Hsnap_out_nn as [Hfo Hso].
    (* Updated selection sel'' is wf. *)
    assert (Hsel''_wf : net_selection_wf sel'').
    { unfold sel''. apply net_sel_update_entries_wf; [| exact Hsel].
      unfold inner'. apply Forall_cmap_pair_set;
        [exact Hfo | exact Hso |].
      unfold inner. apply (net_sel_lookup_wf k _ Hsel). }
    (* Recursive case. *)
    destruct (IH sel'' rest'' sel'''' Hcyc Hrho Hpwf Hr Hsel''_wf Hrec)
      as [Hps_rec Hsel_rec].
    split.
    + constructor; [simpl; exact Hwf_s' | exact Hps_rec].
    + exact Hsel_rec.
Qed.

Lemma do_global_tick_wf :
  forall consensus_rights_delay n rho n',
    network_wf n ->
    param_wf_baker ->
    do_global_tick consensus_rights_delay rho n = Some n' ->
    network_wf n'.
Proof.
  intros consensus_rights_delay n rho n' Hwf Hpwf Hop.
  unfold do_global_tick in Hop.
  destruct (Z.ltb rho 0) eqn:Hrho; [discriminate|].
  apply Z.ltb_ge in Hrho.
  destruct (tick_all_bakers_with_sel
              consensus_rights_delay (current_cycle n) rho
              (bakers n) (net_selection n))
    as [[ps' sel']|] eqn:Htick; [|discriminate].
  injection Hop as <-.
  destruct Hwf as [Hcyc [Hppre Hselpre]].
  pose proof (tick_all_bakers_with_sel_wf
                consensus_rights_delay
                (current_cycle n) rho (bakers n) (net_selection n) ps' sel'
                Hcyc Hrho Hpwf Hppre Hselpre Htick) as [Hppost Hselpost].
  unfold network_wf, pools_wf in *. simpl. repeat split.
  - lia.
  - eapply Forall_impl; [| exact Hppost].
    intros [b s] Hbs. simpl in Hbs |- *.
    eapply wf_state_cycle_monotone; [| exact Hbs]. lia.
  - exact Hselpost.
Qed.

(* =========================================================================
   § GP #7 — Cycle monotonicity (StakingSpec.tex, prop:cycle-monotone)

   Every non-tick network transition preserves [current_cycle].  Only
   [do_global_tick] bumps it (by 1).  Each lemma destructs the option
   match in the corresponding transition and either appeals to
   [net_update_preserves_cycle] (for transitions of the
   [Some (net_update b s' n)] shape) or reads the cycle off the
   explicit record construction.
   ========================================================================= *)

Lemma do_stake_net_preserves_cycle :
  forall b caller delta n n',
    do_stake_net b caller delta n = Some n' ->
    current_cycle n' = current_cycle n.
Proof.
  intros b caller delta n n' Hop.
  unfold do_stake_net in Hop.
  destruct (do_stake_baker b caller delta (net_lookup b n)); [|discriminate].
  injection Hop as <-. apply net_update_preserves_cycle.
Qed.

Lemma do_request_unstake_net_preserves_cycle :
  forall b caller tau n n',
    do_request_unstake_net b caller tau n = Some n' ->
    current_cycle n' = current_cycle n.
Proof.
  intros b caller tau n n' Hop.
  unfold do_request_unstake_net in Hop.
  destruct (do_request_unstake_baker b caller tau (current_cycle n)
              (net_lookup b n)); [|discriminate].
  injection Hop as <-. apply net_update_preserves_cycle.
Qed.

Lemma do_reward_net_preserves_cycle :
  forall b rho n n',
    do_reward_net b rho n = Some n' ->
    current_cycle n' = current_cycle n.
Proof.
  intros b rho n n' Hop.
  unfold do_reward_net in Hop.
  destruct (do_reward_baker _ rho (net_lookup b n)); [|discriminate].
  injection Hop as <-. apply net_update_preserves_cycle.
Qed.

Lemma do_attesting_reward_net_preserves_cycle :
  forall b rho n n',
    do_attesting_reward_net b rho n = Some n' ->
    current_cycle n' = current_cycle n.
Proof.
  intros b rho n n' Hop.
  unfold do_attesting_reward_net in Hop.
  destruct (Z.eqb (stk_last_activity (net_lookup b n)) (current_cycle n - 1)).
  - destruct (do_reward_baker _ rho (net_lookup b n)); [|discriminate].
    injection Hop as <-. apply net_update_preserves_cycle.
  - injection Hop as <-. reflexivity.
Qed.

Lemma do_denounce_net_preserves_cycle :
  forall b m level round mb rewarded n n',
    do_denounce_net b m level round mb rewarded n = Some n' ->
    current_cycle n' = current_cycle n.
Proof.
  intros b m level round mb rewarded n n' Hop.
  unfold do_denounce_net in Hop.
  destruct (do_denounce_baker m level round mb _ (current_cycle n)
              (net_lookup b n)); [|discriminate].
  injection Hop as <-. apply net_update_preserves_cycle.
Qed.

Lemma do_finalize_net_preserves_cycle :
  forall b staker c n n',
    do_finalize_net b staker c n = Some n' ->
    current_cycle n' = current_cycle n.
Proof.
  intros b staker c n n' Hop.
  unfold do_finalize_net in Hop.
  destruct (do_finalize_baker staker c (current_cycle n)
              (net_lookup b n)); [|discriminate].
  injection Hop as <-. apply net_update_preserves_cycle.
Qed.

Lemma do_change_delegate_net_preserves_cycle :
  forall b caller n n',
    do_change_delegate_net b caller n = Some n' ->
    current_cycle n' = current_cycle n.
Proof.
  intros b caller n n' Hop.
  unfold do_change_delegate_net in Hop.
  destruct (do_change_delegate_baker caller (current_cycle n)
              (net_lookup b n)); [|discriminate].
  injection Hop as <-. apply net_update_preserves_cycle.
Qed.

Lemma do_set_delegate_net_preserves_cycle :
  forall b caller n n',
    do_set_delegate_net b caller n = Some n' ->
    current_cycle n' = current_cycle n.
Proof.
  intros b caller n n' Hop.
  unfold do_set_delegate_net in Hop.
  destruct (do_set_delegate_baker b caller (net_lookup b n)); [|discriminate].
  injection Hop as <-. apply net_update_preserves_cycle.
Qed.

Lemma do_reactivate_net_preserves_cycle :
  forall b n n',
    do_reactivate_net b n = Some n' ->
    current_cycle n' = current_cycle n.
Proof.
  intros b n n' Hop.
  unfold do_reactivate_net in Hop.
  destruct (do_reactivate_baker (current_cycle n) (net_lookup b n));
    [|discriminate].
  injection Hop as <-. apply net_update_preserves_cycle.
Qed.

Lemma do_register_consensus_update_net_preserves_cycle :
  forall CKAD b new_pkh n n',
    do_register_consensus_update_net CKAD b new_pkh n = Some n' ->
    current_cycle n' = current_cycle n.
Proof.
  intros CKAD b new_pkh n n' Hop.
  unfold do_register_consensus_update_net in Hop.
  injection Hop as <-. simpl. reflexivity.
Qed.

Lemma do_denounce_batch_baker_preserves_cycle :
  forall m level round combined_n cycle entries n n',
    do_denounce_batch_baker m level round combined_n cycle entries n
      = Some n' ->
    current_cycle n' = current_cycle n.
Proof.
  intros m level round combined_n cycle entries.
  induction entries as [|[[b ni] rewarded] rest IH]; intros n n' Hop.
  - simpl in Hop. injection Hop as <-. reflexivity.
  - simpl in Hop.
    destruct (do_denounce_baker m level round (Double_attestation combined_n)
                _ cycle (net_lookup b n)) as [s'|] eqn:Hd; [|discriminate].
    apply IH in Hop. rewrite Hop. apply net_update_preserves_cycle.
Qed.

Lemma do_denounce_batch_net_preserves_cycle :
  forall m level round entries n n',
    do_denounce_batch_net m level round entries n = Some n' ->
    current_cycle n' = current_cycle n.
Proof.
  intros m level round entries n n' Hop.
  unfold do_denounce_batch_net in Hop.
  eapply do_denounce_batch_baker_preserves_cycle. eassumption.
Qed.

Lemma do_global_tick_bumps_cycle :
  forall consensus_rights_delay rho n n',
    do_global_tick consensus_rights_delay rho n = Some n' ->
    current_cycle n' = current_cycle n + 1.
Proof.
  intros consensus_rights_delay rho n n' Hop.
  unfold do_global_tick in Hop.
  destruct (Z.ltb rho 0); [discriminate|].
  destruct (tick_all_bakers_with_sel
              consensus_rights_delay (current_cycle n) rho
              (bakers n) (net_selection n)) as [[ps' sel']|]; [|discriminate].
  injection Hop as <-. simpl. reflexivity.
Qed.

(* =========================================================================
   § GP #12 — Consensus-key activation timing (StakingSpec.tex,
              prop:consensus-key-activation)

   T9 ([do_register_consensus_update_net]) registers [new_pkh] for baker
   [b] at activation cycle [current_cycle + ConsensusKeyActivationDelay
   + 1].  We discharge the LaTeX claim in two parts:

   (a) [register_consensus_writes_activation_entry]: the registration
       prepends the entry [(activation_cycle, new_pkh)] to [b]'s
       consensus history, with [activation_cycle = current_cycle n +
       ConsensusKeyActivationDelay + 1].

   (b) [historical_consensus_pre_activation]: for cycles [c] strictly
       less than [activation_cycle], [historical_consensus_pkh] returns
       the previous active key — the new entry is filtered out of the
       largest-key-≤-[c] scan because its key exceeds [c].

   The "from [activation_cycle] onward returns [new_pkh]" direction
   requires an additional invariant on the prior consensus history
   (no future-dated entry with key ∈ ([activation_cycle, +∞))) which
   proto enforces at the storage layer but the spec does not lift as
   a structural well-formedness clause.  Left out-of-scope of this
   property and tracked under F-23's closure record.
   ========================================================================= *)

Lemma register_consensus_writes_activation_entry :
  forall CKAD b new_pkh n n',
    do_register_consensus_update_net CKAD b new_pkh n = Some n' ->
    consensus_lookup_entries b (net_consensus n') =
      (current_cycle n + CKAD + 1, new_pkh)
      :: consensus_lookup_entries b (net_consensus n).
Proof.
  intros CKAD b new_pkh n n' Hop.
  unfold do_register_consensus_update_net in Hop.
  injection Hop as <-. simpl.
  induction (net_consensus n) as [|[k h0] rest IH]; simpl.
  - rewrite address_eqb_refl. reflexivity.
  - destruct (address_eqb k b) eqn:Hk; simpl.
    + apply address_eqb_eq in Hk. subst k.
      rewrite address_eqb_refl. reflexivity.
    + rewrite Hk. exact IH.
Qed.

Lemma historical_consensus_pre_activation :
  forall CKAD b new_pkh n n' c,
    do_register_consensus_update_net CKAD b new_pkh n = Some n' ->
    c < current_cycle n + CKAD + 1 ->
    historical_consensus_pkh b c n' = historical_consensus_pkh b c n.
Proof.
  intros CKAD b new_pkh n n' c Hop Hlt.
  unfold historical_consensus_pkh.
  rewrite (register_consensus_writes_activation_entry _ _ _ _ _ Hop).
  unfold consensus_at_or_before. simpl.
  destruct (Z.leb (current_cycle n + CKAD + 1) c) eqn:Hle.
  - apply Z.leb_le in Hle. lia.
  - reflexivity.
Qed.

(** GP #12 polish — post-activation direction (StakingSpec.tex,
    prop:consensus-key-activation).  At cycles [c >= activation_cycle],
    [historical_consensus_pkh] returns the newly-registered [new_pkh],
    provided that the prior consensus history has no future-dated
    entry with key in [(activation_cycle, c]].  The natural sufficient
    condition is: every prior entry has key [<= activation_cycle].

    Two builders:
    - [historical_consensus_at_activation] — at [c = activation_cycle]
      exactly: the new entry wins unconditionally (the largest-key
      sentinel can only be tied, not beaten, by prior entries with
      key [<= activation_cycle]; the [Z.ltb best_key k] update guard
      is strict, so the head-of-list new entry adopts and holds).
    - [historical_consensus_post_activation] — at [c >=
      activation_cycle]: requires the [Forall] dominance bound on
      prior entries.  This invariant is what proto's [register_update]
      enforces at the storage layer (it does not allow future-dated
      entries to be written ahead of the current cycle's rotation);
      lifting it as a structural [network_wf] clause is out of scope
      here and tracked under F-23's follow-up record. *)

(** Helper: if [best_key] already dominates every key in [h] (and is
    non-negative so the sentinel-comparison [Z.ltb best_key 0] is
    false), the aux scan returns [best_val] unchanged. *)
Lemma consensus_at_or_before_aux_dominated :
  forall cycle h best_key best_val,
    0 <= best_key ->
    Forall (fun '(k, _) => k <= best_key) h ->
    consensus_at_or_before_aux cycle h best_key best_val = best_val.
Proof.
  induction h as [|[k v] rest IH]; simpl; intros best_key best_val Hbk Hh.
  - reflexivity.
  - inversion Hh as [|? ? Hk Hrest]; subst.
    destruct (Z.leb k cycle) eqn:Hkc.
    + destruct (orb (Z.ltb best_key 0) (Z.ltb best_key k)) eqn:Hcond.
      * apply orb_true_iff in Hcond.
        destruct Hcond as [H1|H2].
        -- apply Z.ltb_lt in H1. lia.
        -- apply Z.ltb_lt in H2. lia.
      * apply IH; assumption.
    + apply IH; assumption.
Qed.

(** Specialisation: the new entry's key equals [cycle], so it
    dominates every entry whose key is [<= cycle]; combined with the
    [Z.leb k cycle = false] skip path, the dominance condition holds
    over ANY prior list at [c = activation_cycle].  We expose this as
    a simpler stand-alone form. *)
Lemma consensus_at_or_before_aux_at_max :
  forall cycle h best_val,
    0 <= cycle ->
    consensus_at_or_before_aux cycle h cycle best_val = best_val.
Proof.
  induction h as [|[k v] rest IH]; simpl; intros best_val Hcyc.
  - reflexivity.
  - destruct (Z.leb k cycle) eqn:Hkc.
    + apply Z.leb_le in Hkc.
      destruct (orb (Z.ltb cycle 0) (Z.ltb cycle k)) eqn:Hcond.
      * apply orb_true_iff in Hcond.
        destruct Hcond as [H1|H2].
        -- apply Z.ltb_lt in H1. lia.
        -- apply Z.ltb_lt in H2. lia.
      * apply IH. exact Hcyc.
    + apply IH. exact Hcyc.
Qed.

Lemma historical_consensus_at_activation :
  forall CKAD b new_pkh n n',
    do_register_consensus_update_net CKAD b new_pkh n = Some n' ->
    0 <= current_cycle n + CKAD + 1 ->
    historical_consensus_pkh b (current_cycle n + CKAD + 1) n' = new_pkh.
Proof.
  intros CKAD b new_pkh n n' Hop Hac_nn.
  unfold historical_consensus_pkh.
  rewrite (register_consensus_writes_activation_entry _ _ _ _ _ Hop).
  unfold consensus_at_or_before. simpl.
  rewrite Z.leb_refl. simpl.
  apply consensus_at_or_before_aux_at_max. exact Hac_nn.
Qed.

Lemma historical_consensus_post_activation :
  forall CKAD b new_pkh n n' c,
    do_register_consensus_update_net CKAD b new_pkh n = Some n' ->
    0 <= current_cycle n + CKAD + 1 ->
    current_cycle n + CKAD + 1 <= c ->
    Forall (fun '(k, _) => k <= current_cycle n + CKAD + 1)
           (consensus_lookup_entries b (net_consensus n)) ->
    historical_consensus_pkh b c n' = new_pkh.
Proof.
  intros CKAD b new_pkh n n' c Hop Hac_nn Hle Hpr.
  unfold historical_consensus_pkh.
  rewrite (register_consensus_writes_activation_entry _ _ _ _ _ Hop).
  unfold consensus_at_or_before. simpl.
  destruct (Z.leb (current_cycle n + CKAD + 1) c) eqn:Hac_c;
    [|apply Z.leb_le in Hle; rewrite Hle in Hac_c; discriminate].
  simpl.
  apply consensus_at_or_before_aux_dominated; [exact Hac_nn | exact Hpr].
Qed.

(* =========================================================================
   § GP #10 — Batch slash uniformity (StakingSpec.tex, prop:batch-uniformity)

   For any [do_denounce_batch_net m _ entries n] that succeeds with
   combined rights [N = sum_rights_entries entries], every per-baker
   pending entry written by the batch records the same percent
   [p_combined = do_slash_pct (Double_attestation N)] — independent of
   each baker's individual rights count [n_i].

   Structure:
   1. [do_denounce_batch_baker_preserves_other] — bakers absent from
      [entries] are not modified by the fold (baker-level isolation).
   2. [do_denounce_batch_baker_uniform_pct] — every baker present in
      [entries] has a head pending entry with [combined_p] after the
      fold.  Proof: induction over [entries] with case-split on whether
      the current baker also appears in the tail.
   3. [do_denounce_batch_net_uniform_pct] — the network-level lift over
      [sum_rights_entries entries] as the combined rights count.
   ========================================================================= *)

Lemma do_denounce_batch_baker_preserves_other :
  forall m level round combined_n cycle entries n n' b,
    do_denounce_batch_baker m level round combined_n cycle entries n
      = Some n' ->
    ~ In b (map (fun e => fst (fst e)) entries) ->
    net_lookup b n' = net_lookup b n.
Proof.
  intros m level round combined_n cycle entries.
  induction entries as [|[[b0 n_i0] rewarded0] rest IH];
    intros n n' b Hop Hnotin.
  - simpl in Hop. injection Hop as <-. reflexivity.
  - simpl in Hop. simpl in Hnotin.
    destruct (do_denounce_baker m level round (Double_attestation combined_n)
                                (address_eqb b0 rewarded0) cycle
                                (net_lookup b0 n))
      as [s'0|] eqn:Hs0; [|discriminate].
    assert (Hne : b0 <> b)
      by (intros Heq; apply Hnotin; left; exact Heq).
    assert (Hnotin_rest : ~ In b (map (fun e => fst (fst e)) rest))
      by (intros Hin; apply Hnotin; right; exact Hin).
    rewrite (IH _ _ _ Hop Hnotin_rest).
    apply net_lookup_update_other.
    apply address_eqb_neq. exact Hne.
Qed.

Lemma do_denounce_batch_baker_uniform_pct :
  forall m level round combined_n cycle entries n n',
    do_denounce_batch_baker m level round combined_n cycle entries n
      = Some n' ->
    forall b,
      In b (map (fun e => fst (fst e)) entries) ->
      exists is_self rest_pending,
        stk_pending (net_lookup b n') =
          (m, (do_slash_pct (Double_attestation combined_n), is_self))
          :: rest_pending.
Proof.
  intros m level round combined_n cycle entries.
  induction entries as [|[[b0 n_i0] rewarded0] rest IH];
    intros n n' Hop b Hin.
  - simpl in Hin. contradiction.
  - simpl in Hop. simpl in Hin.
    destruct (do_denounce_baker m level round (Double_attestation combined_n)
                                (address_eqb b0 rewarded0) cycle
                                (net_lookup b0 n))
      as [s'0|] eqn:Hs0; [|discriminate].
    destruct Hin as [Heq_b | Hin_rest].
    + (* b = b0 *)
      subst b0.
      destruct (in_dec (list_eq_dec Z.eq_dec) b
                       (map (fun e => fst (fst e)) rest)) as [Hi|Hni].
      * (* b also in rest: IH handles it (may re-overwrite, still combined_p) *)
        apply (IH (net_update b s'0 n) n' Hop b Hi).
      * (* b only at head: recursion preserves net_lookup b *)
        rewrite (do_denounce_batch_baker_preserves_other
                   m level round combined_n cycle rest
                   (net_update b s'0 n) n' b Hop Hni).
        rewrite net_lookup_update_same.
        exists (address_eqb b rewarded0).
        exists (stk_pending (net_lookup b n)).
        apply (do_denounce_combined_head _ _ _ _ _ _ _ _ Hs0).
    + (* b ∈ rest *)
      apply (IH (net_update b0 s'0 n) n' Hop b Hin_rest).
Qed.

Lemma do_denounce_batch_net_uniform_pct :
  forall m level round entries n n',
    do_denounce_batch_net m level round entries n = Some n' ->
    forall b,
      In b (map (fun e => fst (fst e)) entries) ->
      exists is_self rest_pending,
        stk_pending (net_lookup b n') =
          (m, (do_slash_pct
                 (Double_attestation (sum_rights_entries entries)),
               is_self))
          :: rest_pending.
Proof.
  intros m level round entries n n' Hop b Hin.
  unfold do_denounce_batch_net in Hop.
  eapply do_denounce_batch_baker_uniform_pct; eassumption.
Qed.

(* =========================================================================
   § Slash isolation

   A consequence of the structural definition: a transition applied
   to baker [b] does not modify any other baker's state.
   ========================================================================= *)

Lemma net_step_isolates :
  forall (op : staking_state -> option staking_state) (b b' : address)
         (n : network_state),
    address_eqb b b' = false ->
    forall s', op (net_lookup b n) = Some s' ->
               net_lookup b' (net_update b s' n) = net_lookup b' n.
Proof.
  intros op b b' n Hne s' _.
  apply net_lookup_update_other. exact Hne.
Qed.

End NetworkConsensusStaking.
