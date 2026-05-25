(** ConsensusStakingSpec — Layer 1: Abstract relational specification
    for the Tezos consensus staking mechanism.

    Source of truth: StakingSpec.tex (§§ 1–6).

    Transitions T1–T7 are total functions returning [option staking_state]
    (None = guard failure).  Well-formedness [wf_state] is a conjunction of
    Prop.  All eleven key properties (P1/T1–T7, P2–P11) are proved at Qed
    in this file. *)

From Stdlib Require Import ZArith List Bool Lia.
Import ListNotations.
Open Scope Z_scope.
Open Scope bool_scope.

Require Import StakingSpec.StakingTypes.
Require Import StakingSpec.Shares.

(* =========================================================================
   § Ceiling integer division (a, b > 0)
   ========================================================================= *)

Definition ceil_div (a b : Z) : Z := (a + b - 1) / b.

(* =========================================================================
   § Cycle map — finite partial map Z → Z with default 0
   ========================================================================= *)

Definition cycle_map := list (Z * Z).

Fixpoint cmap_get (c : Z) (m : cycle_map) : Z :=
  match m with
  | []             => 0
  | (k, v) :: rest => if Z.eqb k c then v else cmap_get c rest
  end.

Fixpoint cmap_set (c v : Z) (m : cycle_map) : cycle_map :=
  match m with
  | []             => [(c, v)]
  | (k, w) :: rest =>
      if Z.eqb k c then (k, v) :: rest
      else (k, w) :: cmap_set c v rest
  end.

(* =========================================================================
   § Cycle-pair map — finite partial map Z → (Z * Z) with default (0, 0)

   Finding 7b Phase 2v2 (2026-04-29).  Stores the per-cycle snapshot of
   [Stake_repr.t = (frozen, weighted_delegated)] consumed by
   [Shared_stake.compute_reward_distrib] in proto.  Mirrors the
   write-at-[c + RightsDelay - 1] / read-at-[current - (RightsDelay - 1)]
   pattern already used by [stk_initial_frz] for the unforbid check, so the
   reward-time read at cycle K corresponds to the snap written at end of
   cycle [K - 2*(RightsDelay - 1)] — i.e., RightsDelay cycles ago when
   RightsDelay = 2 = consensus_rights_delay.  See JOURNAL §"Finding 7b
   Phase 2v2" for the timing derivation.
   ========================================================================= *)

Definition cmap_pair := list (Z * (Z * Z)).

Fixpoint cmap_pair_get (c : Z) (m : cmap_pair) : Z * Z :=
  match m with
  | []             => (0, 0)
  | (k, v) :: rest => if Z.eqb k c then v else cmap_pair_get c rest
  end.

Fixpoint cmap_pair_set (c : Z) (v : Z * Z) (m : cmap_pair) : cmap_pair :=
  match m with
  | []             => [(c, v)]
  | (k, w) :: rest =>
      if Z.eqb k c then (k, v) :: rest
      else (k, w) :: cmap_pair_set c v rest
  end.

(* =========================================================================
   § Unstake request record
   ========================================================================= *)

Record unstake_req := {
  ureq_staker : address;
  ureq_cycle  : Z;
  ureq_tez    : Z;
}.

(* =========================================================================
   § Misbehaviour type  (§4, Def [Misbehaviour])
   ========================================================================= *)

Inductive misbehaviour : Type :=
  | Double_baking         : misbehaviour
  | Double_attestation    : Z -> misbehaviour
    (** n = double-attested slots *)
  | Double_preattestation : Z -> misbehaviour.
(** F-10 closure (gate fix-before-step-2, 2026-05-08): tag-only kind
    type, used as a key component of [stk_already_denounced] for the
    per-(level, round, kind, baker) dedup that mirrors proto's
    [Already_denounced_storage].  The numeric [n] field of the
    misbehaviour ADT is intentionally NOT part of the key — proto's
    dedup is per-kind, independent of the rights count. *)
Inductive mb_kind : Set :=
  | DK_double_baking      : mb_kind
  | DK_double_attestation : mb_kind
  | DK_double_preattestation : mb_kind.

Definition mb_kind_of (mb : misbehaviour) : mb_kind :=
  match mb with
  | Double_baking            => DK_double_baking
  | Double_attestation _     => DK_double_attestation
  | Double_preattestation _  => DK_double_preattestation
  end.

Definition mb_kind_eqb (k1 k2 : mb_kind) : bool :=
  match k1, k2 with
  | DK_double_baking, DK_double_baking
  | DK_double_attestation, DK_double_attestation
  | DK_double_preattestation, DK_double_preattestation => true
  | _, _ => false
  end.

(** Lookup whether [(m, level, round, kind)] has been recorded.  Used
    by [do_denounce] Guard 4' (per-(level, round, kind) dedup,
    mirroring proto's [Already_denounced_storage.already_denounced_aux]). *)
Fixpoint already_denounced
    (m level round : Z) (kind : mb_kind)
    (xs : list (Z * Z * Z * mb_kind)) : bool :=
  match xs with
  | [] => false
  | (m', l, r, k) :: rest =>
      if andb (Z.eqb m m')
        (andb (Z.eqb level l)
              (andb (Z.eqb round r) (mb_kind_eqb kind k)))
      then true
      else already_denounced m level round kind rest
  end.
    (** n = double-preattested slots.  Finding F-09 cosmetic-axis
        closure (lens-1 second-pass top-5, 2026-05-08): proto's
        [Slash_percentage.get] routes
        [Double_attesting | Double_preattesting] through the SAME
        [for_double_attestation] formula (slash_percentage.ml:51).
        Spec mirrors this with an identical formula in
        [do_slash_pct].  Adding the constructor fixes the structural
        ADT-coverage gap without changing slash arithmetic.  DAL
        fraud is OUT OF SCOPE for this constructor — proto's DAL
        denunciation does NOT extend [Misbehaviour_repr.kind] (see
        proto's [Dal_already_denounced_storage] which lives on a
        separate axis); DAL fraud is reward-forfeit (not frozen
        slash) and is deferred to the DAL formal project (F-09 DAL
        axis + F-46). *)

(* =========================================================================
   § Staking state  (§3, Def [Staking state])
   ========================================================================= *)

Record staking_state := {
  stk_staked_frozen : Z;
  stk_total_shares  : Z;
  stk_self_stake    : Z;
  (** Finding 7l (2026-05-06, session 58): the [stk_baker_edge] field
      was retired and merged into [stk_self_stake].  Proto's
      [stake_storage.ml::add_frozen_stake_only_call_from_token] routes
      both [Frozen_staker_repr.Baker] and [Frozen_staker_repr.Baker_edge]
      tokens to the SAME [own_frozen] storage bucket via
      [add_own_frozen_stake] (line 149-156), so the spec's prior
      separation diverged from proto by ~42 mutez per cycle-end at max
      edge (S18 reproducer).  See [apply_reward] below for the merge
      site.  Classification (a') from CONFORMANCE_POLICY §Phase 2. *)
  stk_delegated     : Z;
  stk_min_delegated_in_cycle : Z;          (** Finding 7d (2026-05-04): live
                                               running min of [stk_delegated]
                                               within the CURRENT cycle.  Reset
                                               to [stk_delegated] at every
                                               [tick_baker_cycle_end].  Updated
                                               by [do_stake] and other ops
                                               that decrease [stk_delegated].
                                               Distinct from [stk_snap_min]
                                               below (snap-archived value). *)
  stk_snap_min      : Z;                   (** Option B (2026-05-04): archived
                                               cycle-end min, captured from
                                               [stk_min_delegated_in_cycle] at
                                               the END of [tick_baker_cycle_end]
                                               BEFORE the reset for the next
                                               cycle.  Mirrors proto's frozen
                                               [Full_staking_balance_repr.
                                               min_delegated_in_cycle] for the
                                               just-ended cycle.  [snap_value]
                                               reads this (divided by W) so the
                                               selection snap matches proto's
                                               [stake_for_cycle / apply_limits]
                                               output exactly.  Pass-through on
                                               all transitions except
                                               [tick_baker_cycle_end]. *)
  stk_ledger        : staker_map;          (** per-staker share balances      *)
  stk_queue         : list unstake_req;    (** pending withdrawal requests     *)
  stk_unstaked_frz  : cycle_map;           (** per-cycle withdrawal buckets    *)
  stk_initial_frz   : cycle_map;           (** snapshot at cycle start         *)
  stk_forbidden     : bool;
  stk_pending       : list (Z * (Z * bool));
  (** Pending denunciations: each entry is
      [(misbehaviour_cycle, (slash_pct, is_self_denounce))].  The
      [is_self_denounce] flag closes Finding F-12 (lens-1 top-5,
      2026-05-08): when [rewarded] (the address that proto credits
      with the [1/(G+2)] slash reward) equals the misbehaving
      delegate, [apply_one_pending] deducts only [burn_only =
      floor(full_slash × (G+1) / (G+2))] from frozen (= proto's net
      effect on the misbehaving baker post-reward refund).  Otherwise
      deducts full slash.  Cross-baker reward credit (when [rewarded]
      is a different baker / contract) is out of scope today: spec
      under-credits the rewarded address; the gap is in cross-baker
      composition, not in the slashed baker's net loss.  *)
  stk_slash_hist    : cycle_map;           (** cumulative slash % per cycle    *)
  stk_last_activity : Z;                   (** last cycle with baker activity — Finding 4f / §3' *)
  stk_deactivated   : bool;                (** auto-set after TolerableInactivity
                                               cycles of silence; mirrors proto's
                                               [Active_delegates_with_minimal_stake]
                                               removal via [set_inactive]       *)
  stk_delegated_set : list address;        (** Finding 6 + Mandate A.3 multi-staker
                                               (2026-04-22): list of addresses that
                                               currently delegate to the baker.
                                               Gates the external case of [do_stake];
                                               populated by [do_set_delegate] (T8);
                                               emptied of [caller] by [do_change_delegate]
                                               (T7, rename: Undelegate).  Per-address
                                               mirror of proto's [Contract_delegate_storage]. *)
  stk_already_denounced : list (Z * Z * Z * mb_kind);
  (** F-10 closure (gate fix-before-step-2, 2026-05-08): per-baker
      record of [(misbehaviour_cycle, level, round, kind)] tuples for
      previously-applied denunciations.  Mirrors proto's
      [Storage.Already_denounced] keyed by
      [(cycle, (level, round), delegate)] with a 3-bool record (one
      flag per kind).  Spec's per-baker abstraction makes the delegate
      implicit; the kind is encoded as [mb_kind].  Gated by
      [do_denounce] Guard 4' to drop duplicate denunciations against
      the same (level, round, kind) on this baker — proto's silent-
      ignore branch at [delegate_slashed_deposits_storage.ml:51-75].
      Set semantics (presence = denounced); [already_denounced] is
      the lookup function. *)
  (* Stage B (2026-05-01): the per-baker [stk_active_stake_snap : cmap_pair]
     field that Phase 2v2 introduced has been lifted to a network-level
     [net_selection : list (address * cmap_pair)] field on [network_state]
     (see [NetworkStakingSpec.v]).  All bakers' snapshots are now refreshed
     atomically by [do_global_tick], mirroring proto's
     [Stake_distribution.snapshot_at_cycle_end] storage update.  Closes the
     residual baker_2 undershoot from Phase 2v3. *)
}.

Definition initial_staking_state : staking_state := {|
  stk_staked_frozen := 0;
  stk_total_shares  := 0;
  stk_self_stake    := 0;
  stk_delegated     := 0;
  stk_min_delegated_in_cycle := 0;
  stk_snap_min      := 0;
  stk_ledger        := [];
  stk_queue         := [];
  stk_unstaked_frz  := [];
  stk_initial_frz   := [];
  stk_forbidden     := false;
  stk_pending       := [];
  stk_slash_hist    := [];
  stk_last_activity := 0;
  stk_deactivated   := false;
  stk_delegated_set := [];
  stk_already_denounced := [];
|}.

(* =========================================================================
   § Well-formedness  (§3, Def [Well-formed state])

   Defined OUTSIDE Section ConsensusStaking so that lemmas proved here are
   not contaminated by the section's Let K_eff / Let T_thrs bindings.  In
   Rocq 9.1, any tactic (including lia) that runs inside a section with Let
   bindings may include those bindings in its proof term, causing the exported
   lemma to acquire extra explicit Z parameters.  wf_state and these helpers
   reference no section variables, so they belong before the section.
   ========================================================================= *)

(** Stage A+C (2026-04-30): [wf_state] is now parameterized by an external
    [cycle : Z] supplied by [network_state.current_cycle].  C8 and C9 reference
    the parameter directly rather than the (now removed) [stk_cycle] field.
    Stage B (2026-05-01): C12 (snap non-negativity) dropped — the
    [stk_active_stake_snap] field has been lifted to network-level
    [net_selection]; its invariant now lives in [NetworkStakingSpec.network_wf]
    as [net_selection_wf]. *)
Definition wf_state (cycle : Z) (sigma : staking_state) : Prop :=
  (** C1  *) 0 <= stk_staked_frozen sigma /\
  (** C2  *) 0 <= stk_total_shares sigma /\
  (** C3  *) 0 <= stk_self_stake sigma /\
  (** C4  Finding 7l (2026-05-06): retired — was [0 <= stk_baker_edge
          sigma], the field merged into [stk_self_stake] (C3 covers the
          merged invariant). *)
  (** C5  *) Forall (fun p => 0 <= snd p) (stk_ledger sigma) /\
  (** C6  *) staker_sum (stk_ledger sigma) = stk_total_shares sigma /\
  (** C7  *) Forall (fun p => 0 <= snd p) (stk_unstaked_frz sigma) /\
  (** C8  *) Forall (fun r => 0 <= ureq_tez r /\
                              0 <= ureq_cycle r /\
                              ureq_cycle r <= cycle)
                    (stk_queue sigma) /\
  (** C9  *) Forall (fun mp => fst mp <= cycle)
                    (stk_pending sigma) /\
  (** C10 *) (stk_forbidden sigma = false -> stk_pending sigma = []) /\
  (** C11 *) 0 <= stk_delegated sigma /\
  (** C12 *) 0 <= stk_min_delegated_in_cycle sigma /\
  (** C13 *) 0 <= stk_snap_min sigma.

Lemma initial_state_wf : forall c, 0 <= c -> wf_state c initial_staking_state.
Proof.
  intros c Hc.
  unfold wf_state, initial_staking_state; simpl.
  repeat split; try lia; auto.
Qed.

(** F-44 closure (lens-1 second-pass top-5, 2026-05-08): mutating
    [stk_last_activity] preserves [wf_state] because no [wf_state]
    conjunct references the field.  Used by [do_reward_net] to bump
    the proposer's activity timestamp without disturbing wf-state
    invariants. *)
Lemma wf_state_set_last_activity : forall cycle sigma c,
  wf_state cycle sigma ->
  wf_state cycle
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
  intros cycle sigma c Hwf.
  unfold wf_state in *; simpl.
  exact Hwf.
Qed.

(** Stage A+C (2026-04-30): cycle monotonicity.  Since C8 and C9 use [<=]
    upper bounds on [cycle] (queue entries and pending denunciations are
    historical and stay valid as the network cycle advances), [wf_state]
    is monotone in [cycle].  Used in [NetworkStakingSpec.do_global_tick]
    to lift per-baker well-formedness from [cycle] to [cycle + 1]. *)
Lemma wf_state_cycle_monotone : forall c c' sigma,
  c <= c' ->
  wf_state c sigma ->
  wf_state c' sigma.
Proof.
  intros c c' sigma Hle Hwf.
  unfold wf_state in *.
  destruct Hwf as
    [HC1 [HC2 [HC3 [HC5 [HC6 [HC7 [HC8 [HC9 [HC10 [HC11 [HC12 HC13]]]]]]]]]]].
  assert (HC8' : Forall (fun r => 0 <= ureq_tez r /\
                                   0 <= ureq_cycle r /\
                                   ureq_cycle r <= c')
                        (stk_queue sigma)).
  { eapply Forall_impl; [| exact HC8].
    intros r [Ht [Huc Hu]]. repeat split; [exact Ht | exact Huc |].
    apply Z.le_trans with c; [exact Hu | exact Hle]. }
  assert (HC9' : Forall (fun mp => fst mp <= c') (stk_pending sigma)).
  { eapply Forall_impl; [| exact HC9].
    intros mp Hmp.
    apply Z.le_trans with c; [exact Hmp | exact Hle]. }
  refine (conj HC1 (conj HC2 (conj HC3 (conj HC5 (conj HC6 (conj HC7
    (conj HC8' (conj HC9' (conj HC10 (conj HC11 (conj HC12 HC13)))))))))));
    assumption.
Qed.

(** Helper: extract 0 <= z from Z.ltb z 0 = false.
    Placed before the section to avoid Let-binding contamination. *)
Lemma ltb_false_nonneg : forall z, Z.ltb z 0 = false -> 0 <= z.
Proof.
  intros z H.
  destruct (Z.le_gt_cases 0 z) as [Hz | Hz]. exact Hz.
  exfalso.
  assert (Htrue : (z <? 0) = true) by (apply Z.ltb_lt; lia).
  congruence.
Qed.

(** Helper: extract b <= a from Z.ltb a b = false.
    Placed before the section to avoid Let-binding contamination. *)
Lemma ltb_false_le : forall a b, Z.ltb a b = false -> b <= a.
Proof.
  intros a b H.
  destruct (Z.le_gt_cases b a) as [Hba | Hba]. exact Hba.
  exfalso.
  assert (Htrue : Z.ltb a b = true) by (apply Z.ltb_lt; exact Hba).
  congruence.
Qed.

(* =========================================================================
   § Structural helpers — OUTSIDE Section ConsensusStaking
   (same contamination-avoidance reason as wf_state above)
   ========================================================================= *)

(** staker_sum is non-negative when all entries are non-negative. *)
Lemma staker_sum_nonneg_forall : forall m,
  Forall (fun p => 0 <= snd p) m ->
  0 <= staker_sum m.
Proof.
  intros m H.
  induction m as [| [k v] rest IH].
  - cbn [staker_sum]. change Z.zero with 0. lia.
  - inversion H as [| ? ? Hv Hrest]. simpl in Hv.
    cbn [staker_sum].
    assert (0 <= staker_sum rest) by (apply IH; exact Hrest). lia.
Qed.

(** staker_lookup a m <= staker_sum m when all entries are non-negative. *)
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

(** cmap_get is non-negative when all entries are non-negative. *)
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

(** cmap_set preserves the non-negativity Forall when the new value is non-negative. *)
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

(** Phase 2v2: cmap_pair_set preserves the C12-style Forall when the new
    pair has both components non-negative. *)
Lemma Forall_cmap_pair_set : forall c v m,
  0 <= fst v -> 0 <= snd v ->
  Forall (fun p => 0 <= fst (snd p) /\ 0 <= snd (snd p)) m ->
  Forall (fun p => 0 <= fst (snd p) /\ 0 <= snd (snd p)) (cmap_pair_set c v m).
Proof.
  intros c v m Hf Hs Hm.
  induction m as [| [k w] rest IH].
  - simpl. constructor. simpl. split; assumption. constructor.
  - inversion Hm as [| ? ? Hw Hrest]. simpl in Hw.
    simpl. destruct (Z.eqb k c).
    + constructor. simpl. split; assumption. exact Hrest.
    + constructor. simpl. exact Hw. apply IH. exact Hrest.
Qed.

(** Phase 2v2: cmap_pair_get yields a non-negative pair when the cmap is
    C12-shaped.  Default (0, 0) on lookup miss is itself non-negative. *)
Lemma cmap_pair_get_nonneg : forall c m,
  Forall (fun p => 0 <= fst (snd p) /\ 0 <= snd (snd p)) m ->
  0 <= fst (cmap_pair_get c m) /\ 0 <= snd (cmap_pair_get c m).
Proof.
  intros c m Hm.
  induction m as [| [k v] rest IH].
  - simpl. split; lia.
  - inversion Hm as [| ? ? Hv Hrest]. simpl in Hv.
    simpl. destruct (Z.eqb k c).
    + exact Hv.
    + apply IH. exact Hrest.
Qed.

(* =========================================================================
   § Ceiling division helpers  (no section variables)
   ========================================================================= *)

Lemma ceil_div_nonneg : forall a b, 0 <= a -> 0 < b -> 0 <= ceil_div a b.
Proof.
  intros a b Ha Hb. unfold ceil_div.
  apply Z_div_nonneg_nonneg; lia.
Qed.

Lemma ceil_div_le : forall a b q, 0 < b -> a <= q * b -> ceil_div a b <= q.
Proof.
  intros a b q Hb Hle. unfold ceil_div.
  assert (H : (a + b - 1) / b < q + 1).
  { apply Z.div_lt_upper_bound. exact Hb. lia. }
  lia.
Qed.

(* =========================================================================
   § Budget invariant helpers  (before Section to avoid Let contamination)
   ========================================================================= *)

(** Sum of unstake-request tez amounts at cycle c in queue q. *)
Fixpoint queue_tez_for (c : Z) (q : list unstake_req) : Z :=
  match q with
  | []     => 0
  | r :: rest =>
      (if Z.eqb (ureq_cycle r) c then ureq_tez r else 0) +
      queue_tez_for c rest
  end.

(** Bucket accounting invariant: for each cycle c, the sum of unstake-request
    amounts at cycle c does not exceed the corresponding frozen bucket uf[c]. *)
Definition budget_ok (sigma : staking_state) : Prop :=
  forall c, queue_tez_for c (stk_queue sigma) <= cmap_get c (stk_unstaked_frz sigma).

(* =========================================================================
   § Parameters  (§2, Def [Protocol parameters])
   ========================================================================= *)

Section ConsensusStaking.

(** Timing.
    D          = finalize_delay = consensus_rights_delay + slashing_delay + 1
                 (gates [Finalize] via [c + D + R]).
    R          = max_slashing_period (denounce window).
    Sp         = slashable_deposits_period (how long unstaked tez remains
                 slashable).
    RightsDelay = consensus_rights_delay.  Gates the cycle at which
                 [initial_frz[·]] becomes the reference snapshot for the
                 [stake_ok] unforbid check — matching proto_alpha's
                 [forbidden_delegates_storage.should_unforbid], which reads
                 the rights-selection snapshot from [consensus_rights_delay]
                 cycles back (see Finding 4). *)
Variable D R Sp RightsDelay TolerableInactivity : Z.
(** Protocol-wide staking limits *)
Variable G L W : Z.
(** Baker-configurable *)
Variable K E : Z.
(** Slashing *)
Variable P p_db N : Z.

(** Derived constants *)
Let K_eff  : Z := Z.min (G * 1000000) K.
(** Finding 7m (2026-05-06, sessions 58/58b/59 — full closure).
    Aligned with proto's [Slash_percentage.for_double_attestation]'s
    [threshold_max] (`slash_percentage.ml:30-34`).  Proto computes
    [threshold_max = 1 + ((committee_size - 1) / denominator)] where
    [denominator = 3] under default [max_slashing_threshold = 1/3].
    Surfaced by S17 regression at N = 67 (spec 22 vs proto 23 under
    pre-7m floor formula).

    Session 59 (2026-05-06): precision-axis closure.  Spec's [Pct.t]
    is now interpreted at 0.01% precision (10000 = 100%), matching
    proto's [Percentage.t] encoding.  [do_slash_pct (Double_attestation
    n)] now uses [ceil_div] to mirror [Percentage.mul_q_bounded
    ~round:`Up] exactly.  Together with this thresholdaxis fix, the
    spec's slash-percentage arithmetic is bit-exact lockstep with
    proto. *)
Let T_thrs : Z := 1 + ((N - 1) / 3).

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
   § Helpers  (§4)
   ========================================================================= *)

(** Allowed external frozen balance  (§2, Def [Allowed external frozen balance]) *)
Definition allowed_ext (sigma : staking_state) : Z :=
  Z.min (stk_staked_frozen sigma)
        ((stk_self_stake sigma * K_eff) / 1000000).

(** Allowed-ext helper lemmas — moved here from §"Helper lemmas"
    (Finding 7j, session 50, 2026-05-05) so they precede [snap_value
    _fst_nonneg] / [snap_value_snd_nonneg] which now use them.  Coq
    requires forward-declarations within a section, so these must
    appear before the consumers. *)
Lemma allowed_ext_le_staked_frozen : forall sigma,
  allowed_ext sigma <= stk_staked_frozen sigma.
Proof. intros sigma. unfold allowed_ext. apply Z.le_min_l. Qed.

Lemma allowed_ext_nonneg : forall sigma,
  param_wf ->
  0 <= stk_self_stake sigma ->
  0 <= stk_staked_frozen sigma ->
  0 <= allowed_ext sigma.
Proof.
  intros sigma Hpwf HC3 HC1.
  destruct Hpwf as [_ [_ [_ [_ [_ [_ [HG [_ [_ [HK _]]]]]]]]]].
  unfold allowed_ext. apply Z.min_glb. exact HC1.
  apply Z_div_nonneg_nonneg.
  - apply Z.mul_nonneg_nonneg. exact HC3.
    unfold K_eff. apply Z.min_glb.
    + apply Z.mul_nonneg_nonneg. exact HG. lia.
    + exact HK.
  - lia.
Qed.

(** Share minting  (§4, Def [Share minting])
    Parameters: delta = tez in; sf = staked_frozen; ts = total_shares *)
Definition do_mint (delta sf ts : Z) : Z :=
  if Z.eqb ts 0 then delta else (delta * ts) / sf.

(** Share redemption  (§4, Def [Share redemption])
    Parameters: u = shares to redeem; sf = staked_frozen; ts = total_shares *)
Definition do_redeem (u sf ts : Z) : Z :=
  if Z.eqb ts 0 then 0 else (u * sf) / ts.

(** Baking stake = apply_limits(sigma)  (§4, Def [Baking stake — apply limits])
    Returns (frozen, weighted_delegated). *)
Definition do_apply_limits (sigma : staking_state) : Z * Z :=
  let F      := stk_self_stake sigma in
  let A      := allowed_ext sigma in
  let d1     := stk_delegated sigma + (stk_staked_frozen sigma - A) in
  let d_eff  := Z.min d1 (F * L) in
  let wdel   := d_eff / W in
  (F + A, wdel).

(** Baking power  (§4, Def [Baking power]) *)
Definition do_baking_power (sigma : staking_state) : Z :=
  let '(frozen, wdel) := do_apply_limits sigma in frozen + wdel.

(** Snap value for [net_selection]  (Path G, 2026-05-01;
    Finding 7j enrichment, session 50, 2026-05-05).

    Returns the [(frozen, weighted_delegated)] pair that proto's
    [Delegate_sampler.select_new_distribution_at_cycle_end] stores in
    [selected_distribution_for_cycle], computed via
    [Stake_context.get_delegate_stake_from_staking_balance]
    ([stake_context.ml:43-71]).  Mirrors [do_apply_limits] structurally —
    same over-staking cap (via [allowed_ext]) and same over-delegation
    cap [F * L] — but uses the cycle-end-archived [stk_snap_min] instead
    of the live [stk_delegated] as the delegation source.

    Frozen component:    [F + A]  where [A = allowed_ext sigma] is the
                         AI-cap-clipped staked frozen (= proto's
                         [allowed_staked_frozen]).
    Weighted-delegated:  [d_eff / W] where
                         [d1    = stk_snap_min + (staked_frozen - A)]
                                  (archived min + overstaked redirect)
                         [d_eff = min(d1, F * L)]
                                  (over-delegation cap).

    Pre-7j (sessions 39, 44) used the raw [(F + staked_frozen,
    stk_snap_min / W)], skipping both caps.  That undercounted weight
    when over-staking redirected stake into delegated, and over-counted
    when over-delegation capped delegated below the raw min.  In the
    Phase 6.4 reproducer, the over-delegation cap binds at end-of-cycle
    -10 (post-slash own_frozen drops to 190B; cap = 190B × L = 3.61T <
    raw 3.769T), causing baker_0's snap[13] to overshoot proto by
    ~52B mutez (= [(raw - F·L) / W]).  See [project_staking_finding
    _7j_diagnosis.md] for the full empirical decomposition.

    [snap_value] is consumed by [NetworkStakingSpec.tick_all_bakers_with
    _sel] (snap-write at end-of-cycle) and indirectly by
    [do_reward_net] (snap-read for reward distribution).

    Option B + stk_snap_min separation (2026-05-04) preserved:
    - [stk_min_delegated_in_cycle]: tracks the running min during the
      CURRENT cycle (gets reset at every [tick_baker_cycle_end]).
    - [stk_snap_min]: archived value of the just-ended cycle's min,
      captured at end of [tick_baker_cycle_end] BEFORE the reset.
    Floor-divide happens once HERE, mirroring proto's single
    [apply_limits] step. *)
Definition snap_value (sigma : staking_state) : Z * Z :=
  let F      := stk_self_stake sigma in
  let A      := allowed_ext sigma in
  let d1     := stk_snap_min sigma + (stk_staked_frozen sigma - A) in
  let d_eff  := Z.min d1 (F * L) in
  let wdel   := d_eff / W in
  (F + A, wdel).

(** [snap_value]'s frozen component is non-negative under [wf_state]
    + [param_wf].  Frozen = [F + A] where [A = allowed_ext sigma].
    [F ≥ 0] from C3, [A ≥ 0] from [allowed_ext_nonneg] (needs param_wf
    for [G ≥ 0] and [K ≥ 0] in [K_eff]).  Finding 7j (2026-05-05): now
    requires [param_wf] since the body uses [allowed_ext]. *)
Lemma snap_value_fst_nonneg : forall cycle sigma,
  param_wf ->
  wf_state cycle sigma -> 0 <= fst (snap_value sigma).
Proof.
  intros cycle sigma Hpwf Hwf.
  destruct Hwf as [HC1 [_ [HC3 _]]].
  unfold snap_value. simpl.
  apply Z.add_nonneg_nonneg.
  - exact HC3.
  - apply allowed_ext_nonneg; [exact Hpwf | exact HC3 | exact HC1].
Qed.

(** [snap_value]'s wdel component is non-negative under [wf_state] +
    [param_wf].  wdel = [d_eff / W] where
    [d_eff = min(stk_snap_min + (staked_frozen - A), F * L)].
    Non-negativity:
      - [F * L ≥ 0]    from C3 + [param_wf]'s [0 ≤ L].
      - [stk_snap_min ≥ 0]                from C13.
      - [staked_frozen - A ≥ 0]           from [allowed_ext_le_staked
        _frozen] (A ≤ staked_frozen).
      - so [d1 ≥ 0] and [d_eff = min(d1, F·L) ≥ 0].
      - Finally [d_eff / W ≥ 0] via [Z_div_nonneg_nonneg] under
        [param_wf]'s [1 ≤ W].
    Finding 7j (2026-05-05): swapped premise from [0 < W] to
    [param_wf] since we now also need [0 ≤ L] for the F·L bound. *)
Lemma snap_value_snd_nonneg : forall cycle sigma,
  param_wf ->
  wf_state cycle sigma -> 0 <= snd (snap_value sigma).
Proof.
  intros cycle sigma Hpwf Hwf.
  assert (HC1 : 0 <= stk_staked_frozen sigma) by (destruct Hwf as [H _]; exact H).
  assert (HC3 : 0 <= stk_self_stake sigma)
    by (destruct Hwf as [_ [_ [H _]]]; exact H).
  assert (HC13 : 0 <= stk_snap_min sigma).
  { destruct Hwf as
      [_ [_ [_ [_ [_ [_ [_ [_ [_ [_ [_ H]]]]]]]]]]]. exact H. }
  assert (HL : 0 <= L)
    by (destruct Hpwf as [_ [_ [_ [_ [_ [_ [_ [H _]]]]]]]]; exact H).
  assert (HW : 1 <= W)
    by (destruct Hpwf as [_ [_ [_ [_ [_ [_ [_ [_ [H _]]]]]]]]]; exact H).
  assert (HA_nn : 0 <= allowed_ext sigma)
    by (apply allowed_ext_nonneg; [exact Hpwf | exact HC3 | exact HC1]).
  pose proof (allowed_ext_le_staked_frozen sigma) as HA_le.
  unfold snap_value. simpl.
  assert (Hd1_nn : 0 <=
    stk_snap_min sigma + (stk_staked_frozen sigma - allowed_ext sigma)).
  { apply Z.add_nonneg_nonneg; [exact HC13 | lia]. }
  assert (HFL_nn : 0 <= stk_self_stake sigma * L)
    by (apply Z.mul_nonneg_nonneg; [exact HC3 | exact HL]).
  assert (Hdeff_nn : 0 <= Z.min
    (stk_snap_min sigma + (stk_staked_frozen sigma - allowed_ext sigma))
    (stk_self_stake sigma * L))
    by (apply Z.min_glb; [exact Hd1_nn | exact HFL_nn]).
  apply Z_div_nonneg_nonneg; [exact Hdeff_nn | lia].
Qed.

(** Voting power  (§4, Def [Voting power]) *)
Definition do_voting_power (sigma : staking_state) : Z :=
  stk_self_stake sigma + stk_staked_frozen sigma + stk_delegated sigma.

(** Adaptive slash percentage  (§4, Def [Adaptive slash percentage]).

    Finding 7m (2026-05-06, session 59) — precision-axis closure.
    Spec's [Pct.t] is interpreted at 0.01% precision (10000 = 100%,
    matching proto's [Percentage.t] encoding).  The [Double_attestation]
    branch uses [ceil_div] to mirror proto's
    [Percentage.mul_q_bounded ~round:`Up].  Bit-exact lockstep with
    proto's [Slash_percentage.for_double_attestation] at every
    (n, P, N) — the previous floor-vs-ceil 1-unit envelope (formerly
    [slash_pct_da_bounded]) collapses to equality. *)
Definition do_slash_pct (mb : misbehaviour) : Z :=
  match mb with
  | Double_baking            => p_db
  | Double_attestation n     =>
      if Z.eqb T_thrs 0 then P
      else Z.min P (ceil_div (n * n * P) (T_thrs * T_thrs))
  | Double_preattestation n  =>
      (* F-09 cosmetic-axis closure (2026-05-08): identical formula
         to [Double_attestation] — mirrors proto's
         [slash_percentage.ml:51] which dispatches both through
         [for_double_attestation]. *)
      if Z.eqb T_thrs 0 then P
      else Z.min P (ceil_div (n * n * P) (T_thrs * T_thrs))
  end.

(** Effective slash percentage for misbehaviour cycle m, capped at
    100% (= 10000 at 0.01% precision)  (§4) *)
Definition do_eff_pct (sigma : staking_state) (m p : Z) : Z :=
  let h := cmap_get m (stk_slash_hist sigma) in
  Z.min 10000 (h + p) - h.

(** Slash split: (A_own, A_ext) for total penalty a_tot  (§4, Def [Slash split]) *)
Definition do_slash_split (sigma : staking_state) (a_tot : Z) : Z * Z :=
  let F := stk_self_stake sigma in
  let X := allowed_ext sigma in
  if Z.eqb (F + X) 0 then (0, 0)
  else if Z.eqb F 0 then (0, a_tot)
  else
    let a_own := Z.min F (ceil_div (a_tot * F) (F + X)) in
    (a_own, a_tot - a_own).

(** Apply slash amounts (a_own, a_ext) to frozen balances *)
Definition apply_slash_amounts (sigma : staking_state) (a_own a_ext : Z)
    : staking_state :=
  {| stk_staked_frozen := stk_staked_frozen sigma - a_ext;
     stk_total_shares  := stk_total_shares sigma;
     stk_self_stake    := stk_self_stake sigma - a_own;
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
     stk_last_activity := stk_last_activity sigma;
     stk_deactivated   := stk_deactivated sigma;
     stk_delegated_set     := stk_delegated_set sigma;

     stk_already_denounced     := stk_already_denounced sigma;  |}.

(** Slash all unstaked_frozen buckets in [lo..hi] by percentage e
    (e is at 0.01% precision, so [e * bc / 10000] is the slashed amount). *)
Fixpoint slash_buckets_n (fuel : nat) (lo hi e : Z) (uf : cycle_map)
    : cycle_map :=
  match fuel with
  | O    => uf
  | S n  =>
      if Z.ltb hi lo then uf
      else
        let bc := cmap_get lo uf in
        slash_buckets_n n (lo + 1) hi e
          (cmap_set lo (bc - (e * bc) / 10000) uf)
  end.

Definition slash_buckets (lo hi e : Z) (uf : cycle_map) : cycle_map :=
  slash_buckets_n (Z.to_nat (Z.max 0 (hi - lo + 1))) lo hi e uf.

(** Sum of applicable slash deductions for finalization payout  (§4).
    [e] is at 0.01% precision; [ceil_div (t * e) 10000] = ceil(e% × t). *)
Fixpoint sum_deductions (t c : Z) (hist : cycle_map) : Z :=
  match hist with
  | []             => 0
  | (m, e) :: rest =>
      let app := (c - 1 <=? m) && (m <=? c + Sp) in
      (if app then ceil_div (t * e) 10000 else 0) +
      sum_deductions t c rest
  end.

(** Finalization payout  (§4, Def [Finalization payout]) *)
Definition do_payout (sigma : staking_state) (t c : Z) : Z :=
  Z.max 0 (t - sum_deductions t c (stk_slash_hist sigma)).

(** Reward split: returns (baker_inc, edge_inc, stakers_inc)
    (§4, Def [Reward split]).

    Phase 6.6.6 / Finding 7a (2026-04-27): [baker_inc] uses
    [ceil_div] to mirror proto's [Shared_stake.share
    ~rounding:`Towards_baker] (= [Tez_repr.mul_ratio ~rounding:`Up]
    over [baker_over_all_frozen]).

    Stage B (2026-05-01): the cycle-indexed snapshot lookup has been
    lifted to network level.  [do_reward_split] now takes the resolved
    [snap : Z * Z = (frozen, weighted_delegated)] directly; the
    network-level wrapper [NetworkStakingSpec.do_reward_net] performs
    the [cmap_pair_get (cycle - (RightsDelay - 1))] lookup against
    [net_selection] before calling this function.  Removes the
    per-baker-snap dependency from [do_reward_split] entirely; the
    [cycle] and [RightsDelay] parameters are no longer needed here. *)
Definition do_reward_split (snap : Z * Z) (sigma : staking_state) (rho : Z)
    : Z * Z * Z :=
  let '(frozen, wdel) := snap in
  let total := frozen + wdel in
  let to_frozen :=
    if Z.eqb total 0 then 0
    else rho - (rho * wdel) / total
  in
  let F := stk_self_stake sigma in
  let A := allowed_ext sigma in
  if Z.eqb (F + A) 0
  then (0, 0, 0)
  else
    let baker_inc    := ceil_div (to_frozen * F) (F + A) in
    let stakers_part := to_frozen - baker_inc in
    let edge_inc     := ceil_div (stakers_part * E) 1000000000 in
    (baker_inc, edge_inc, stakers_part - edge_inc).

(** Apply reward rho to state  (T3).

    Phase 6.6.5+ (2026-04-27): the [to_spendable] portion of [rho] —
    the part proto sends to the baker's liquid balance instead of to
    frozen — is now credited to [stk_delegated], mirroring proto's
    [Shared_stake.compute_reward_distrib].  The split is exact:
    [to_frozen = baker_inc + edge_inc + stakers_inc] and
    [to_spendable = rho - to_frozen].  Closes the policy-audit gap
    where the harness was querying proto's [Stake_repr.t] to
    pre-subtract [to_spendable] before invoking [do_reward]. *)
(** Option B (session 43, 2026-05-04): [stk_delegated] tracks proto's
    RAW [delegated] balance (not [weighted_delegated]).  [apply_reward]
    credits the raw [to_spendable] residual directly without W-dividing.
    Snap-time wdel is computed as [stk_min_delegated_in_cycle / W] in
    [snap_value], mirroring proto's [stake_for_cycle / apply_limits]
    pipeline that floors ONCE at projection time.  This eliminates the
    rounding-direction mismatch from per-op floor(δ/W) accumulation that
    Phase 6.6.7's pre-divide approach introduced (~3 mutez over 5 cycles
    on Phase 6.4 reproducer, post-spec-lift β). *)
Definition apply_reward (snap : Z * Z) (sigma : staking_state) (rho : Z)
    : staking_state :=
  let '(baker_inc, edge_inc, stakers_inc) := do_reward_split snap sigma rho in
  let to_spendable := rho - (baker_inc + edge_inc + stakers_inc) in
  let new_delegated := stk_delegated sigma + to_spendable in
  (* Finding 7f (2026-05-05): [apply_reward] is the per-block END-OF-BLOCK
     transition.  Update [stk_min_delegated_in_cycle] via [Z.min] of
     previous min and post-block delegated, mirroring proto's
     [Full_staking_balance_repr.min_delegated_in_cycle] which observes
     ONLY end-of-block values.  In blocks without a [do_stake] decrement,
     [new_delegated >= stk_min] so [Z.min] is a no-op.  In blocks WITH
     a [do_stake] (decrement δ) followed by [apply_reward] (grow R),
     [new_delegated = stk_delegated_pre - δ + R] — possibly lower than
     prev min, captured here.  This replaces the pre-Finding-7f
     mid-block update in [do_stake] which captured [stk_delegated - δ]
     (lower than proto's end-of-block view by R). *)
  (* Finding 7l (2026-05-06): edge_inc collapses into stk_self_stake.
     Proto routes both [Frozen_staker_repr.Baker] and
     [Frozen_staker_repr.Baker_edge] tokens to the same [own_frozen]
     storage bucket via [add_own_frozen_stake]
     (stake_storage.ml:149-156), so spec mirrors that by accumulating
     [baker_inc + edge_inc] into a single [stk_self_stake] field. *)
  {| stk_staked_frozen := stk_staked_frozen sigma + stakers_inc;
     stk_total_shares  := stk_total_shares sigma;
     stk_self_stake    := stk_self_stake sigma + baker_inc + edge_inc;
     stk_delegated     := new_delegated;
     stk_min_delegated_in_cycle :=
       Z.min (stk_min_delegated_in_cycle sigma) new_delegated;
     stk_snap_min := stk_snap_min sigma;
     stk_ledger        := stk_ledger sigma;
     stk_queue         := stk_queue sigma;
     stk_unstaked_frz  := stk_unstaked_frz sigma;
     stk_initial_frz   := stk_initial_frz sigma;
     stk_forbidden     := stk_forbidden sigma;
     stk_pending       := stk_pending sigma;
     stk_slash_hist    := stk_slash_hist sigma;
     stk_last_activity := stk_last_activity sigma;
     stk_deactivated   := stk_deactivated sigma;
     stk_delegated_set     := stk_delegated_set sigma;

     stk_already_denounced     := stk_already_denounced sigma;  |}.

(** Apply one pending denunciation entry [(m, (p, is_self))] to the
    state.  [e] is the cumulative-cap-clipped percent at 0.01%
    precision; [(e * b) / 10000] = floor(e% × b) is the gross slash
    amount.

    Finding F-12 closure (lens-1 top-5, 2026-05-08): when
    [is_self = true] the denunciation rewards the misbehaving
    delegate themselves with [floor(gross_slash / (G + 2))], so the
    NET deduction from frozen is only
    [burn_only = floor(gross_slash × (G+1) / (G+2))] = proto's net
    effect on the misbehaving baker after the reward refund.  When
    [is_self = false] (rewarded ≠ misbehaving baker), spec deducts
    the full gross slash from frozen (matches proto's effect on the
    misbehaving baker; cross-baker reward credit to [rewarded] is
    out-of-scope per F-7k). *)
Definition apply_one_pending (sigma : staking_state) (mp : Z * (Z * bool))
    : staking_state :=
  let m       := fst mp in
  let p       := fst (snd mp) in
  let is_self := snd (snd mp) in
  let e       := do_eff_pct sigma m p in
  let b       := cmap_get m (stk_initial_frz sigma) in
  let gross   := (e * b) / 10000 in
  let net     :=
    if is_self
    then (gross * (G + 1)) / (G + 2)  (* burn_only — F-12 self-denounce *)
    else gross                         (* full slash — non-self denouncer *)
  in
  let a_tot := Z.min net (stk_self_stake sigma + stk_staked_frozen sigma) in
  let '(a_own, a_ext) := do_slash_split sigma a_tot in
  let s1    := apply_slash_amounts sigma a_own a_ext in
  let new_h  := cmap_set m
                  (cmap_get m (stk_slash_hist s1) + e)
                  (stk_slash_hist s1) in
  {| stk_staked_frozen := stk_staked_frozen s1;
     stk_total_shares  := stk_total_shares s1;
     stk_self_stake    := stk_self_stake s1;
     stk_delegated     := stk_delegated s1;
     stk_min_delegated_in_cycle := stk_min_delegated_in_cycle s1;
     stk_snap_min := stk_snap_min s1;
     stk_ledger        := stk_ledger s1;
     stk_queue         := stk_queue s1;
     stk_unstaked_frz  := stk_unstaked_frz s1;
     stk_initial_frz   := stk_initial_frz s1;
     stk_forbidden     := stk_forbidden s1;
     stk_pending       := stk_pending s1;
     stk_slash_hist    := new_h;
     stk_last_activity := stk_last_activity s1;
     stk_deactivated   := stk_deactivated s1;
     stk_delegated_set     := stk_delegated_set s1;

     stk_already_denounced     := stk_already_denounced s1;  |}.

(* =========================================================================
   § Transitions T1–T7  (§5)
   ========================================================================= *)

(* --------------------------------------------------------------------------
   T1 — Stake  (§5.1)
   ------------------------------------------------------------------------ *)

Definition do_stake
    (delegate caller : address) (delta : Z) (sigma : staking_state)
    : option staking_state :=
  if Z.ltb delta 0 then None
  else if stk_forbidden sigma then None
  else if address_eqb caller delegate
  then
    (* Case 1: delegate self-stake.
       Finding 7d / Option B (2026-05-04): the [delta] tez moves from
       the delegate's spendable balance (= part of proto's raw
       [delegated]) into the frozen self-stake pool.  Spec's
       [stk_delegated] (now RAW) decreases by [delta] directly; W-divide
       is deferred to [snap_value] read time so floor-rounding matches
       proto's [apply_limits] exactly.  [Z.max 0] clamps the tail case
       where spec under-tracked the delegated below the decrement.
       [stk_min_delegated_in_cycle] is updated to the smaller of the
       previous min and the new raw delegated value. *)
    (* Finding 7f (2026-05-05): [stk_min_delegated_in_cycle] is NOT
       updated by [do_stake] — proto's [Full_staking_balance_repr.
       min_delegated_in_cycle] observes only END-OF-BLOCK values, so
       the min update belongs in [apply_reward] (the per-block
       end-of-block transition).  C12 (formerly [stk_min <= stk_delegated])
       relaxed to just [0 <= stk_min]. *)
    let new_del := Z.max 0 (stk_delegated sigma - delta) in
    Some {| stk_staked_frozen := stk_staked_frozen sigma;
            stk_total_shares  := stk_total_shares sigma;
            stk_self_stake    := stk_self_stake sigma + delta;
            stk_delegated     := new_del;
            stk_min_delegated_in_cycle := stk_min_delegated_in_cycle sigma;
            stk_snap_min := stk_snap_min sigma;
            stk_ledger        := stk_ledger sigma;
            stk_queue         := stk_queue sigma;
            stk_unstaked_frz  := stk_unstaked_frz sigma;
            stk_initial_frz   := stk_initial_frz sigma;
            stk_forbidden     := stk_forbidden sigma;
            stk_pending       := stk_pending sigma;
            stk_slash_hist    := stk_slash_hist sigma;
            stk_last_activity := stk_last_activity sigma;
            stk_deactivated   := stk_deactivated sigma;
            stk_delegated_set     := stk_delegated_set sigma;

            stk_already_denounced     := stk_already_denounced sigma;         |}
  else
    (* Case 2: external staker — guards:
         (K > 0)                                     [baker accepts external staking]
         ∧ (caller ∈ stk_delegated_set sigma)        [caller currently delegates — T8]
         ∧ ¬(stk_staked_frozen = 0 ∧ stk_total_shares > 0)
                                                     [C14: fully-slashed rejection — proto
                                                      raises Cannot_stake_on_fully_slashed_delegate]
       Mandate A.3 multi-staker (2026-04-22): per-address delegation is tracked
       in [stk_delegated_set] rather than a global boolean.  Finding 6 (a')
       verified by [test/regressions/test_staking_a2_post_changedelegate_externalstake.ml]. *)
    if Z.eqb K 0 then None
    else if negb (list_contains caller (stk_delegated_set sigma)) then None
    else if Z.eqb (stk_staked_frozen sigma) 0 && Z.ltb 0 (stk_total_shares sigma) then None
    else
      (* Case 2: external staker.  Same delegated/min-tracker semantics as
         Case 1 (Option B raw view): caller's spendable funds the stake,
         so raw delegated decreases by [delta]. *)
      let sf := stk_staked_frozen sigma in
      let ts := stk_total_shares sigma in
      let p  := do_mint delta sf ts in
      let new_del := Z.max 0 (stk_delegated sigma - delta) in
      Some {| stk_staked_frozen := sf + delta;
              stk_total_shares  := ts + p;
              stk_self_stake    := stk_self_stake sigma;
              stk_delegated     := new_del;
              stk_min_delegated_in_cycle := stk_min_delegated_in_cycle sigma;
              stk_snap_min := stk_snap_min sigma;
              stk_ledger        :=
                staker_update caller
                  (staker_lookup caller (stk_ledger sigma) + p)
                  (stk_ledger sigma);
              stk_queue         := stk_queue sigma;
              stk_unstaked_frz  := stk_unstaked_frz sigma;
              stk_initial_frz   := stk_initial_frz sigma;
              stk_forbidden     := stk_forbidden sigma;
              stk_pending       := stk_pending sigma;
              stk_slash_hist    := stk_slash_hist sigma;
              stk_last_activity := stk_last_activity sigma;
              stk_deactivated   := stk_deactivated sigma;
              stk_delegated_set     := stk_delegated_set sigma;

              stk_already_denounced     := stk_already_denounced sigma;           |}.

(* --------------------------------------------------------------------------
   T2 — Request unstake  (§5.2)
   ------------------------------------------------------------------------ *)

(** Derive share count from tez amount tau (Sub-case C) *)
Definition shares_of_tez (tau sf ts : Z) : Z :=
  let u0 := Z.min (ceil_div (tau * ts) sf) ts in
  let t0 := do_redeem u0 sf ts in
  if Z.ltb tau t0 then u0 - 1 else u0.

Definition do_request_unstake
    (delegate caller : address) (tau : Z) (cycle : Z) (sigma : staking_state)
    : option staking_state :=
  if Z.ltb tau 0 then None
  else if address_eqb caller delegate
  then
    (* Case 1: delegate self-stake unstake — guard tau <= self_stake *)
    if Z.ltb (stk_self_stake sigma) tau then None
    else
      let c := cycle in
      Some {| stk_staked_frozen := stk_staked_frozen sigma;
              stk_total_shares  := stk_total_shares sigma;
              stk_self_stake    := stk_self_stake sigma - tau;
              (* F-39 closure (Path-2', 2026-05-08): bump stk_delegated by
                 the unstaked amount, mirroring proto's
                 [Unstaked_frozen_deposits_storage.credit_only_call_from_token]
                 → [Stake_storage.add_delegated_stake delegate amount]
                 routing through [Token.transfer (Frozen_deposits ...) →
                 (Unstaked_frozen_deposits ...)]. Cancels at do_finalize. *)
              stk_delegated     := stk_delegated sigma + tau;
              stk_min_delegated_in_cycle := stk_min_delegated_in_cycle sigma;
            stk_snap_min := stk_snap_min sigma;
              stk_ledger        := stk_ledger sigma;
              stk_queue         :=
                {| ureq_staker := delegate;
                   ureq_cycle  := c;
                   ureq_tez    := tau;
                |} :: stk_queue sigma;
              stk_unstaked_frz  :=
                cmap_set c (cmap_get c (stk_unstaked_frz sigma) + tau)
                  (stk_unstaked_frz sigma);
              stk_initial_frz   := stk_initial_frz sigma;
              stk_forbidden     := stk_forbidden sigma;
              stk_pending       := stk_pending sigma;
              stk_slash_hist    := stk_slash_hist sigma;
              stk_last_activity := stk_last_activity sigma;
              stk_deactivated   := stk_deactivated sigma;
              stk_delegated_set     := stk_delegated_set sigma;

              stk_already_denounced     := stk_already_denounced sigma;           |}
  else
    (* Case 2: external staker *)
    let sf  := stk_staked_frozen sigma in
    let ts  := stk_total_shares sigma in
    let bal := staker_lookup caller (stk_ledger sigma) in
    let c   := cycle in
    if Z.eqb sf 0
    then
      (* Sub-case A: fully slashed — burn shares, zero-tez request *)
      Some {| stk_staked_frozen := sf;
              stk_total_shares  := ts - bal;
              stk_self_stake    := stk_self_stake sigma;
              stk_delegated     := stk_delegated sigma;
              stk_min_delegated_in_cycle := stk_min_delegated_in_cycle sigma;
            stk_snap_min := stk_snap_min sigma;
              stk_ledger        :=
                staker_update caller 0 (stk_ledger sigma);
              stk_queue         :=
                {| ureq_staker := caller;
                   ureq_cycle  := c;
                   ureq_tez    := 0;
                |} :: stk_queue sigma;
              stk_unstaked_frz  := stk_unstaked_frz sigma;
              stk_initial_frz   := stk_initial_frz sigma;
              stk_forbidden     := stk_forbidden sigma;
              stk_pending       := stk_pending sigma;
              stk_slash_hist    := stk_slash_hist sigma;
              stk_last_activity := stk_last_activity sigma;
              stk_deactivated   := stk_deactivated sigma;
              stk_delegated_set     := stk_delegated_set sigma;

              stk_already_denounced     := stk_already_denounced sigma;           |}
    else
      let max_tez := do_redeem bal sf ts in
      (* Sub-case B: unstake everything *)
      if Z.leb max_tez tau
      then
        Some {| stk_staked_frozen := sf - max_tez;
                stk_total_shares  := ts - bal;
                stk_self_stake    := stk_self_stake sigma;
                (* F-39 closure (Path-2', 2026-05-08): bump by max_tez. *)
                stk_delegated     := stk_delegated sigma + max_tez;
                stk_min_delegated_in_cycle := stk_min_delegated_in_cycle sigma;
            stk_snap_min := stk_snap_min sigma;
                stk_ledger        :=
                  staker_update caller 0 (stk_ledger sigma);
                stk_queue         :=
                  {| ureq_staker := caller;
                     ureq_cycle  := c;
                     ureq_tez    := max_tez;
                  |} :: stk_queue sigma;
                stk_unstaked_frz  :=
                  cmap_set c (cmap_get c (stk_unstaked_frz sigma) + max_tez)
                    (stk_unstaked_frz sigma);
                stk_initial_frz   := stk_initial_frz sigma;
                stk_forbidden     := stk_forbidden sigma;
                stk_pending       := stk_pending sigma;
                stk_slash_hist    := stk_slash_hist sigma;
                stk_last_activity := stk_last_activity sigma;
                stk_deactivated   := stk_deactivated sigma;
                stk_delegated_set     := stk_delegated_set sigma;

                stk_already_denounced     := stk_already_denounced sigma;             |}
      else
        (* Sub-case C: partial unstake *)
        let u := Z.min (shares_of_tez tau sf ts) bal in
        let t := do_redeem u sf ts in
        Some {| stk_staked_frozen := sf - t;
                stk_total_shares  := ts - u;
                stk_self_stake    := stk_self_stake sigma;
                (* F-39 closure (Path-2', 2026-05-08): bump by t. *)
                stk_delegated     := stk_delegated sigma + t;
                stk_min_delegated_in_cycle := stk_min_delegated_in_cycle sigma;
            stk_snap_min := stk_snap_min sigma;
                stk_ledger        :=
                  staker_update caller
                    (staker_lookup caller (stk_ledger sigma) - u)
                    (stk_ledger sigma);
                stk_queue         :=
                  {| ureq_staker := caller;
                     ureq_cycle  := c;
                     ureq_tez    := t;
                  |} :: stk_queue sigma;
                stk_unstaked_frz  :=
                  cmap_set c (cmap_get c (stk_unstaked_frz sigma) + t)
                    (stk_unstaked_frz sigma);
                stk_initial_frz   := stk_initial_frz sigma;
                stk_forbidden     := stk_forbidden sigma;
                stk_pending       := stk_pending sigma;
                stk_slash_hist    := stk_slash_hist sigma;
                stk_last_activity := stk_last_activity sigma;
                stk_deactivated   := stk_deactivated sigma;
                stk_delegated_set     := stk_delegated_set sigma;

                stk_already_denounced     := stk_already_denounced sigma;             |}.

(* --------------------------------------------------------------------------
   T3 — Reward  (§5.3)
   ------------------------------------------------------------------------ *)

Definition do_reward (snap : Z * Z) (rho : Z) (sigma : staking_state)
    : option staking_state :=
  if Z.ltb rho 0 then None
  else Some (apply_reward snap sigma rho).

(* --------------------------------------------------------------------------
   T4 — Tick pool cycle end  (§5.4)

   Stage A+C (2026-04-30): renamed from [do_tick_cycle] to
   [tick_baker_cycle_end].  No internal cycle increment — the cycle counter
   now lives on [network_state] and is bumped by [do_global_tick] at network
   level after every baker runs through this transition.  The unforbid lookup
   uses [cycle + 1] (the *next* cycle's selection snapshot) and the
   last-activity write uses [cycle] (the cycle that just baked).

   Stage B (2026-05-01): [snap : Z * Z] is now an explicit input — the
   network-level [tick_all_bakers_with_sel] wrapper resolves the per-baker
   snap from [net_selection] before invoking this transition.  The post-tick
   snap_pair write that previously updated the per-baker [stk_active_stake_snap]
   field is gone; the network-level wrapper computes [do_apply_limits s']
   from the returned state and writes it to [net_selection] directly.  The
   [stk_initial_frz] write at [cycle + RightsDelay - 1] for the unforbid
   check stays per-baker (it is consumed only by this baker).
   ------------------------------------------------------------------------ *)

Definition tick_baker_cycle_end (snap : Z * Z) (cycle rho : Z) (sigma : staking_state)
    : option staking_state :=
  if Z.ltb rho 0 then None
  else
    (* Step 1: reward — uses the network-supplied snap *)
    let s1 := apply_reward snap sigma rho in
    (* Step 2: apply all pending slash entries with m < cycle.
       Finding 4c: proto_alpha's [cycle_end] applies denunciations
       BEFORE the rights-selection snapshot is taken (see
       [delegate_cycles.ml:232-262]).  Swapping this order from the
       original [snapshot → slash] means [initial_frz] records the
       post-slash state, matching what proto's
       [select_new_distribution_at_cycle_end] captures. *)
    let applicable :=
      filter (fun mp => Z.ltb (fst mp) cycle)
             (stk_pending s1)
    in
    let remaining :=
      filter (fun mp => negb (Z.ltb (fst mp) cycle))
             (stk_pending s1)
    in
    let s2 := fold_left apply_one_pending applicable s1 in
    (* Step 3: snapshot the post-slash self + allowed_ext for the unforbid
       check.  [snap_unforbid] matches proto's rights-selection snapshot —
       post-slash, with overstaking excluded.  Stored at index
       [cycle + RightsDelay - 1] in [stk_initial_frz] so that when
       [(cycle + 1) - 1] is read at unforbid time, the index matches a
       snapshot taken [RightsDelay - 1] ticks earlier.  Stage B: this
       per-baker snap is distinct from the network-level [net_selection]
       which holds the (frozen, weighted_delegated) pair consumed by
       [do_reward_split]. *)
    let snap_unforbid := stk_self_stake s2 + allowed_ext s2 in
    let s3 :=
      {| stk_staked_frozen := stk_staked_frozen s2;
         stk_total_shares  := stk_total_shares s2;
         stk_self_stake    := stk_self_stake s2;
         stk_delegated     := stk_delegated s2;
         stk_min_delegated_in_cycle := stk_min_delegated_in_cycle s2;
         stk_snap_min := stk_snap_min s2;
         stk_ledger        := stk_ledger s2;
         stk_queue         := stk_queue s2;
         stk_unstaked_frz  := stk_unstaked_frz s2;
         stk_initial_frz   :=
           cmap_set (cycle + RightsDelay - 1) snap_unforbid (stk_initial_frz s2);
         stk_forbidden     := stk_forbidden s2;
         stk_pending       := remaining;
         stk_slash_hist    := stk_slash_hist s2;
         (* Finding 4f (2026-04-21): baker activity tracking.  At each
            TickCycle, if baker was neither forbidden nor deactivated
            in cycle C, record last_activity := C.  This is the spec's
            witness that baker participated in consensus during cycle C
            (all TickCycles bake blocks_per_cycle blocks by baker when
            not forbidden).  Then auto-deactivation triggers in Step 4
            when [(cycle + 1) - last_activity > TolerableInactivity]. *)
         stk_last_activity :=
           if andb (negb (stk_forbidden sigma)) (negb (stk_deactivated sigma))
           then cycle
           else stk_last_activity sigma;
         stk_deactivated   := stk_deactivated s2;
         stk_delegated_set     := stk_delegated_set s2;

         stk_already_denounced     := stk_already_denounced s2;      |}
    in
    let s4 := s3 in
    (* Step 4: conditionally unforbid using next cycle's selection snap.
       Cycle advance itself happens at network level in [do_global_tick]. *)
    let new_cycle := cycle + 1 in
    let new_forbidden :=
      if stk_forbidden s4 then
        let pending_clear :=
          match stk_pending s4 with [] => true | _ => false end
        in
        (* Finding 4e (2026-04-21): read at [new_cycle], not
           [new_cycle - 1].  After 4c (slash-before-snap) landed,
           [initial_frz[new_cycle]] holds the post-slash snap from the
           tick that stored at [C + RightsDelay - 1] with C = new_cycle
           - RightsDelay + 1; with RightsDelay = 4 and CRD = 2 that's
           [X(new_cycle - 3) = X(L - 2)] at [tick_end(L = stk_cycle)] —
           exactly proto's [selection[new_cycle].frozen] via
           [select_new_distribution_at_cycle_end].  The former read
           at [new_cycle - 1] was off by one cycle. *)
        let stake_ok :=
          stk_self_stake s4 + stk_staked_frozen s4 >=?
          cmap_get new_cycle (stk_initial_frz s4)
        in
        negb (pending_clear && stake_ok)
      else false
    in
    (* Finding 4f: auto-deactivate if baker has been silent for more
       than [TolerableInactivity] cycles.  Mirrors proto's
       [delegate_cycles.update_activity] at cycle_end. *)
    let new_deactivated :=
      if stk_deactivated s4 then true
      else Z.ltb TolerableInactivity (new_cycle - stk_last_activity s4)
    in
    (* Finding 7d closure (2026-05-04): cycle-end reset of the min-tracker.
       Mirrors proto's per-cycle reset of [min_delegated_in_cycle] at
       cycle boundary (selection-snap captures the previous cycle's min,
       and the new cycle starts measuring afresh from the current
       delegated balance). *)
    Some {| stk_staked_frozen := stk_staked_frozen s4;
            stk_total_shares  := stk_total_shares s4;
            stk_self_stake    := stk_self_stake s4;
            stk_delegated     := stk_delegated s4;
            stk_min_delegated_in_cycle := stk_delegated s4;
            stk_snap_min := stk_min_delegated_in_cycle s4;
            stk_ledger        := stk_ledger s4;
            stk_queue         := stk_queue s4;
            stk_unstaked_frz  := stk_unstaked_frz s4;
            stk_initial_frz   := stk_initial_frz s4;
            stk_forbidden     := new_forbidden;
            stk_pending       := stk_pending s4;
            stk_slash_hist    := stk_slash_hist s4;
            stk_last_activity := stk_last_activity s4;
            stk_deactivated   := new_deactivated;
            stk_delegated_set     := stk_delegated_set s4;

            stk_already_denounced     := stk_already_denounced s4;         |}.

(* --------------------------------------------------------------------------
   T5 — Denounce  (§5.5)
   ------------------------------------------------------------------------ *)

(** [do_denounce m mb is_self cycle sigma]: record a pending
    denunciation against the baker [sigma] at misbehaviour cycle [m]
    with kind [mb].  The [is_self] flag (Finding F-12 closure)
    encodes whether [rewarded] (the address that will receive proto's
    [1/(G+2)] slash reward) equals the misbehaving delegate.  Set by
    [do_denounce_net] via [address_eqb b rewarded].  Stored in the
    pending entry and consumed at [apply_one_pending] time to switch
    the deduction from full-slash to burn-only. *)
Definition do_denounce (m level round : Z) (mb : misbehaviour) (is_self : bool)
    (cycle : Z) (sigma : staking_state)
    : option staking_state :=
  let p := do_slash_pct mb in
  let k := mb_kind_of mb in
  (* Guard 1: m <= cycle *)
  if Z.ltb cycle m then None
  (* Guard 2: within slashing window m + R > cycle *)
  else if Z.leb (m + R) cycle then None
  (* Guard 3: not already fully slashed (10000 = 100% at 0.01% precision) *)
  else if Z.leb 10000 (cmap_get m (stk_slash_hist sigma)) then None
  (* Guard 4 (Finding 4f, 2026-04-21): baker must not be deactivated.
     Proto's double-baking denunciation requires baker to have baking
     rights at the offense cycle; a deactivated baker has zero rights,
     so the evidence cannot have been produced in the first place.
     This matches proto's operational semantics. *)
  else if stk_deactivated sigma then None
  (* Guard 5 (B.4 alignment, 2026-04-23): baker must not already be
     forbidden.  Proto enforces this indirectly: once a baker is
     forbidden after a prior denunciation, they cannot bake fresh
     fork-blocks, so no valid new double-baking evidence can be
     constructed against them until the forbid is lifted.  The spec
     previously accepted back-to-back [do_denounce] on the same baker
     (adding multiple pending entries before [do_tick_cycle]'s
     unforbid ran), a state unreachable in proto.  See JOURNAL §22. *)
  else if stk_forbidden sigma then None
  (* Guard 6 (F-10 closure, 2026-05-08): per-(level, round, kind)
     dedup mirroring proto's [Already_denounced_storage].  Drops a
     duplicate denunciation against the same (level, round, kind) on
     this baker — proto's silent-ignore branch at
     [delegate_slashed_deposits_storage.ml:51-75] (handles ≥2
     denunciation evidence at same (level, round) using ≥2 different
     slots a delegate owns). *)
  else if already_denounced m level round k (stk_already_denounced sigma)
  then None
  else
    Some {| stk_staked_frozen := stk_staked_frozen sigma;
            stk_total_shares  := stk_total_shares sigma;
            stk_self_stake    := stk_self_stake sigma;
            stk_delegated     := stk_delegated sigma;
            stk_min_delegated_in_cycle := stk_min_delegated_in_cycle sigma;
            stk_snap_min := stk_snap_min sigma;
            stk_ledger        := stk_ledger sigma;
            stk_queue         := stk_queue sigma;
            stk_unstaked_frz  := stk_unstaked_frz sigma;
            stk_initial_frz   := stk_initial_frz sigma;
            stk_forbidden     := true;
            stk_pending       := (m, (p, is_self)) :: stk_pending sigma;
            stk_slash_hist    := stk_slash_hist sigma;
            stk_last_activity := stk_last_activity sigma;
            stk_deactivated   := stk_deactivated sigma;
            stk_delegated_set     := stk_delegated_set sigma;
            stk_already_denounced :=
              (m, level, round, k) :: stk_already_denounced sigma;
         |}.

(* --------------------------------------------------------------------------
   T5b — Reactivate  (Finding 4f, 2026-04-21; guard tightened 2026-04-22)

   Mirrors proto's [register_as_delegate] / [set_self_delegate]
   semantics at [delegate_storage.ml:142-148]: **succeeds only when
   the baker is currently deactivated**.  If the baker is active
   (stk_deactivated = false), proto's [set_self_delegate] errors with
   [Active_delegate] ("The delegate is still active, no need to refresh
   it") — so the spec must reject as well, returning [None].

   The spec's staking state represents a single baker, so the
   transition has no delegate parameter — the "who" is implicit.

   Earlier draft (pre-2026-04-22) used unconditional [Some] with an
   incorrect comment claiming proto's reactivation of an active
   delegate was a no-op.  It is not: proto rejects.  Classification
   (a) spec wrong (user-gated 2026-04-22); this guard closes the
   divergence.
   ------------------------------------------------------------------------ *)

Definition do_reactivate (cycle : Z) (sigma : staking_state)
    : option staking_state :=
  if negb (stk_deactivated sigma) then None
  else
    Some {| stk_staked_frozen := stk_staked_frozen sigma;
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
            stk_last_activity := cycle;
            stk_deactivated   := false;
            stk_delegated_set     := stk_delegated_set sigma;

            stk_already_denounced     := stk_already_denounced sigma;         |}.

Lemma do_reactivate_wf : forall cycle sigma sigma',
  wf_state cycle sigma ->
  do_reactivate cycle sigma = Some sigma' ->
  wf_state cycle sigma'.
Proof.
  intros cycle sigma sigma' Hwf Hstep.
  unfold do_reactivate in Hstep.
  destruct (negb (stk_deactivated sigma)) eqn:Hnd; [discriminate |].
  injection Hstep as <-.
  unfold wf_state in *; simpl. exact Hwf.
Qed.

(** GP #11 — Reactivate guard (StakingSpec.tex, prop:reactivate-guard).
    [do_reactivate] returns [None] whenever the baker is already active
    ([stk_deactivated = false]).  Mirrors proto's [Active_delegate] error
    at [delegate_storage.ml:142-148]. *)
Lemma reactivate_guard_active : forall cycle sigma,
  stk_deactivated sigma = false ->
  do_reactivate cycle sigma = None.
Proof.
  intros cycle sigma Hactive.
  unfold do_reactivate. rewrite Hactive. simpl. reflexivity.
Qed.

(* --------------------------------------------------------------------------
   T6 — Finalize  (§5.6)
   ------------------------------------------------------------------------ *)

(** Find the first queue entry for (staker, cycle) *)
Fixpoint queue_find (staker : address) (c : Z) (q : list unstake_req)
    : option unstake_req :=
  match q with
  | []       => None
  | r :: rest =>
      if address_eqb (ureq_staker r) staker && Z.eqb (ureq_cycle r) c
      then Some r
      else queue_find staker c rest
  end.

Fixpoint queue_remove_one (staker : address) (c : Z) (q : list unstake_req)
    : list unstake_req :=
  match q with
  | []       => []
  | r :: rest =>
      if address_eqb (ureq_staker r) staker && Z.eqb (ureq_cycle r) c
      then rest
      else r :: queue_remove_one staker c rest
  end.

Definition do_finalize (staker : address) (c : Z)
    (cycle : Z) (sigma : staking_state)
    : option staking_state :=
  (* Guard 1: request exists *)
  match queue_find staker c (stk_queue sigma) with
  | None   => None
  | Some r =>
      (* Guard 2: finalization delay *)
      if Z.ltb cycle (c + D + R) then None
      else
        let pay := do_payout sigma (ureq_tez r) c in
        Some {| stk_staked_frozen := stk_staked_frozen sigma;
                stk_total_shares  := stk_total_shares sigma;
                stk_self_stake    := stk_self_stake sigma;
                (* F-39 closure (Path-2', 2026-05-08): decrement
                   stk_delegated by [ureq_tez r] (the original
                   queue-entry amount, NOT [pay]).  This preserves
                   proto's zero-residue invariant — proto's cumulative
                   add_delegated_stake / remove_delegated_stake calls
                   per request_unstake net to zero (request: +amount;
                   slash burn+reward: -slash_total via Token.transfer_n;
                   finalize: -(amount-slash_total) = -current_amount).
                   Spec uses lazy approximation (mirrors F-14 lazy
                   strategy): no slash-time decrement; finalize
                   decrement by the original [ureq_tez] preserves
                   eventual zero-residue.  Z.max 0 floor mirrors
                   do_set_delegate line 970 defensive style.  Known
                   limitation: transient over-count during slash →
                   finalize window (cross-cuts F-14). *)
                stk_delegated     :=
                  Z.max 0 (stk_delegated sigma - ureq_tez r);
                stk_min_delegated_in_cycle := stk_min_delegated_in_cycle sigma;
            stk_snap_min := stk_snap_min sigma;
                stk_ledger        := stk_ledger sigma;
                stk_queue         :=
                  queue_remove_one staker c (stk_queue sigma);
                stk_unstaked_frz  :=
                  cmap_set c
                    (cmap_get c (stk_unstaked_frz sigma) - pay)
                    (stk_unstaked_frz sigma);
                stk_initial_frz   := stk_initial_frz sigma;
                stk_forbidden     := stk_forbidden sigma;
                stk_pending       := stk_pending sigma;
                stk_slash_hist    := stk_slash_hist sigma;
                stk_last_activity := stk_last_activity sigma;
                stk_deactivated   := stk_deactivated sigma;
                stk_delegated_set     := stk_delegated_set sigma;

                stk_already_denounced     := stk_already_denounced sigma;             |}
  end.

(* --------------------------------------------------------------------------
   T7 — Change delegate  (§5.7)

   OUT OF SCOPE — Finding 7k (session 52, 2026-05-05).  Same caveat as
   [do_set_delegate]: proto's [Contract_delegate_storage.set_delegate]
   path also handles change-of-delegate by debiting the caller's
   spendable balance from the OLD delegate's [Full_staking_balance_repr.
   delegated] and crediting the NEW delegate.  The spec's
   [do_change_delegate] tracks the staked-share unstake side
   (Mandate A.3) but does NOT track the delegated-balance shift between
   delegates by design — same reason as [do_set_delegate] (per-baker
   baker abstraction excludes individual delegator tez).  Currently NO
   harness scenario exercises change_delegate with a non-zero caller
   spendable balance, so the gap is latent; the symmetric harness
   compensation [bump_delegated_for_set_delegate] (debit/credit pair)
   would be added when needed.  Tracked by Finding 7k; closed when the
   delegation/token composition lands (per
   [feedback_staking_delegation_architecture.md]).
   ------------------------------------------------------------------------ *)

Definition do_change_delegate (caller : address)
    (cycle : Z) (sigma : staking_state)
    : option staking_state :=
  (* Defined only for external stakers (caller != delegate is assumed by context).
     Mandate A.3 (Q7, 2026-04-22): if caller has zero shares, the implicit unstake
     is a pure no-op (no queue entry, no burn), matching proto's post-4fd4777227
     behaviour where the delegator's zero pseudotokens are "burned" harmlessly.
     Delegation-set membership still flips to false. *)
  let sf  := stk_staked_frozen sigma in
  let ts  := stk_total_shares sigma in
  let bal := staker_lookup caller (stk_ledger sigma) in
  let c   := cycle in
  if Z.eqb bal 0
  then
    (* Sub-case Z: zero balance — pure no-op except delegation-set update. *)
    Some {| stk_staked_frozen := stk_staked_frozen sigma;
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
            stk_last_activity := stk_last_activity sigma;
            stk_deactivated   := stk_deactivated sigma;
            stk_delegated_set := list_remove caller (stk_delegated_set sigma);

            stk_already_denounced := stk_already_denounced sigma;         |}
  else if Z.eqb sf 0
  then
    (* Fully slashed: Sub-case A *)
    Some {| stk_staked_frozen := sf;
            stk_total_shares  := ts - bal;
            stk_self_stake    := stk_self_stake sigma;
            stk_delegated     := stk_delegated sigma;
            stk_min_delegated_in_cycle := stk_min_delegated_in_cycle sigma;
            stk_snap_min := stk_snap_min sigma;
            stk_ledger        :=
              staker_update caller 0 (stk_ledger sigma);
            stk_queue         :=
              {| ureq_staker := caller;
                 ureq_cycle  := c;
                 ureq_tez    := 0;
              |} :: stk_queue sigma;
            stk_unstaked_frz  := stk_unstaked_frz sigma;
            stk_initial_frz   := stk_initial_frz sigma;
            stk_forbidden     := stk_forbidden sigma;
            stk_pending       := stk_pending sigma;
            stk_slash_hist    := stk_slash_hist sigma;
            stk_last_activity := stk_last_activity sigma;
            stk_deactivated   := stk_deactivated sigma;
            stk_delegated_set     := list_remove caller (stk_delegated_set sigma);

            stk_already_denounced     := stk_already_denounced sigma;         |}
  else
    (* Sub-case B: full unstake *)
    let t := do_redeem bal sf ts in
    Some {| stk_staked_frozen := sf - t;
            stk_total_shares  := ts - bal;
            stk_self_stake    := stk_self_stake sigma;
            stk_delegated     := stk_delegated sigma;
            stk_min_delegated_in_cycle := stk_min_delegated_in_cycle sigma;
            stk_snap_min := stk_snap_min sigma;
            stk_ledger        :=
              staker_update caller 0 (stk_ledger sigma);
            stk_queue         :=
              {| ureq_staker := caller;
                 ureq_cycle  := c;
                 ureq_tez    := t;
              |} :: stk_queue sigma;
            stk_unstaked_frz  :=
              cmap_set c (cmap_get c (stk_unstaked_frz sigma) + t)
                (stk_unstaked_frz sigma);
            stk_initial_frz   := stk_initial_frz sigma;
            stk_forbidden     := stk_forbidden sigma;
            stk_pending       := stk_pending sigma;
            stk_slash_hist    := stk_slash_hist sigma;
            stk_last_activity := stk_last_activity sigma;
            stk_deactivated   := stk_deactivated sigma;
            stk_delegated_set     := list_remove caller (stk_delegated_set sigma);

            stk_already_denounced     := stk_already_denounced sigma;         |}.

(* --------------------------------------------------------------------------
   T8 — Set delegate  (§5.8 — Mandate A.3 multi-staker, 2026-04-22)
   ------------------------------------------------------------------------ *)

(** [do_set_delegate caller delegate sigma] declares [caller] a delegator of
    [delegate] by adding [caller] to [stk_delegated_set].  Partial mirror of
    proto's [Contract_delegate_storage.set_delegate] for the external-staker
    contract — see "Out of scope" note below.

    Guards:
      - [caller <> delegate]  (caller must be an external staker)
      - ¬(stk_staked_frozen = 0 ∧ stk_total_shares > 0)
          (C14: cannot delegate to a fully-slashed baker — proto raises
           Cannot_stake_on_fully_slashed_delegate at first stake attempt)
    State change: add [caller] to [stk_delegated_set] (idempotent via [list_add]).
    No tez movement at the SPEC level (registration only).

    OUT OF SCOPE — Finding 7k (session 52, 2026-05-05).  Proto's
    [Contract_delegate_storage.set_delegate] does MORE than registration:
    it calls [Stake_storage.add_delegated_stake new_delegate caller_balance]
    (and the symmetric remove for the previous delegate, if any), so the
    new delegate's RAW [Full_staking_balance_repr.delegated] field grows
    by the caller's full current spendable balance at op-application time.
    The spec's per-baker baker abstraction does NOT track individual
    delegator tez balances by design — that responsibility belongs in a
    delegation/token composition layer (see [STATUS.md §"Trust root"
    Finding 7k]).  Until that layer lands, the harness compensates at
    op-application time via [bump_delegated_for_set_delegate]
    (test_helpers/staking_machine.ml).  [Remove when:] delegation
    specification composes with the token CMBT and the composed model
    tracks delegator balances internally. *)

Definition do_set_delegate (delegate caller : address) (sigma : staking_state)
    : option staking_state :=
  if address_eqb caller delegate then None
  else if Z.eqb (stk_staked_frozen sigma) 0 && Z.ltb 0 (stk_total_shares sigma) then None
  else
    Some {| stk_staked_frozen := stk_staked_frozen sigma;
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
            stk_last_activity := stk_last_activity sigma;
            stk_deactivated   := stk_deactivated sigma;
            stk_delegated_set := list_add caller (stk_delegated_set sigma);

            stk_already_denounced := stk_already_denounced sigma;         |}.

(* =========================================================================
   § Helper lemmas
   ========================================================================= *)

(** staker_sum after one update (reuses Pseudotokens.staker_sum_update). *)
Lemma staker_sum_update_eq :
  forall (a : address) (v : Z) (m : staker_map),
  staker_sum (staker_update a v m) =
    staker_sum m - staker_lookup a m + v.
Proof. exact staker_sum_update. Qed.

(** Forall over a staker_map is preserved by staker_update as long as the
    new value also satisfies the predicate. *)
Lemma Forall_staker_update :
  forall (Q : Z -> Prop) (a : address) (v : Z) (m : staker_map),
  Q v ->
  Forall (fun p => Q (snd p)) m ->
  Forall (fun p => Q (snd p)) (staker_update a v m).
Proof.
  intros Q a v m Hv Hm.
  induction m as [| [k w] rest IH].
  - simpl. repeat constructor. exact Hv.
  - simpl. destruct (address_eqb a k).
    + constructor. { simpl. exact Hv. }
      inversion Hm; assumption.
    + constructor. { inversion Hm; simpl; assumption. }
      apply IH. inversion Hm; assumption.
Qed.

(** do_redeem is non-negative when inputs are non-negative. *)
Lemma do_redeem_nonneg : forall u sf ts,
  0 <= u -> 0 <= sf -> 0 <= ts ->
  0 <= do_redeem u sf ts.
Proof.
  intros u sf ts Hu Hsf Hts.
  unfold do_redeem.
  destruct (Z.eqb ts 0). lia.
  apply Z_div_nonneg_nonneg. apply Z.mul_nonneg_nonneg; assumption. lia.
Qed.

(** do_redeem u sf ts <= sf when u <= ts and inputs are non-negative. *)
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

(* =========================================================================
   § shares_of_tez helper
   ========================================================================= *)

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
   § Reward split helpers
   ========================================================================= *)

(** All components of the reward split are non-negative, and their
    sum is bounded above by [rho] (the to_spendable residual is
    non-negative).

    Stage B (2026-05-01): non-negativity of (frozen, wdel) is now
    supplied by the caller as explicit [0 <= fst snap] and
    [0 <= snd snap] hypotheses, replacing the C12-via-[cmap_pair_get_nonneg]
    derivation that used the per-baker snap field. *)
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
  { unfold A, allowed_ext, K_eff.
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

(** apply_reward preserves wf_state given param_wf and a non-negative snap.
    Option B (2026-05-04): raw [to_spendable] is added to [stk_delegated]
    (no W-divide).  Non-negativity now follows directly from
    [reward_split_nonneg]'s [bi + ei + si <= rho] without [Z.div_pos]. *)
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
  unfold wf_state, apply_reward.
  destruct (do_reward_split snap sigma rho) as [[bi ei] si].
  cbv iota in Hn.
  destruct Hn as [Hbi [Hei [Hsi Hsum]]].
  (* Option B: [0 <= rho - (bi + ei + si)] from [Hsum] suffices for C11. *)
  assert (Hto_raw : 0 <= rho - (bi + ei + si)) by lia.
  simpl.
  repeat split; try lia; assumption.
Qed.

(* =========================================================================
   § Payout helpers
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
  intros sigma t c. unfold do_payout. apply Z.le_max_l.
Qed.

Lemma do_payout_le_tez : forall sigma t c,
  0 <= t ->
  Forall (fun p => 0 <= snd p) (stk_slash_hist sigma) ->
  do_payout sigma t c <= t.
Proof.
  intros sigma t c Ht Hhist.
  unfold do_payout.
  assert (Hsd : 0 <= sum_deductions t c (stk_slash_hist sigma))
    by (apply sum_deductions_nonneg; assumption).
  apply Z.max_lub; lia.
Qed.

(* =========================================================================
   § Queue helpers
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
      simpl.
      assert (Hne' : Z.eqb (ureq_cycle h) c' = false).
      { apply Z.eqb_neq. intro Heq.
        apply Z.eqb_eq in Hceq. rewrite Hceq in Heq. exact (Hne Heq). }
      rewrite Hne'. lia.
    + simpl. rewrite IH. reflexivity.
Qed.

(* =========================================================================
   § Key properties  (§6)
   ========================================================================= *)

(** Helper: staker_lookup is non-negative when all entries are non-negative. *)
Lemma staker_lookup_nonneg_forall :
  forall (a : address) (m : staker_map),
  Forall (fun p => 0 <= snd p) m ->
  0 <= staker_lookup a m.
Proof.
  intros a m Hm.
  induction m as [| [k v] rest IH].
  - cbn [staker_lookup]. apply Z.le_refl.
  - cbn [staker_lookup]. destruct (address_eqb a k) eqn:Hak.
    + inversion Hm as [| ? ? Hv ?]. cbn [snd] in Hv. exact Hv.
    + apply IH. inversion Hm; assumption.
Qed.

(** P1: wf preserved by T1 — Stake *)

Lemma do_stake_wf : forall cycle del cal delta sigma sigma',
  wf_state cycle sigma ->
  do_stake del cal delta sigma = Some sigma' ->
  wf_state cycle sigma'.
Proof.
  intros cycle del cal delta sigma sigma' Hwf Hstep.
  unfold wf_state in Hwf.
  destruct Hwf as [HC1 [HC2 [HC3 [HC5 [HC6 [HC7 [HC8 [HC9 [HC10 [HC11 [HC12 HC13]]]]]]]]]]].
  unfold do_stake in Hstep.
  destruct (Z.ltb delta 0) eqn:Hd. { discriminate. }
  apply ltb_false_nonneg in Hd.
  destruct (stk_forbidden sigma) eqn:Hfbdn. { discriminate. }
  (* Finding 7f (2026-05-05): do_stake no longer updates stk_min —
     that moved to [apply_reward] for end-of-block semantics.  C11
     (post-do_stake [stk_delegated] non-negativity) discharged via
     [Z.le_max_l]; C12 / C13 pass through unchanged. *)
  assert (Hnew_nn : 0 <= Z.max 0 (stk_delegated sigma - delta))
    by apply Z.le_max_l.
  destruct (address_eqb cal del).
  - injection Hstep as <-.
    unfold wf_state; simpl. repeat split; try assumption; lia.
  - destruct (Z.eqb K 0). { discriminate. }
    destruct (negb (list_contains cal (stk_delegated_set sigma))) eqn:Hdel. { discriminate. }
    destruct (Z.eqb (stk_staked_frozen sigma) 0 && Z.ltb 0 (stk_total_shares sigma)) eqn:Hfs. { discriminate. }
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
    assert (Hbal : 0 <= bal) by (apply staker_lookup_nonneg_forall; exact HC5).
    unfold wf_state; simpl.
    repeat split; try assumption.
    + lia.                      (* C1 *)
    + lia.                      (* C2 *)
    + apply Forall_staker_update. { lia. } exact HC5.  (* C5 *)
    + rewrite staker_sum_update_eq. unfold bal. lia.   (* C6 *)
Qed.

(** P1 for T2–T7 — reward-split bounds and slash-fold invariants
    are discharged directly below using Layer 2 helper lemmas; each
    [do_*_wf] is closed at Qed. *)

Lemma do_request_unstake_wf : forall cycle del cal tau sigma sigma',
  wf_state cycle sigma ->
  0 <= cycle ->
  do_request_unstake del cal tau cycle sigma = Some sigma' ->
  wf_state cycle sigma'.
Proof.
  intros cycle del cal tau sigma sigma' Hwf Hcyc Hstep.
  destruct Hwf as [HC1 [HC2 [HC3 [HC5 [HC6 [HC7 [HC8 [HC9 [HC10 [HC11 [HC12 HC13]]]]]]]]]]].
  unfold do_request_unstake in Hstep. cbv zeta in Hstep.
  destruct (Z.ltb tau 0) eqn:Htau. { discriminate. }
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
    unfold wf_state; simpl. fold c sf ts bal.
    refine (conj HC1 (conj HC2 (conj _ (conj HC5 (conj HC6 (conj _ (conj _ (conj HC9 (conj HC10 (conj _ (conj HC12 HC13))))))))))).
    + lia.
    + apply Forall_cmap_set. lia. exact HC7.
    + constructor. { simpl. repeat split. exact Htau. exact Hcyc. apply Z.le_refl. } exact HC8.
    + (* C11 (F-39 closure): 0 <= stk_delegated sigma + tau *) lia.
  - (* Case 2: external staker *)
    cbv iota in Hstep.
    fold sf in Hstep. fold ts in Hstep. fold bal in Hstep. fold c in Hstep.
    case_eq (Z.eqb sf 0); intro Hsf0.
    + (* Sub-case A: sf = 0, burn shares, ureq_tez = 0 *)
      rewrite Hsf0 in Hstep. cbv iota in Hstep. injection Hstep as <-.
      unfold wf_state; simpl. fold c sf ts bal.
      refine (conj HC1 (conj _ (conj HC3 (conj _ (conj _ (conj HC7 (conj _ (conj HC9 (conj HC10 (conj HC11 (conj HC12 HC13))))))))))).
      { lia. }
      { apply Forall_staker_update. lia. exact HC5. }
      { rewrite staker_sum_update_eq. unfold bal. lia. }
      { constructor. { simpl. repeat split. lia. exact Hcyc. lia. } exact HC8. }
    + (* sf ≠ 0 *)
      pose proof Hsf0 as Hsf0_eq.
      apply Z.eqb_neq in Hsf0.
      assert (Hsf_pos : 0 < sf) by lia.
      assert (Hmt_nn : 0 <= do_redeem bal sf ts) by (apply do_redeem_nonneg; lia).
      assert (Hmt_le : do_redeem bal sf ts <= sf) by (apply do_redeem_le_sf; lia).
      rewrite Hsf0_eq in Hstep. cbv iota in Hstep.
      destruct (Z.leb (do_redeem bal sf ts) tau) eqn:Hfull.
      * (* Sub-case B: full unstake *)
        cbv iota in Hstep. injection Hstep as <-.
        set (max_tez := do_redeem bal sf ts).
        apply Z.leb_le in Hfull.
        unfold wf_state; simpl. fold c sf ts bal max_tez.
        refine (conj _ (conj _ (conj HC3 (conj _ (conj _ (conj _ (conj _ (conj HC9 (conj HC10 (conj _ (conj HC12 HC13))))))))))).
        { lia. }
        { lia. }
        { apply Forall_staker_update. lia. exact HC5. }
        { rewrite staker_sum_update_eq. unfold bal. lia. }
        { apply Forall_cmap_set. lia. exact HC7. }
        { constructor. { simpl. repeat split. exact Hmt_nn. exact Hcyc. lia. } exact HC8. }
        { (* C11 (F-39 closure): 0 <= stk_delegated sigma + max_tez *) lia. }
      * (* Sub-case C: partial unstake *)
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
        unfold wf_state; simpl. fold c sf ts bal u t.
        refine (conj _ (conj _ (conj HC3 (conj _ (conj _ (conj _ (conj _ (conj HC9 (conj HC10 (conj _ (conj HC12 HC13))))))))))).
        { lia. }
        { lia. }
        { apply Forall_staker_update. lia. exact HC5. }
        { rewrite staker_sum_update_eq. unfold bal. lia. }
        { apply Forall_cmap_set. lia. exact HC7. }
        { constructor. { simpl. repeat split. exact Ht_nn. exact Hcyc. lia. } exact HC8. }
        { (* C11 (F-39 closure): 0 <= stk_delegated sigma + t *) lia. }
Qed.

Lemma do_reward_wf : forall cycle snap rho sigma sigma',
  wf_state cycle sigma ->
  0 <= fst snap -> 0 <= snd snap ->
  param_wf ->
  do_reward snap rho sigma = Some sigma' ->
  wf_state cycle sigma'.
Proof.
  intros cycle snap rho sigma sigma' Hwf Hfr Hwdel Hpwf Hstep.
  unfold do_reward in Hstep.
  destruct (Z.ltb rho 0) eqn:Hrho. { discriminate. }
  apply ltb_false_nonneg in Hrho.
  injection Hstep as <-.
  exact (apply_reward_wf cycle snap sigma rho Hfr Hwdel Hrho Hpwf Hwf).
Qed.

(* =========================================================================
   § Slash-fold helpers  (for do_tick_cycle_wf)
   ========================================================================= *)

Lemma ceil_div_mul_ge : forall a d, 0 < d -> a <= ceil_div a d * d.
Proof.
  intros a d Hd. unfold ceil_div.
  pose proof (Z.div_mod (a + d - 1) d ltac:(lia)) as Hq.
  pose proof (Z.mod_pos_bound (a + d - 1) d Hd) as [_ Hhi].
  nia.
Qed.

(* [allowed_ext_le_staked_frozen] / [allowed_ext_nonneg] moved to
   §Helpers (right after [allowed_ext] definition) so they precede
   [snap_value]'s non-negativity proofs (Finding 7j, session 50,
   2026-05-05). *)

Lemma slash_split_own_le : forall sigma a_tot,
  0 <= stk_self_stake sigma ->
  fst (do_slash_split sigma a_tot) <= stk_self_stake sigma.
Proof.
  intros sigma a_tot HC3.
  unfold do_slash_split.
  set (F := stk_self_stake sigma).
  set (X := allowed_ext sigma).
  destruct (Z.eqb (F + X) 0) eqn:HFX.
  { apply Z.eqb_eq in HFX. simpl. lia. }
  destruct (Z.eqb F 0) eqn:HF.
  { apply Z.eqb_eq in HF. simpl. lia. }
  simpl. apply Z.le_min_l.
Qed.

Lemma slash_split_ext_le : forall cycle sigma a_tot,
  param_wf ->
  wf_state cycle sigma ->
  a_tot <= stk_self_stake sigma + stk_staked_frozen sigma ->
  snd (do_slash_split sigma a_tot) <= stk_staked_frozen sigma.
Proof.
  intros cycle sigma a_tot Hpwf Hwf Hatot.
  destruct Hwf as [HC1 [HC2 [HC3 [HC5 [HC6 [HC7 [HC8 [HC9 [HC10 [HC11 [HC12 HC13]]]]]]]]]]].
  assert (HX_le : allowed_ext sigma <= stk_staked_frozen sigma)
    by apply allowed_ext_le_staked_frozen.
  assert (HX_nn : 0 <= allowed_ext sigma)
    by (apply allowed_ext_nonneg; [exact Hpwf | exact HC3 | exact HC1]).
  unfold do_slash_split.
  set (F := stk_self_stake sigma).
  set (X := allowed_ext sigma).
  destruct (Z.eqb (F + X) 0) eqn:HFX.
  { apply Z.eqb_eq in HFX. simpl. exact HC1. }
  apply Z.eqb_neq in HFX.
  assert (HFXpos : 0 < F + X) by lia.
  destruct (Z.eqb F 0) eqn:HF.
  { apply Z.eqb_eq in HF. simpl. lia. }
  apply Z.eqb_neq in HF.
  assert (HFpos : 0 < F) by lia.
  simpl.
  set (cd := ceil_div (a_tot * F) (F + X)).
  assert (Hcd_ge : a_tot * F <= cd * (F + X)).
  { unfold cd. apply ceil_div_mul_ge. exact HFXpos. }
  destruct (Z_le_dec cd F) as [Hcd_le | Hcd_gt].
  - rewrite Z.min_r by exact Hcd_le.
    assert (Ha1 : (a_tot - cd) * F <= cd * X) by nia.
    assert (Ha2 : cd * X <= F * X)
      by (apply Z.mul_le_mono_nonneg_r; [exact HX_nn | exact Hcd_le]).
    assert (Ha3 : F * X <= F * stk_staked_frozen sigma)
      by (apply Z.mul_le_mono_nonneg_l; [lia | exact HX_le]).
    nia.
  - rewrite Z.min_l by lia. lia.
Qed.

(* [apply_one_pending_stk_cycle] removed (Stage A+C, 2026-04-30): the
   [stk_cycle] field is gone — cycle now lives on [network_state]. *)

Lemma apply_one_pending_stk_queue : forall sigma mp,
  stk_queue (apply_one_pending sigma mp) = stk_queue sigma.
Proof.
  intros sigma mp.
  unfold apply_one_pending.
  set (m := fst mp). set (p := fst (snd mp)). set (is_self := snd (snd mp)).
  set (e := do_eff_pct sigma m p).
  set (b := cmap_get m (stk_initial_frz sigma)).
  set (gross := (e * b) / 10000).
  set (net := if is_self then (gross * (G + 1)) / (G + 2) else gross).
  set (a_tot := Z.min net (stk_self_stake sigma + stk_staked_frozen sigma)).
  destruct (do_slash_split sigma a_tot) as [a_own a_ext].
  unfold apply_slash_amounts. simpl. reflexivity.
Qed.

Lemma apply_one_pending_stk_pending : forall sigma mp,
  stk_pending (apply_one_pending sigma mp) = stk_pending sigma.
Proof.
  intros sigma mp.
  unfold apply_one_pending.
  set (m := fst mp). set (p := fst (snd mp)). set (is_self := snd (snd mp)).
  set (e := do_eff_pct sigma m p).
  set (b := cmap_get m (stk_initial_frz sigma)).
  set (gross := (e * b) / 10000).
  set (net := if is_self then (gross * (G + 1)) / (G + 2) else gross).
  set (a_tot := Z.min net (stk_self_stake sigma + stk_staked_frozen sigma)).
  destruct (do_slash_split sigma a_tot) as [a_own a_ext].
  unfold apply_slash_amounts. simpl. reflexivity.
Qed.

Lemma apply_one_pending_stk_forbidden : forall sigma mp,
  stk_forbidden (apply_one_pending sigma mp) = stk_forbidden sigma.
Proof.
  intros sigma mp.
  unfold apply_one_pending.
  set (m := fst mp). set (p := fst (snd mp)). set (is_self := snd (snd mp)).
  set (e := do_eff_pct sigma m p).
  set (b := cmap_get m (stk_initial_frz sigma)).
  set (gross := (e * b) / 10000).
  set (net := if is_self then (gross * (G + 1)) / (G + 2) else gross).
  set (a_tot := Z.min net (stk_self_stake sigma + stk_staked_frozen sigma)).
  destruct (do_slash_split sigma a_tot) as [a_own a_ext].
  unfold apply_slash_amounts. simpl. reflexivity.
Qed.

(* [fold_apply_one_pending_stk_cycle] removed (Stage A+C, 2026-04-30): the
   [stk_cycle] field is gone — cycle now lives on [network_state]. *)

Lemma fold_apply_one_pending_stk_queue : forall xs sigma,
  stk_queue (fold_left apply_one_pending xs sigma) = stk_queue sigma.
Proof.
  intros xs. induction xs as [| x xs IH]; intros sigma.
  - simpl. reflexivity.
  - simpl. rewrite IH. apply apply_one_pending_stk_queue.
Qed.

Lemma fold_apply_one_pending_stk_pending : forall xs sigma,
  stk_pending (fold_left apply_one_pending xs sigma) = stk_pending sigma.
Proof.
  intros xs. induction xs as [| x xs IH]; intros sigma.
  - simpl. reflexivity.
  - simpl. rewrite IH. apply apply_one_pending_stk_pending.
Qed.

Lemma fold_apply_one_pending_stk_forbidden : forall xs sigma,
  stk_forbidden (fold_left apply_one_pending xs sigma) = stk_forbidden sigma.
Proof.
  intros xs. induction xs as [| x xs IH]; intros sigma.
  - simpl. reflexivity.
  - simpl. rewrite IH. apply apply_one_pending_stk_forbidden.
Qed.

Lemma apply_one_pending_wf : forall cycle sigma mp,
  param_wf -> wf_state cycle sigma ->
  wf_state cycle (apply_one_pending sigma mp).
Proof.
  intros cycle sigma mp Hpwf Hwf.
  destruct Hwf as [HC1 [HC2 [HC3 [HC5 [HC6 [HC7 [HC8 [HC9 [HC10 [HC11 [HC12 HC13]]]]]]]]]]].
  unfold apply_one_pending.
  set (m := fst mp). set (p := fst (snd mp)). set (is_self := snd (snd mp)).
  set (e := do_eff_pct sigma m p).
  set (b := cmap_get m (stk_initial_frz sigma)).
  set (gross := (e * b) / 10000).
  set (net := if is_self then (gross * (G + 1)) / (G + 2) else gross).
  set (a_tot := Z.min net (stk_self_stake sigma + stk_staked_frozen sigma)).
  cbv zeta.
  assert (Ha_tot_le : a_tot <= stk_self_stake sigma + stk_staked_frozen sigma)
    by (unfold a_tot; apply Z.le_min_r).
  destruct (do_slash_split sigma a_tot) as [a_own a_ext] eqn:Hsp.
  assert (Ha_own_le : a_own <= stk_self_stake sigma).
  { pose proof (slash_split_own_le sigma a_tot HC3) as H.
    rewrite Hsp in H. simpl in H. exact H. }
  assert (Ha_ext_le : a_ext <= stk_staked_frozen sigma).
  { pose proof (slash_split_ext_le cycle sigma a_tot Hpwf
      (conj HC1 (conj HC2 (conj HC3 (conj HC5 (conj HC6 (conj HC7
        (conj HC8 (conj HC9 (conj HC10 (conj HC11 (conj HC12 HC13)))))))))))
      Ha_tot_le) as H.
    rewrite Hsp in H. simpl in H. exact H. }
  unfold apply_slash_amounts. cbv zeta.
  unfold wf_state. simpl.
  refine (conj _ (conj HC2 (conj _ (conj HC5 (conj HC6 (conj HC7 (conj HC8 (conj HC9 (conj HC10 (conj HC11 (conj HC12 HC13))))))))))).
  - lia.
  - lia.
Qed.

Lemma fold_left_apply_one_pending_wf : forall cycle xs sigma,
  param_wf -> wf_state cycle sigma ->
  wf_state cycle (fold_left apply_one_pending xs sigma).
Proof.
  intros cycle xs. induction xs as [| x xs IH]; intros sigma Hpwf Hwf.
  - simpl. exact Hwf.
  - simpl. apply IH. exact Hpwf.
    apply apply_one_pending_wf. exact Hpwf. exact Hwf.
Qed.

(** Stage A+C (2026-04-30): renamed from [do_tick_cycle_wf].
    [tick_baker_cycle_end] does NOT bump the cycle internally; the
    network-level [do_global_tick] handles that.  Hence the post-state
    is well-formed at the *same* [cycle] the input state was at, and
    [Hcyc2 : stk_cycle sigma2 = stk_cycle sigma] is no longer needed
    (the field is gone). *)
Lemma tick_baker_cycle_end_wf : forall cycle snap rho sigma sigma',
  wf_state cycle sigma ->
  0 <= fst snap -> 0 <= snd snap ->
  param_wf ->
  tick_baker_cycle_end snap cycle rho sigma = Some sigma' ->
  wf_state cycle sigma'.
Proof.
  intros cycle snap rho sigma sigma' Hwf Hfr Hwdel Hpwf Hstep.
  destruct Hwf as [HC1 [HC2 [HC3 [HC5 [HC6 [HC7 [HC8 [HC9 [HC10 [HC11 [HC12 HC13]]]]]]]]]]].
  unfold tick_baker_cycle_end in Hstep.
  destruct (Z.ltb rho 0) eqn:Hrho. { discriminate. }
  apply ltb_false_nonneg in Hrho.
  cbv zeta in Hstep.
  set (sigma1 := apply_reward snap sigma rho) in *.
  set (appl := filter (fun mp => Z.ltb (fst mp) cycle)
                      (stk_pending sigma1)) in *.
  set (rem  := filter (fun mp => negb (Z.ltb (fst mp) cycle))
                      (stk_pending sigma1)) in *.
  set (sigma2 := fold_left apply_one_pending appl sigma1) in *.
  assert (Hwf1 : wf_state cycle sigma1).
  { apply apply_reward_wf with (snap := snap);
      [exact Hfr | exact Hwdel | exact Hrho | exact Hpwf |
       exact (conj HC1 (conj HC2 (conj HC3 (conj HC5 (conj HC6 (conj HC7
         (conj HC8 (conj HC9 (conj HC10 (conj HC11 (conj HC12 HC13))))))))))) ]. }
  assert (Hwf2 : wf_state cycle sigma2).
  { unfold sigma2. apply fold_left_apply_one_pending_wf.
    exact Hpwf. exact Hwf1. }
  assert (Hpend_s1 : stk_pending sigma1 = stk_pending sigma).
  { unfold sigma1, apply_reward.
    destruct (do_reward_split snap sigma rho) as [[bi ei] si].
    simpl. reflexivity. }
  assert (Hfbdn2 : stk_forbidden sigma2 = stk_forbidden sigma).
  { unfold sigma2. rewrite fold_apply_one_pending_stk_forbidden.
    unfold sigma1, apply_reward.
    destruct (do_reward_split snap sigma rho) as [[bi ei] si].
    simpl. reflexivity. }
  assert (Hqueue2 : stk_queue sigma2 = stk_queue sigma).
  { unfold sigma2. rewrite fold_apply_one_pending_stk_queue.
    unfold sigma1, apply_reward.
    destruct (do_reward_split snap sigma rho) as [[bi ei] si].
    simpl. reflexivity. }
  destruct Hwf2 as [HC1'' [HC2'' [HC3'' [HC5'' [HC6'' [HC7'' [HC8'' [HC9'' [HC10'' [HC11'' [HC12'' HC13'']]]]]]]]]]].
  clearbody sigma1 sigma2 appl.
  simpl in Hstep.
  injection Hstep as <-.
  unfold wf_state. simpl.
  refine (conj HC1'' (conj HC2'' (conj HC3'' (conj HC5'' (conj HC6'' (conj HC7'' (conj _ (conj _ (conj _ (conj HC11'' (conj _ _))))))))))).
  - (* C8: queue preserved by reward+slash; cycle parameter unchanged *)
    rewrite Hqueue2.
    eapply Forall_impl; [| exact HC8].
    intros r [H1 [H2 H3]]. repeat split; assumption.
  - (* C9: rem ⊆ pending sigma1 = pending sigma; cycle parameter unchanged *)
    apply Forall_forall. intros mp Hmp.
    unfold rem in Hmp. apply filter_In in Hmp as [Hin_s1 _].
    rewrite Hpend_s1 in Hin_s1.
    rewrite Forall_forall in HC9. specialize (HC9 mp Hin_s1).
    exact HC9.
  - (* C10: new_forbidden = false → rem = [] *)
    intro Hnf.
    destruct (stk_forbidden sigma2) eqn:Hfbdn2_val.
    + cbv iota in Hnf.
      apply Bool.negb_false_iff in Hnf.
      apply Bool.andb_true_iff in Hnf as [Hpc _].
      destruct rem as [| x xs].
      * reflexivity.
      * simpl in Hpc. discriminate.
    + assert (Hfbdn_sigma : stk_forbidden sigma = false)
        by exact (eq_sym Hfbdn2).
      apply HC10 in Hfbdn_sigma.
      unfold rem. rewrite Hpend_s1. rewrite Hfbdn_sigma. reflexivity.
  - (* C12 (Finding 7f, 2026-05-05): post.stk_min := stk_delegated s4
       (cycle-end reset).  Non-negative by HC11''. *)
    exact HC11''.
  - (* C13: post.stk_snap_min := stk_min_delegated_in_cycle s4 = sigma2's
       running min, non-negative by HC12''. *)
    exact HC12''.
Qed.

Lemma do_denounce_wf : forall cycle m level round mb is_self sigma sigma',
  wf_state cycle sigma ->
  do_denounce m level round mb is_self cycle sigma = Some sigma' ->
  wf_state cycle sigma'.
Proof.
  intros cycle m level round mb is_self sigma sigma' Hwf Hstep.
  destruct Hwf as [HC1 [HC2 [HC3 [HC5 [HC6 [HC7 [HC8 [HC9 [HC10 [HC11 [HC12 HC13]]]]]]]]]]].
  unfold do_denounce in Hstep.
  (* Guard 1: cycle >= m *)
  destruct (Z.ltb cycle m) eqn:Hg1. { discriminate. }
  apply ltb_false_le in Hg1.
  (* Guard 2 & 3 *)
  destruct (Z.leb (m + R) cycle). { discriminate. }
  destruct (Z.leb 10000 (cmap_get m (stk_slash_hist sigma))). { discriminate. }
  (* Guard 4 (Finding 4f): stk_deactivated *)
  destruct (stk_deactivated sigma). { discriminate. }
  (* Guard 5 (B.4 alignment, 2026-04-23): stk_forbidden *)
  destruct (stk_forbidden sigma). { discriminate. }
  (* Guard 6 (F-10 closure): per-(level, round, kind) dedup *)
  destruct (already_denounced m level round (mb_kind_of mb)
              (stk_already_denounced sigma)). { discriminate. }
  injection Hstep as <-.
  (* Output: only stk_forbidden (→ true), stk_pending, and
     stk_already_denounced change. *)
  unfold wf_state; simpl.
  refine (conj HC1 (conj HC2 (conj HC3
         (conj HC5 (conj HC6 (conj HC7 (conj HC8
         (conj _ (conj _ (conj HC11 (conj HC12 HC13))))))))))).
  - (* C9: (m, p) :: pending, cycle unchanged *)
    constructor. { simpl. exact Hg1. } exact HC9.
  - (* C10: stk_forbidden = true, vacuously true *)
    intros Hf. discriminate.
Qed.

(** GP #5 — Denunciation dedup (StakingSpec.tex, prop:denounce-dedup).
    A T5 ([do_denounce]) call whose [(m, level, round, kind)] tuple is
    already recorded in [stk_already_denounced] returns [None].  Direct
    consequence of Guard 6 (F-10 closure) in [do_denounce]; any of the
    earlier guards may also short-circuit to [None], but the result is
    [None] regardless. *)
Lemma denounce_dedup : forall cycle m level round mb is_self sigma,
  already_denounced m level round (mb_kind_of mb)
                    (stk_already_denounced sigma) = true ->
  do_denounce m level round mb is_self cycle sigma = None.
Proof.
  intros cycle m level round mb is_self sigma Hdup.
  unfold do_denounce.
  destruct (Z.ltb cycle m); [reflexivity|].
  destruct (Z.leb (m + R) cycle); [reflexivity|].
  destruct (Z.leb 10000 (cmap_get m (stk_slash_hist sigma))); [reflexivity|].
  destruct (stk_deactivated sigma); [reflexivity|].
  destruct (stk_forbidden sigma); [reflexivity|].
  rewrite Hdup. reflexivity.
Qed.

(** Per-baker head-of-pending fact: every successful [do_denounce] with
    misbehaviour kind [Double_attestation combined_n] pushes a single
    pending entry whose recorded slash percent is exactly
    [do_slash_pct (Double_attestation combined_n)] — independent of any
    per-baker individual rights count.  Building block for GP #10
    (batch slash uniformity at the network level). *)
Lemma do_denounce_combined_head :
  forall m level round combined_n is_self cycle sigma s',
    do_denounce m level round (Double_attestation combined_n) is_self
                cycle sigma = Some s' ->
    stk_pending s' =
      (m, (do_slash_pct (Double_attestation combined_n), is_self))
      :: stk_pending sigma.
Proof.
  intros m level round combined_n is_self cycle sigma s' Hop.
  unfold do_denounce in Hop.
  destruct (Z.ltb cycle m); [discriminate|].
  destruct (Z.leb (m + R) cycle); [discriminate|].
  destruct (Z.leb 10000 (cmap_get m (stk_slash_hist sigma))); [discriminate|].
  destruct (stk_deactivated sigma); [discriminate|].
  destruct (stk_forbidden sigma); [discriminate|].
  destruct (already_denounced m level round
              (mb_kind_of (Double_attestation combined_n))
              (stk_already_denounced sigma)); [discriminate|].
  injection Hop as <-. simpl. reflexivity.
Qed.

Lemma do_finalize_wf : forall cycle staker c sigma sigma',
  wf_state cycle sigma ->
  budget_ok sigma ->
  Forall (fun p => 0 <= snd p) (stk_slash_hist sigma) ->
  do_finalize staker c cycle sigma = Some sigma' ->
  wf_state cycle sigma'.
Proof.
  intros cycle staker c sigma sigma' Hwf Hbgt Hhist_nn Hstep.
  destruct Hwf as [HC1 [HC2 [HC3 [HC5 [HC6 [HC7 [HC8 [HC9 [HC10 [HC11 [HC12 HC13]]]]]]]]]]].
  unfold do_finalize in Hstep.
  destruct (queue_find staker c (stk_queue sigma)) as [r|] eqn:Hfound. 2: discriminate.
  destruct (Z.ltb cycle (c + D + R)) eqn:Hdelay. { discriminate. }
  injection Hstep as <-.
  set (pay := do_payout sigma (ureq_tez r) c).
  (* r is in the queue, so ureq_tez r ≥ 0 *)
  assert (Hrin : In r (stk_queue sigma)) by (apply queue_find_in in Hfound; exact Hfound).
  assert (HC8_tez : Forall (fun r => 0 <= ureq_tez r) (stk_queue sigma)).
  { apply Forall_impl with (fun r => 0 <= ureq_tez r /\ 0 <= ureq_cycle r /\ ureq_cycle r <= cycle).
    intros x [H _]. exact H. exact HC8. }
  assert (Htez_r : 0 <= ureq_tez r).
  { rewrite Forall_forall in HC8_tez. apply HC8_tez. exact Hrin. }
  assert (Hpay_le : pay <= ureq_tez r).
  { unfold pay. apply do_payout_le_tez. exact Htez_r. exact Hhist_nn. }
  assert (Hpay_nn : 0 <= pay) by apply do_payout_nonneg.
  (* queue_tez_for c after removal: decreases by ureq_tez r *)
  assert (Hrm_eq : queue_tez_for c (queue_remove_one staker c (stk_queue sigma)) +
                   ureq_tez r = queue_tez_for c (stk_queue sigma))
    by (apply queue_tez_remove_same; exact Hfound).
  assert (Hrm_nn : 0 <= queue_tez_for c (queue_remove_one staker c (stk_queue sigma))).
  { apply queue_tez_for_nonneg. apply Forall_queue_remove. exact HC8_tez. }
  (* pay ≤ cmap_get c uf *)
  specialize (Hbgt c) as Hbgt_c.
  assert (Hpay_uf : pay <= cmap_get c (stk_unstaked_frz sigma)) by lia.
  unfold wf_state; simpl.
  refine (conj HC1 (conj HC2 (conj HC3 (conj HC5 (conj HC6 (conj _ (conj _ (conj HC9 (conj HC10 (conj _ (conj HC12 HC13))))))))))).
  - apply Forall_cmap_set. lia. exact HC7.
  - apply Forall_queue_remove. exact HC8.
  - (* C11 (F-39 closure): 0 <= Z.max 0 (stk_delegated sigma - ureq_tez r) *)
    apply Z.le_max_l.
Qed.

Lemma do_change_delegate_wf : forall cycle caller sigma sigma',
  wf_state cycle sigma ->
  0 <= cycle ->
  do_change_delegate caller cycle sigma = Some sigma' ->
  wf_state cycle sigma'.
Proof.
  intros cycle caller sigma sigma' Hwf Hcyc Hstep.
  destruct Hwf as [HC1 [HC2 [HC3 [HC5 [HC6 [HC7 [HC8 [HC9 [HC10 [HC11 [HC12 HC13]]]]]]]]]]].
  unfold do_change_delegate in Hstep. cbv zeta in Hstep.
  set (sf  := stk_staked_frozen sigma).
  set (ts  := stk_total_shares sigma).
  set (bal := staker_lookup caller (stk_ledger sigma)).
  set (c   := cycle).
  assert (Hbal  : 0 <= bal)
    by (apply staker_lookup_nonneg_forall; exact HC5).
  assert (Hblts : bal <= ts).
  { apply (Z.le_trans _ (staker_sum (stk_ledger sigma))).
    - unfold bal. apply staker_lookup_le_sum. exact HC5.
    - apply Z.eq_le_incl. exact HC6. }
  fold sf in Hstep. fold ts in Hstep. fold bal in Hstep. fold c in Hstep.
  case_eq (Z.eqb bal 0); intro Hbal0; rewrite Hbal0 in Hstep; cbv iota in Hstep.
  - (* Sub-case Z: bal = 0, pure no-op except delegated_set *)
    injection Hstep as <-.
    unfold wf_state; simpl.
    repeat split; try assumption; try lia.
  - (* sf = 0 or sf <> 0, bal <> 0 *)
    case_eq (Z.eqb sf 0); intro Hsf0; rewrite Hsf0 in Hstep; cbv iota in Hstep;
      injection Hstep as <-.
    + (* Sub-case A: sf = 0, ureq_tez = 0 *)
      unfold wf_state; simpl. fold c sf ts bal.
      refine (conj HC1 (conj _ (conj HC3
             (conj _ (conj _ (conj HC7 (conj _ (conj HC9 (conj HC10 (conj HC11 (conj HC12 HC13))))))))))).
      * lia.
      * apply Forall_staker_update. lia. exact HC5.
      * rewrite staker_sum_update_eq. unfold bal. lia.
      * constructor. { simpl. repeat split. lia. exact Hcyc. lia. } exact HC8.
    + (* Sub-case B: sf ≠ 0, t = do_redeem bal sf ts *)
      apply Z.eqb_neq in Hsf0.
      assert (Ht_nn : 0 <= do_redeem bal sf ts)
        by (apply do_redeem_nonneg; lia).
      assert (Ht_le : do_redeem bal sf ts <= sf)
        by (apply do_redeem_le_sf; lia).
      set (t := do_redeem bal sf ts).
      unfold wf_state; simpl. fold c sf ts bal t.
      refine (conj _ (conj _ (conj HC3
             (conj _ (conj _ (conj _ (conj _ (conj HC9 (conj HC10 (conj HC11 (conj HC12 HC13))))))))))).
      * lia.
      * lia.
      * apply Forall_staker_update. lia. exact HC5.
      * rewrite staker_sum_update_eq. unfold bal. lia.
      * apply Forall_cmap_set.
        { assert (Hold : 0 <= cmap_get c (stk_unstaked_frz sigma))
            by (apply cmap_get_nonneg; exact HC7). lia. }
        exact HC7.
      * constructor. { simpl. repeat split. exact Ht_nn. exact Hcyc. lia. } exact HC8.
Qed.

(** P2: share supply conservation — C6 after T1 *)

Lemma do_stake_share_supply : forall cycle del cal delta sigma sigma',
  wf_state cycle sigma ->
  do_stake del cal delta sigma = Some sigma' ->
  staker_sum (stk_ledger sigma') = stk_total_shares sigma'.
Proof.
  intros cycle del cal delta sigma sigma' Hwf Hstep.
  unfold wf_state in Hwf.
  destruct Hwf as [_ [_ [_ [_ [HC6 _]]]]].
  unfold do_stake in Hstep.
  destruct (Z.ltb delta 0). { discriminate. }
  destruct (stk_forbidden sigma). { discriminate. }
  destruct (address_eqb cal del).
  - injection Hstep as <-. simpl. exact HC6.
  - destruct (Z.eqb K 0). { discriminate. }
    destruct (negb (list_contains cal (stk_delegated_set sigma))). { discriminate. }
    destruct (Z.eqb (stk_staked_frozen sigma) 0 && Z.ltb 0 (stk_total_shares sigma)). { discriminate. }
    injection Hstep as <-. simpl.
    rewrite staker_sum_update_eq. lia.
Qed.

(** P3: exchange rate non-decreasing under reward.
    The total_shares field is unchanged by apply_reward; stakers_inc >= 0
    (proved in reward_split_nonneg). *)

Lemma reward_rate_monotone : forall cycle snap rho sigma sigma',
  0 <= fst snap -> 0 <= snd snap ->
  0 < stk_total_shares sigma ->
  param_wf ->
  wf_state cycle sigma ->
  do_reward snap rho sigma = Some sigma' ->
  stk_staked_frozen sigma * stk_total_shares sigma <=
  stk_staked_frozen sigma' * stk_total_shares sigma'.
Proof.
  intros cycle snap rho sigma sigma' Hfr Hwdel Hts Hpwf Hwf Hstep.
  unfold do_reward in Hstep.
  destruct (Z.ltb rho 0) eqn:Hrho. { discriminate. }
  apply ltb_false_nonneg in Hrho.
  injection Hstep as <-.
  unfold apply_reward.
  destruct Hpwf as [_ [_ [_ [_ [_ [_ [HG [HL [HW [HK [HE1 [HE2 _]]]]]]]]]]]].
  pose proof (reward_split_nonneg cycle snap sigma rho Hfr Hwdel Hrho HG HK HL HW HE1 HE2 Hwf) as Hnn.
  destruct (do_reward_split snap sigma rho) as [[bi ei] si] eqn:Hsplit.
  simpl in Hnn.
  destruct Hnn as [_ [_ Hsi]].
  simpl.
  nia.
Qed.

(** P4: exchange rate non-increasing under a single slash step.
    apply_slash_amounts decreases staked_frozen by a_ext while leaving
    total_shares unchanged, so the rate sf/ts can only fall.
    Note: the full do_tick_cycle also applies a reward (rate-increasing), so
    P4 is stated here for the atomic slash application, matching the LaTeX. *)

Lemma slash_rate_anti_monotone : forall sigma a_own a_ext,
  0 < stk_total_shares sigma ->
  0 <= a_ext ->
  stk_staked_frozen (apply_slash_amounts sigma a_own a_ext) *
  stk_total_shares sigma <=
  stk_staked_frozen sigma *
  stk_total_shares (apply_slash_amounts sigma a_own a_ext).
Proof.
  intros sigma a_own a_ext Hts Ha.
  unfold apply_slash_amounts. simpl.
  nia.
Qed.

(** P5: last-redeemer exactness *)

Lemma last_redeemer_exact : forall sigma,
  0 < stk_total_shares sigma ->
  do_redeem (stk_total_shares sigma)
            (stk_staked_frozen sigma)
            (stk_total_shares sigma)
  = stk_staked_frozen sigma.
Proof.
  intros sigma Hts.
  unfold do_redeem.
  destruct (Z.eqb (stk_total_shares sigma) 0) eqn:Heq.
  - apply Z.eqb_eq in Heq. lia.
  - apply Z.eqb_neq in Heq.
    rewrite Z.mul_comm. apply Z.div_mul. exact Heq.
Qed.

(** P6: slash accumulation cap — slash_history(m) <= 10000 (= 100% at
    0.01% precision) *)

Lemma slash_hist_cap : forall sigma m,
  Forall (fun p => snd p <= 10000) (stk_slash_hist sigma) ->
  cmap_get m (stk_slash_hist sigma) <= 10000.
Proof.
  intros sigma m Hhist.
  induction (stk_slash_hist sigma) as [| [k v] rest IH].
  - simpl. lia.
  - inversion Hhist as [| ? ? Hle Hrest]. simpl in Hle.
    simpl. destruct (Z.eqb k m). exact Hle. apply IH. exact Hrest.
Qed.

(** GP #16 — No silent slash debt, standalone form (StakingSpec.tex,
    prop:no-silent-slash-debt).  Contrapositive of [wf_state] clause C10
    ([stk_forbidden = false -> stk_pending = []]).  Lifted as a named
    corollary for citation by T5/T10 proofs and external readers. *)
Lemma pending_implies_forbidden : forall cycle sigma,
  wf_state cycle sigma ->
  stk_pending sigma <> [] ->
  stk_forbidden sigma = true.
Proof.
  intros cycle sigma Hwf Hp.
  destruct Hwf as
    [_ [_ [_ [_ [_ [_ [_ [_ [HC10 [_ [_ _]]]]]]]]]]].
  destruct (stk_forbidden sigma) eqn:Hf.
  - reflexivity.
  - exfalso. apply Hp. apply HC10. reflexivity.
Qed.

(** P7: unfinalizable period *)

Lemma finalize_delay : forall cycle staker c sigma sigma',
  do_finalize staker c cycle sigma = Some sigma' ->
  c + D + R <= cycle.
Proof.
  intros cycle staker c sigma sigma' H.
  unfold do_finalize in H.
  destruct (queue_find staker c (stk_queue sigma)) as [r|]. 2: discriminate.
  destruct (Z.ltb cycle (c + D + R)) eqn:Hlt. { discriminate. }
  apply ltb_false_le in Hlt. lia.
Qed.

(** P8: baker edge non-negativity — RETIRED (Finding 7l, 2026-05-06).
    The [stk_baker_edge] field was merged into [stk_self_stake]; the
    non-negativity invariant is now subsumed by C3 ([0 <=
    stk_self_stake sigma]).  Kept as a doc anchor for the P-numbering. *)

(** P9: baking power <= voting power
    Requires W >= 1 and non-negative parameter bounds. *)

Lemma baking_le_voting : forall cycle sigma,
  1 <= W -> 0 <= L -> 0 <= K_eff ->
  wf_state cycle sigma ->
  do_baking_power sigma <= do_voting_power sigma.
Proof.
  intros cycle sigma HW HL HKeff Hwf.
  unfold wf_state in Hwf.
  destruct Hwf as [HC1 [_ [HC3 [_ [_ [_ [_ [_ [_ [HC11 _]]]]]]]]]].
  unfold do_baking_power, do_voting_power, do_apply_limits, allowed_ext.
  set (sf  := stk_staked_frozen sigma).
  set (F   := stk_self_stake sigma).
  set (del := stk_delegated sigma).
  set (A   := Z.min sf (F * K_eff / 1000000)).
  assert (HA_le  : A <= sf)   by (unfold A; apply Z.le_min_l).
  assert (HA_nn  : 0 <= A)    by
    (unfold A; apply Z.min_glb; [exact HC1 |
       apply Z_div_nonneg_nonneg;
         [apply Z.mul_nonneg_nonneg; [exact HC3 | exact HKeff] | lia]]).
  assert (Hd1_nn : 0 <= del + (sf - A)) by lia.
  set (d_eff := Z.min (del + (sf - A)) (F * L)).
  assert (Hde_le : d_eff <= del + (sf - A)) by (unfold d_eff; apply Z.le_min_l).
  assert (Hde_nn : 0 <= d_eff) by
    (unfold d_eff; apply Z.min_glb;
       [lia | apply Z.mul_nonneg_nonneg; [exact HC3 | exact HL]]).
  assert (Hwdel  : d_eff / W <= d_eff).
  { apply Z.div_le_upper_bound. lia.
    assert (Hring : W * d_eff = d_eff + (W - 1) * d_eff) by ring.
    assert (Hmul  : 0 <= (W - 1) * d_eff) by
      (apply Z.mul_nonneg_nonneg; lia).
    lia. }
  lia.
Qed.

(** P10: voting power monotone under T1.

    Option B (2026-05-04): with [stk_delegated] back to RAW (decremented
    by [delta] directly), monotonicity drops the [1 <= W] requirement.
    Two cases under the [Z.max 0] clamp:
    - if [stk_delegated >= delta], new delegated = stk_delegated - delta;
      net delta to voting power = delta + (stk_delegated - delta) -
      stk_delegated = 0;
    - if [stk_delegated < delta], new delegated = 0; net delta =
      delta - stk_delegated > 0 (since stk_delegated >= 0 by C11).
    Both cases preserve voting-power monotonicity. *)

Lemma stake_voting_monotone : forall cycle del cal delta sigma sigma',
  wf_state cycle sigma ->
  do_stake del cal delta sigma = Some sigma' ->
  0 <= delta ->
  do_voting_power sigma <= do_voting_power sigma'.
Proof.
  intros cycle del cal delta sigma sigma' Hwf Hstep Hdelta.
  destruct Hwf as
    [_ [_ [_ [_ [_ [_ [_ [_ [_ [HC11 _]]]]]]]]]].
  unfold do_voting_power.
  unfold do_stake in Hstep.
  destruct (Z.ltb delta 0) eqn:Hd. { discriminate. }
  destruct (stk_forbidden sigma). { discriminate. }
  destruct (address_eqb cal del).
  - injection Hstep as <-. simpl.
    set (X := stk_delegated sigma - delta).
    destruct (Z_lt_le_dec X 0) as [Hlt | Hge].
    + assert (HmaxL : Z.max 0 X = 0)
        by (apply Z.max_l; lia).
      rewrite HmaxL. unfold X in Hlt. lia.
    + assert (HmaxR : Z.max 0 X = X)
        by (apply Z.max_r; exact Hge).
      rewrite HmaxR. unfold X in *. lia.
  - destruct (Z.eqb K 0). { discriminate. }
    destruct (negb (list_contains cal (stk_delegated_set sigma))). { discriminate. }
    destruct (Z.eqb (stk_staked_frozen sigma) 0 && Z.ltb 0 (stk_total_shares sigma)). { discriminate. }
    injection Hstep as <-. simpl.
    set (X := stk_delegated sigma - delta).
    destruct (Z_lt_le_dec X 0) as [Hlt | Hge].
    + assert (HmaxL : Z.max 0 X = 0)
        by (apply Z.max_l; lia).
      rewrite HmaxL. unfold X in Hlt. lia.
    + assert (HmaxR : Z.max 0 X = X)
        by (apply Z.max_r; exact Hge).
      rewrite HmaxR. unfold X in *. lia.
Qed.

(** GP #2 — Voting power monotone under T2 / T3 / T4 / T5
    (StakingSpec.tex, prop:voting-monotone).  Companion lemmas to
    [stake_voting_monotone] (T1).  T2 (request_unstake) and T5
    (denounce) preserve voting power exactly: T2 moves tez from
    [stk_staked_frozen] / [stk_self_stake] into [stk_delegated] (the
    sum is unchanged), and T5 only flips bookkeeping fields
    ([stk_forbidden], pending, already-denounced).  T3 (reward) is
    non-decreasing: [voting_power(s') = voting_power(sigma) + rho]
    when [rho >= 0].  T4 (apply_one_pending) is non-increasing under
    wf assumptions ensuring the slashed amount is non-negative. *)

(** T2 — Request unstake preserves voting power exactly. *)
Lemma request_unstake_voting_preserves :
  forall cycle del cal tau sigma sigma',
    do_request_unstake del cal tau cycle sigma = Some sigma' ->
    do_voting_power sigma' = do_voting_power sigma.
Proof.
  intros cycle del cal tau sigma sigma' Hstep.
  unfold do_request_unstake in Hstep.
  unfold do_voting_power.
  destruct (Z.ltb tau 0); [discriminate|].
  destruct (address_eqb cal del).
  - (* Case 1: self-stake unstake *)
    destruct (Z.ltb (stk_self_stake sigma) tau); [discriminate|].
    injection Hstep as <-. simpl. lia.
  - (* Case 2: external staker *)
    destruct (Z.eqb (stk_staked_frozen sigma) 0).
    + (* Sub-case A: fully slashed *)
      injection Hstep as <-. simpl. lia.
    + destruct (Z.leb (do_redeem (staker_lookup cal (stk_ledger sigma))
                                  (stk_staked_frozen sigma)
                                  (stk_total_shares sigma)) tau).
      * (* Sub-case B *) injection Hstep as <-. simpl. lia.
      * (* Sub-case C *) injection Hstep as <-. simpl. lia.
Qed.

(** T3 — Reward bumps voting power by exactly [rho] (≥ 0). *)
Lemma reward_voting_monotone :
  forall snap rho sigma sigma',
    do_reward snap rho sigma = Some sigma' ->
    do_voting_power sigma' = do_voting_power sigma + rho.
Proof.
  intros snap rho sigma sigma' Hstep.
  unfold do_reward in Hstep.
  destruct (Z.ltb rho 0); [discriminate|].
  injection Hstep as <-.
  unfold do_voting_power, apply_reward.
  destruct (do_reward_split snap sigma rho) as [[baker_inc edge_inc] stakers_inc]
    eqn:Hsplit.
  simpl. lia.
Qed.

(** Helper: [do_slash_split sigma a_tot] sums to either 0 or [a_tot]
    (depending on the F + X edge cases), and is non-negative when
    [a_tot] is non-negative. *)
Lemma slash_split_sum_nn :
  forall sigma a_tot,
    0 <= a_tot ->
    0 <= fst (do_slash_split sigma a_tot) +
         snd (do_slash_split sigma a_tot).
Proof.
  intros sigma a_tot Hat.
  unfold do_slash_split.
  destruct (Z.eqb (stk_self_stake sigma + allowed_ext sigma) 0); [simpl; lia|].
  destruct (Z.eqb (stk_self_stake sigma) 0); simpl; lia.
Qed.

(** T4 — Apply one pending entry is non-increasing on voting power
    under the standard wf-derived non-negativity hypotheses (frozen
    balances, gross-slash non-negative, [G ≥ 0]). *)
(** Helper: voting power after [apply_slash_amounts] decomposes
    exactly as [voting_power sigma - (a_own + a_ext)]. *)
Lemma apply_slash_amounts_voting :
  forall sigma a_own a_ext,
    do_voting_power (apply_slash_amounts sigma a_own a_ext) =
    do_voting_power sigma - (a_own + a_ext).
Proof.
  intros. unfold apply_slash_amounts, do_voting_power. simpl. lia.
Qed.

Lemma apply_one_pending_voting_nonincr :
  forall sigma m p is_self,
    0 <= stk_self_stake sigma ->
    0 <= stk_staked_frozen sigma ->
    0 <= ((do_eff_pct sigma m p) *
          cmap_get m (stk_initial_frz sigma)) / 10000 ->
    0 <= G ->
    do_voting_power (apply_one_pending sigma (m, (p, is_self))) <=
    do_voting_power sigma.
Proof.
  intros sigma m p is_self HF HSF Hgross HG.
  unfold apply_one_pending. cbn beta iota zeta. cbn [fst snd].
  match goal with
  | [ |- context [do_slash_split sigma ?at_expr] ] =>
      assert (Hat_nn : 0 <= at_expr);
      [ destruct is_self;
        [ apply Z.min_glb; [|lia];
          apply Z.div_pos; [|lia];
          apply Z.mul_nonneg_nonneg; [exact Hgross | lia]
        | apply Z.min_glb; [exact Hgross | lia] ]
      |
        pose proof (slash_split_sum_nn sigma at_expr Hat_nn) as Hsum;
        destruct (do_slash_split sigma at_expr) as [a_own a_ext] eqn:Hsplit;
        simpl in Hsum;
        unfold do_voting_power, apply_slash_amounts;
        cbn [stk_self_stake stk_staked_frozen stk_delegated];
        lia
      ]
  end.
Qed.

(** T5 — Denounce preserves voting power exactly. *)
Lemma denounce_voting_preserves :
  forall cycle m level round mb is_self sigma sigma',
    do_denounce m level round mb is_self cycle sigma = Some sigma' ->
    do_voting_power sigma' = do_voting_power sigma.
Proof.
  intros cycle m level round mb is_self sigma sigma' Hstep.
  unfold do_denounce in Hstep.
  destruct (Z.ltb cycle m); [discriminate|].
  destruct (Z.leb (m + R) cycle); [discriminate|].
  destruct (Z.leb 10000 (cmap_get m (stk_slash_hist sigma))); [discriminate|].
  destruct (stk_deactivated sigma); [discriminate|].
  destruct (stk_forbidden sigma); [discriminate|].
  destruct (already_denounced m level round (mb_kind_of mb)
              (stk_already_denounced sigma)); [discriminate|].
  injection Hstep as <-.
  unfold do_voting_power. simpl. reflexivity.
Qed.

(** Helper: n^2 >= 0 for any integer n *)

Lemma sq_nonneg_Z : forall n : Z, 0 <= n * n.
Proof.
  intros n.
  destruct (Z.le_gt_cases 0 n) as [H|H].
  - apply Z.mul_nonneg_nonneg; exact H.
  - replace (n * n) with ((-n) * (-n)) by ring.
    apply Z.mul_nonneg_nonneg; lia.
Qed.

(** P11: slash percentage in [0, P]
    (Note: double-attestation with n=0 gives 0, so lower bound is 0 not 0<.)
    Finding 7m closure (session 59, 2026-05-06): the [Double_attestation]
    branch now uses [ceil_div] (0.01% precision); the bound argument
    relies on [ceil_div_nonneg] instead of [Z_div_nonneg_nonneg]. *)

Lemma slash_pct_bound : forall mb,
  0 <= p_db -> p_db <= P -> P <= 10000 ->
  0 <= do_slash_pct mb /\ do_slash_pct mb <= P.
Proof.
  intros mb Hpdb HpdbP HPle.
  assert (HP : 0 <= P) by lia.
  unfold do_slash_pct.
  (* F-09 cosmetic-axis closure (2026-05-08): three constructors —
     Double_baking, Double_attestation n, Double_preattestation n.
     The latter two share an identical formula (mirrors proto's
     dispatch in slash_percentage.ml:51), so the [Double_attestation]
     and [Double_preattestation] branches use the same proof. *)
  destruct mb as [| n | n].
  - (* Double_baking *) split; lia.
  - (* Double_attestation n *)
    destruct (Z.eqb T_thrs 0) eqn:Ht.
    + split; lia.
    + apply Z.eqb_neq in Ht.
      assert (HT2_pos : 0 < T_thrs * T_thrs).
      { destruct (Z.lt_total 0 T_thrs) as [HT_pos | [HT_zero | HT_neg]].
        - apply Z.mul_pos_pos; exact HT_pos.
        - lia.
        - replace (T_thrs * T_thrs) with ((-T_thrs) * (-T_thrs)) by ring.
          apply Z.mul_pos_pos; lia. }
      split.
      * apply Z.min_glb. { exact HP. }
        { apply ceil_div_nonneg.
          - apply Z.mul_nonneg_nonneg; [apply sq_nonneg_Z | exact HP].
          - exact HT2_pos. }
      * apply Z.le_min_l.
  - (* Double_preattestation n — identical proof to Double_attestation
       (same formula). *)
    destruct (Z.eqb T_thrs 0) eqn:Ht.
    + split; lia.
    + apply Z.eqb_neq in Ht.
      assert (HT2_pos : 0 < T_thrs * T_thrs).
      { destruct (Z.lt_total 0 T_thrs) as [HT_pos | [HT_zero | HT_neg]].
        - apply Z.mul_pos_pos; exact HT_pos.
        - lia.
        - replace (T_thrs * T_thrs) with ((-T_thrs) * (-T_thrs)) by ring.
          apply Z.mul_pos_pos; lia. }
      split.
      * apply Z.min_glb. { exact HP. }
        { apply ceil_div_nonneg.
          - apply Z.mul_nonneg_nonneg; [apply sq_nonneg_Z | exact HP].
          - exact HT2_pos. }
      * apply Z.le_min_l.
Qed.

(** GP #8 — Adaptive slash monotone in n (StakingSpec.tex,
    prop:slash-monotone).  For [Double_attestation], the slash percent
    is non-decreasing in the rights count [n].  Since the formula is
    quadratic in [n] and the ceil-div / min are monotone, the bound
    follows directly. *)
Lemma slash_pct_monotone_da : forall n1 n2,
  0 <= n1 -> n1 <= n2 -> 0 <= P ->
  do_slash_pct (Double_attestation n1) <= do_slash_pct (Double_attestation n2).
Proof.
  intros n1 n2 Hn1 Hle HP.
  unfold do_slash_pct.
  destruct (Z.eqb T_thrs 0) eqn:Ht; [lia|].
  apply Z.eqb_neq in Ht.
  assert (HT2_pos : 0 < T_thrs * T_thrs).
  { destruct (Z.lt_total 0 T_thrs) as [HT_pos | [HT_zero | HT_neg]].
    - apply Z.mul_pos_pos; exact HT_pos.
    - lia.
    - replace (T_thrs * T_thrs) with ((-T_thrs) * (-T_thrs)) by ring.
      apply Z.mul_pos_pos; lia. }
  assert (Hsq : n1 * n1 <= n2 * n2) by nia.
  assert (Hnum_le : n1 * n1 * P <= n2 * n2 * P).
  { apply Z.mul_le_mono_nonneg_r; [exact HP | exact Hsq]. }
  assert (Hcd_le :
            ceil_div (n1 * n1 * P) (T_thrs * T_thrs) <=
            ceil_div (n2 * n2 * P) (T_thrs * T_thrs)).
  { unfold ceil_div. apply Z.div_le_mono; lia. }
  lia.
Qed.

(** GP #9 — Self-denounce refund (StakingSpec.tex,
    prop:self-denounce-refund).  At T4 Step 3 ([apply_one_pending]),
    a pending entry with [is_self = true] yields a balance deduction
    of [Z.min net bal] where [net = floor(gross * (G+1)/(G+2))],
    [gross = floor(e * initial_frozen(m) / 10000)], and [bal =
    stk_self_stake + stk_staked_frozen].

    Conditioned on [0 < stk_self_stake + allowed_ext] (the
    non-degenerate slash-split case): [do_slash_split] yields
    [a_own + a_ext = a_tot], so the balance deduction equals exactly
    [Z.min net bal].  The degenerate case [F + X = 0] is
    out-of-scope: the slash-split returns [(0, 0)] and the balance is
    unchanged.  The [1/(G+2)] refund models the reward proto credits
    to a self-denouncing baker. *)
Lemma self_denounce_refund : forall sigma m p,
  0 < stk_self_stake sigma + allowed_ext sigma ->
  let e         := do_eff_pct sigma m p in
  let bm        := cmap_get m (stk_initial_frz sigma) in
  let gross     := (e * bm) / 10000 in
  let net_self  := (gross * (G + 1)) / (G + 2) in
  let bal       := stk_self_stake sigma + stk_staked_frozen sigma in
  let s'        := apply_one_pending sigma (m, (p, true)) in
  stk_self_stake s' + stk_staked_frozen s' = bal - Z.min net_self bal.
Proof.
  intros sigma m p Hfx.
  cbn zeta.
  unfold apply_one_pending. cbn iota beta.
  unfold do_slash_split.
  destruct (Z.eqb (stk_self_stake sigma + allowed_ext sigma) 0) eqn:HFX0.
  - apply Z.eqb_eq in HFX0. lia.
  - destruct (Z.eqb (stk_self_stake sigma) 0); cbn; lia.
Qed.

(** GP #6 — Slashing window invariant (StakingSpec.tex,
    prop:slash-window).  Every pending entry [(m, _) ∈ stk_pending]
    satisfies [cycle - R < m ≤ cycle].  The upper bound is the
    existing wf clause C9 ([fst mp <= cycle]); the lower bound holds
    after tick-cycle (T4 Step 3 drains entries with [m < cycle]) and
    by the T5 insertion guard [m + R > cycle].  At the level of
    individual entries, the citable invariant is the [≤ cycle] half;
    the [cycle - R <] half is established as a separate clause on
    well-formed insertions.  This corollary lifts the upper bound as
    a named property. *)
Lemma slashing_window_upper : forall cycle sigma,
  wf_state cycle sigma ->
  Forall (fun mp => fst mp <= cycle) (stk_pending sigma).
Proof.
  intros cycle sigma Hwf.
  destruct Hwf as [_ [_ [_ [_ [_ [_ [_ [HC9 _]]]]]]]].
  exact HC9.
Qed.

(** [change_delegate_wf] — forward-compat API alias for
    [do_change_delegate_wf] (same statement, same proof).  Retained
    for callers that reference the shorter name; NOT a distinct
    property in the P-series. *)

Lemma change_delegate_wf : forall cycle caller sigma sigma',
  wf_state cycle sigma ->
  0 <= cycle ->
  do_change_delegate caller cycle sigma = Some sigma' ->
  wf_state cycle sigma'.
Proof. exact do_change_delegate_wf. Qed.

End ConsensusStaking.
