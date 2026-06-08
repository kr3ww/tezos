(** SwrrSpec — Layer-1 abstract relational specification for SWRR.

    Source of truth: ../SWRRSpec.tex (v0.1, LOCKED 2026-05-14).
    This file implements the LaTeX specification as a Rocq mathematical
    model.  Theorem signatures mirror the LaTeX statements bit-for-bit;
    proofs ship as [Admitted] at end of Phase 5 and are discharged in
    Phase 6+.

    =======================================================================
    RESULT STRUCTURE (two-layer reframe, cont. 102, 2026-06-08).

    The headline guarantees are organised in two layers, mirroring the
    cont. 102 LaTeX reframe (§ Properties math layer + rem:discrepancy):

    LAYER 1 — FAIRNESS (the PRIMARY guarantee; UNCONDITIONAL, AXIOM-FREE).
      Exact proportional selection over one orbit period.  No Hypothesis,
      no precondition beyond well-formedness + clean entry.
        - orbit_periodic_at_reduced_period   (§ 4.w) : credits return to 0
            after R = S0/gcd ticks.
        - selected_count_exact_over_period   (§ 4.w) : each delegate is
            selected EXACTLY s_i/gcd times over the period (deviation 0).
      These ARE the fairness theorems.  Fairness := exact-period
      proportionality, stated and proven without any open premise.

    LAYER 2 — SMOOTHING / CREDIT BOUNDS (secondary; how far credit drifts
      WITHIN a period).  Both bounds are UNCONDITIONAL and AXIOM-FREE — the
      honest ceilings:
            - credit_lower_bound                : -S0 < c
            - credit_upper_bound_unconditional  : c <= (D-1)*S0
              (the no-divergence backstop; conservation + lower bound)
      These assemble into [credit_bound] (axiom-free), which feeds the
      smoothing form of P1 ([P1_proportionality], |dev| <= D*S0).

    F-02 IS RESOLVED-NEGATIVE (cont. 104).  The conditional [c < 2*S0] upper
    bound — and the ENTIRE framework built to close it (the
    [at_most_one_near2S0] Definition + its non-reachable Section Hypothesis,
    [credit_upper_step], [credit_upper_bound], the D<=5 discharge, the P-API
    [credit_upper_bound_via_transition]/[_via_abstract_P]/[_via_competitive]/
    [_phantom_exists]/[_via_phantom], the [bounded_gap] and [max_credit] and
    [optimal_le_S0]/EDF blocks, and the [tick_mtf] instance in SwrrMtf §E) —
    was DELETED OUTRIGHT.  [c < 2*S0] is FALSE under [max_stake_third_bound]
    alone: a clean-entry CE on the real [tick] AND proto [tick_mtf] reaches
    c = 2.045*S0 (notes/witness6b.v; ladder notes/skew_check.v +
    notes/ladder.v).  [2*S0] is NOT a ceiling; the true unconditional drift
    tracks the harmonic H(D) (Adler SPAA 2003, H(D) > 2 for D >= 4), which is
    the OPTIONAL future tightening (C2) of the kept [(D-1)*S0] backstop.

    See findings/DIVERGENCE_FINDINGS.md §F-02 + notes/F02_SYNTHESIS.md for the
    bilan, CE, and the full record of the (deleted) closure attempts.
    ======================================================================= *)

From Stdlib Require Import ZArith List Bool Lia Permutation.
From Stdlib Require Import Wf_nat.
Import ListNotations.
Open Scope Z_scope.

Section SWRRSpec.

(* =========================================================================
   § 2 Notation (mirrors §sec:notation in SWRRSpec.tex)
   ========================================================================= *)

(* § 2.1 Delegate state.

   In LaTeX:  D = {i : delegate}; s_i ∈ Z_{≥0}; c_i ∈ Z;
              S = Σ_{i ∈ D} s_i,  required S > 0. *)

Definition delegate := nat.

Record delegate_state := mkDelegateState {
  d_id : delegate;
  d_stake : Z;     (* ≥ 0 by [wf_state] *)
  d_credit : Z;    (* ∈ Z; may be negative *)
}.

Definition state := list delegate_state.

Definition total_stake (st : state) : Z :=
  fold_left (fun acc d => acc + d_stake d) st 0.

(* Well-formedness: all stakes ≥ 0, ids unique, S > 0.  Mirrors the LaTeX
   §2.1 boundary conditions. *)
Definition wf_state (st : state) : Prop :=
  Forall (fun d => 0 <= d_stake d) st
  /\ NoDup (map d_id st)
  /\ total_stake st > 0.

(* Mainnet-realism precondition: no single delegate's stake exceeds S0/3.

   Justification (operational): Tenderbake's Byzantine safety bound is
   [< 1/3]: any delegate accumulating ≥ S0/3 stake already violates the
   protocol's BFT assumption.  Hence [3 · s ≤ S0] is the natural "plausible"
   precondition aligned with Tenderbake's invariant.

   Justification (empirical, originally for the stricter [4 · s ≤ S0]):
   a 2026-05-20 sweep (S0 ∈ [51, 80], D ∈ [4, 13], 5 tie-break orders,
   ~3.5M total runs) found adversarial CEs to the (now retired) per-tick
   [at_most_one_A2_preservation] invariant under [no_duplicate_stakes]
   alone (229 CEs total across 5 orders, e.g. S0=54 stakes=[1;3;5;18;27]
   n=29).  The filter [4 · max ≤ S0] eliminated all CEs (71692 × 5 =
   358K runs, 0 CEs); the looser filter [3 · max ≤ S0] is the
   production-aligned form, retained here as the strongest reachable-
   states precondition consistent with Tenderbake's BFT bound.

   Mainnet top baker is ~10% of S0, well within S0/3.  See
   experiments/a2_sweep/nodup_sweep_extended.ml for the screening
   harness.  Historical note: the per-tick decomposition that motivated
   the original filter (Sub-Lemma 1-8, [at_most_one_A2_preservation],
   the four origin-pair case-A combinatorial facts) was retired
   2026-05-24 cont. 41 in favor of the DeltaInv chain; see
   DIVERGENCE_FINDINGS.md §F-02 History for the lineage. *)
Definition max_stake_third_bound (st : state) : Prop :=
  Forall (fun d => 3 * d_stake d <= total_stake st) st.

(* [stake_multiplicity_bound] (retired 2026-05-27): the multiplicity
   generalisation existed only to push the *tight* [c < S0] credit
   boundary.  Under the relaxed [c < 2·S0] bound (DIVERGENCE_FINDINGS.md
   §F-02) the plain [max_stake_third_bound] suffices, so the definition
   was excised together with the bracket machinery and the
   [no_duplicate_stakes]/F-01 layer.

   CORRECTION (cont. 100, 2026-06-04): the claim above that
   [max_stake_third_bound] suffices for [c < 2·S0] is FALSE.  The
   multi-cluster ladder [(1,10,100,1000,10000,100000) x5] (D=30,
   3*s_max = 300000 <= S0 = 555555) reaches c = 2.045*S0 from a CLEAN entry
   on the real [tick] AND proto [tick_mtf], with two delegates at
   c+s >= 2*S0 — so [c < 2*S0] and the empirical gate=0 do NOT hold under the
   per-delegate cap alone.  The retired multiplicity bound WAS load-bearing
   for this property.  RESOLUTION (cont. 104): F-02 is RESOLVED-NEGATIVE and
   the whole [c < 2*S0] framework was DELETED; the kept axiom-free results
   (lower bound [-S0 < c], periodicity, the (D-1)*S0 backstop, P1/P2/P4) are
   unaffected.  Witness: notes/witness6b.v (delegate id 29,
   stake 100000, credit 1136440); ladder notes/skew_check.v + notes/ladder.v;
   STATUS.md Trust root. *)

(* § 2.2 Cycle geometry.

   In LaTeX (post-rename): B = blocks-per-cycle (10800 on mainnet);
              shift offset = 3 (Remark 3.1).

   NOTE (LaTeX <-> Rocq notation).  Both sides now agree: B = blocks-per-cycle,
   and R is reserved for the ORBIT PERIOD S/gcd_i(s_i) (LaTeX Notation
   "Orbit period", Theorem P5).  This Rocq Section variable [B] is the LaTeX
   [B] (blocks-per-cycle); the LaTeX [R] (orbit period) is the derived Rocq
   function [reduced_period] (see [orbit_periodic_at_reduced_period] below) —
   it must be a function of the state, not a Section constant, since it
   depends on the stakes.

   [B] is a section variable so the spec generalises across networks; the
   conformance harness pins it to [Constants_storage.blocks_per_cycle]. *)

Variable B : Z.
Hypothesis B_pos : B > 0.

Definition shift_offset : Z := 3.

(* § 2.4 Delegate order ≺_𝒟.

   In LaTeX:  ≺_𝒟 is a fixed total order on D, independent of cycle and
              credit.  Concrete realisation is harness-provided per
              METHODOLOGY.md §"Tie-break discipline".

   Modelled as an abstract decidable strict order over delegates. *)

Variable order : delegate -> delegate -> bool.

Hypothesis order_total :
  forall d1 d2, d1 <> d2 -> order d1 d2 = true \/ order d2 d1 = true.
Hypothesis order_antisym :
  forall d1 d2, order d1 d2 = true -> order d2 d1 = true -> d1 = d2.
Hypothesis order_irrefl : forall d, order d d = false.
Hypothesis order_trans :
  forall a b c, order a b = true -> order b c = true -> order a c = true.

(* =========================================================================
   Helpers used in both §3 semantics and §4 properties
   ========================================================================= *)

Definition lookup_stake (st : state) (i : delegate) : Z :=
  match find (fun d => Nat.eqb (d_id d) i) st with
  | Some d => d_stake d
  | None => 0
  end.

Definition lookup_credit (st : state) (i : delegate) : Z :=
  match find (fun d => Nat.eqb (d_id d) i) st with
  | Some d => d_credit d
  | None => 0
  end.

(* =========================================================================
   § 3 Operational semantics (mirrors §sec:semantics in SWRRSpec.tex)
   ========================================================================= *)

(* § 3.1 Per-cycle precomputation. *)

(* Def 3.1 — credit-increment phase: c_i^+ = c_i + s_i. *)
Definition credit_increment (st : state) : state :=
  map (fun d =>
        mkDelegateState (d_id d) (d_stake d) (d_credit d + d_stake d))
      st.

(* Def 3.2 — Tie-breaking: ≺_𝒟-minimum among credit-maximisers.

   Implementation: a single left fold over the state, maintaining a
   running "best" delegate.  A new delegate replaces the running best
   either by strictly greater credit, or by equal credit AND ≺_𝒟-priority.

   This is equivalent to the (find_max → filter-by-max → ≺_𝒟-min) chain
   but is easier to reason about — no separate "the max is achieved"
   sub-lemma is needed. *)
Definition pick_winner (st : state) : option delegate :=
  match st with
  | [] => None
  | d :: rest =>
      Some (d_id (fold_left
        (fun cur d' =>
          if Z.gtb (d_credit d') (d_credit cur) then d'
          else if andb (Z.eqb (d_credit d') (d_credit cur))
                       (order (d_id d') (d_id cur)) then d'
          else cur)
        rest d))
  end.

(* Def 3.1 (full) — SWRR tick: increment, select, deduct.

   Returns [None] only on the empty-state edge case ([wf_state] excludes it). *)

Definition tick (st : state) : option (delegate * state) :=
  let st' := credit_increment st in
  match pick_winner st' with
  | None => None
  | Some winner =>
      let s_total := total_stake st' in
      let st'' :=
        map (fun d =>
              if Nat.eqb (d_id d) winner then
                mkDelegateState (d_id d) (d_stake d) (d_credit d - s_total)
              else d)
            st' in
      Some (winner, st'')
  end.

(* Def 3.3 — Round-0 precomputation: iterate [tick] B times.

   The auxiliary recursion uses [nat] for fuel.  If [tick] ever returns
   [None] (impossible under [wf_state]), the accumulator is returned as-is. *)

Fixpoint precompute_aux (n : nat) (st : state) (acc : list delegate)
    : list delegate * state :=
  match n with
  | O => (rev acc, st)
  | S k =>
      match tick st with
      | None => (rev acc, st)
      | Some (winner, st') => precompute_aux k st' (winner :: acc)
      end
  end.

Definition precompute_cycle (st : state) : list delegate * state :=
  precompute_aux (Z.to_nat B) st [].

(* The "Selected" function of LaTeX §2.3 is the first projection. *)
Definition selected_of (st : state) : list delegate :=
  fst (precompute_cycle st).

(* The persisted final credit vector for the next cycle. *)
Definition final_credits_of (st : state) : state :=
  snd (precompute_cycle st).

(* § 3.2 — Deeper-round derivation (Def 3.4).

   In LaTeX:  baker(ℓ, r) = Selected((ℓ + 3·r) mod B). *)

Definition baker_at (selected : list delegate) (level round_ : Z)
    : option delegate :=
  let idx := Z.modulo (level + shift_offset * round_) B in
  nth_error selected (Z.to_nat idx).

(* § 3.3 — Cross-cycle state (Def 3.5 — Cycle transition).

   In LaTeX:  c_i^{[m+1, init]} = c_i^{[m, final]}  if i ∈ D^[m] ∩ D^[m+1]
                               = 0                  if i ∈ D^[m+1] \ D^[m]
              delegates in D^[m] \ D^[m+1] are dropped (credits discarded).

   This implementation rebuilds the next-cycle state from a list of
   incoming-cycle delegate ids and a stakes-map. *)

Definition cycle_transition
    (s_final : state)
    (delegates_next : list delegate)
    (stakes_next : list (delegate * Z))
    : state :=
  map (fun i =>
        let new_stake :=
          match find (fun p => Nat.eqb (fst p) i) stakes_next with
          | Some (_, st_i) => st_i
          | None => 0
          end in
        let prior_credit :=
          match find (fun d => Nat.eqb (d_id d) i) s_final with
          | Some d => d_credit d
          | None => 0
          end in
        mkDelegateState i new_stake prior_credit)
      delegates_next.

(* Def 3.6 — Deactivation reset.

   In LaTeX:  c_i ← 0 for every deactivated i at the end of cycle m. *)

Definition deactivation_reset
    (st : state) (deactivated : list delegate) : state :=
  map (fun d =>
        if existsb (fun i => Nat.eqb i (d_id d)) deactivated then
          mkDelegateState (d_id d) (d_stake d) 0
        else d)
      st.

(* § 3.4 — Invariant (Lemma 3.1, Credit bound).

   In LaTeX:  at every tick within a cycle, c_i ∈ (-S, (D-1)·S] for
              every i, provided the inherited credits satisfy the bound.

   *Bound shape (cont. 104 rewrite — DIVERGENCE_FINDINGS.md §F-02).*
   Both sides are now PROVEN UNCONDITIONALLY (no Section [Hypothesis]):
   the lower [-S < c] is [credit_lower_bound] and the upper
   [c ≤ (D-1)·S] is [credit_upper_bound_unconditional] (conservation +
   the lower bound; the no-divergence backstop).  The earlier conditional
   [c < 2·S] upper was DELETED (cont. 104): it rested on the
   [at_most_one_near2S0] Hypothesis, which is FALSE under
   [max_stake_third_bound] alone — a clean-entry CE on the real [tick] and
   proto [tick_mtf] reaches c = 2.045·S (notes/witness6b.v); [2·S] is not
   a ceiling, the true unconditional drift tracks the harmonic H(D).

   *Important distinction*: the LaTeX statement is a REACHABILITY claim
   ("at every tick within a cycle, GIVEN the inherited credits"), not a
   single-tick local invariant.  The single-tick preservation
     [credit_bound_inv st → tick st = Some (w, st') → credit_bound_inv st']
   is established via the reachability framing on [is_valid_cycle_entry]
   (here, directly through the two unconditional bounds), not local
   induction. *)

Definition credit_bound_inv (st : state) : Prop :=
  let s_total := total_stake st in
  Forall
    (fun d =>
       -s_total < d_credit d
       /\ d_credit d <= (Z.of_nat (length st) - 1) * s_total) st.

(* [reachable_in_cycle st_entry st] iff [st] can be obtained from
   [st_entry] by zero or more applications of [tick].  Captures
   "states reachable within a single cycle starting from [st_entry]". *)
Inductive reachable_in_cycle (st_entry : state) : state -> Prop :=
  | reach_self : reachable_in_cycle st_entry st_entry
  | reach_tick : forall st w st',
      reachable_in_cycle st_entry st ->
      tick st = Some (w, st') ->
      reachable_in_cycle st_entry st'.

(* Lemma 3.1 (Credit bound): see [is_valid_cycle_entry] and the
   [credit_bound] lemma declared further down in this section.  As of
   the 2026-05-27 rewrite (DIVERGENCE_FINDINGS.md §F-02) [credit_bound]
   assembles a PROVEN lower bound ([credit_lower_bound]) with a single
   upper [Hypothesis] ([credit_upper_bound], c < 2·S0); the earlier
   strict [c < S0] bound was false for the abstract order. *)

(* =========================================================================
   § 4 Properties (mirrors §sec:properties in SWRRSpec.tex)
   ========================================================================= *)

(* Helper: |{ ℓ ∈ {0,…,B-1} : Selected(ℓ) = i }|, i.e. LaTeX's Selected_i. *)
Definition count_selected (selected : list delegate) (i : delegate) : Z :=
  Z.of_nat (count_occ Nat.eq_dec selected i).

(* Theorem 4.1 — P1: Proportionality.  Moved to end of file (after
   [credit_bound]) since its proof invokes [credit_bound] +
   [nemkovych_structural_relation]. *)

(* Theorem 4.2 — P2: Determinism.

   LaTeX:  Selected is a pure function of (s, c, ≺_𝒟); two invocations on
           identical inputs produce identical sequences.

   Rocq form: this property is structural — [precompute_cycle] is a pure
   function of its arguments and the section variables (B, order).  We state
   it as the standard "same input ⇒ same output" extensional equality on
   the underlying state representation (no allowed shuffle: §2.4's ≺_𝒟 is
   abstract but FIXED for both invocations). *)
Theorem P2_determinism :
  forall st1 st2,
  wf_state st1 ->
  wf_state st2 ->
  st1 = st2 ->
  selected_of st1 = selected_of st2.
Proof.
  intros st1 st2 _ _ Heq. subst. reflexivity.
Qed.

(* Theorem 4.3 — P3: Temporal dispersion.  Moved to end of file (after
   [credit_bound]) since its proof invokes [credit_bound] + sum-zero +
   winner-argmax structural reasoning. *)

(* -------------------------------------------------------------------------
   Auxiliary lemmas for P4 conservation.

   Proof outline:
     (a) length (selected_of st) = Z.to_nat B           (length_selected_of)
     (b) every element of selected_of st is in (map d_id st)
                                                        (precompute_winners_in_ids)
     (c) summing count_occ over a NoDup list of ids that contains every
         occurrence in a smaller list gives the smaller list's length
                                                        (fold_count_eq_length)
     (d) combine (a), (b), (c) and bridge Z.of_nat through Z.to_nat with B > 0.

   The chain depends on showing [tick] always succeeds under [wf_state]
   and preserves [wf_state] (so the induction in [precompute_aux_length]
   carries through).
   ------------------------------------------------------------------------- *)

(* total_stake on the empty state is zero. *)
Lemma total_stake_nil : total_stake [] = 0.
Proof. reflexivity. Qed.

(* wf_state implies the state is non-empty (otherwise total_stake = 0 violates the > 0 clause). *)
Lemma wf_state_nonempty : forall st, wf_state st -> st <> [].
Proof.
  intros st [_ [_ Htot]] Heq. subst. rewrite total_stake_nil in Htot. lia.
Qed.

(* credit_increment preserves shape (ids, total_stake). *)
Lemma credit_increment_d_ids : forall st,
  map d_id (credit_increment st) = map d_id st.
Proof.
  intros st. unfold credit_increment. rewrite map_map.
  apply map_ext. intros d. reflexivity.
Qed.

Lemma credit_increment_total_stake : forall st,
  total_stake (credit_increment st) = total_stake st.
Proof.
  intros st. unfold total_stake, credit_increment.
  assert (Haux : forall l z,
    fold_left (fun acc d => acc + d_stake d)
              (map (fun d => mkDelegateState (d_id d) (d_stake d)
                              (d_credit d + d_stake d)) l) z
    = fold_left (fun acc d => acc + d_stake d) l z).
  { induction l as [|d rest IH]; intros z; cbn; [reflexivity | apply IH]. }
  apply Haux.
Qed.

(* tick — both the "in" credit_increment and "out" map preserve shape, ids
   and stakes; only [d_credit] of the winner changes. *)
Lemma tick_preserves_d_ids : forall st w st',
  tick st = Some (w, st') -> map d_id st' = map d_id st.
Proof.
  intros st w st' Htick.
  unfold tick in Htick.
  destruct (pick_winner (credit_increment st)) as [winner|] eqn:Hpw;
    [|discriminate].
  injection Htick as <- <-.
  rewrite map_map.
  rewrite <- (credit_increment_d_ids st).
  apply map_ext. intros d.
  destruct (Nat.eqb (d_id d) winner); reflexivity.
Qed.

Lemma tick_preserves_d_stakes : forall st w st',
  tick st = Some (w, st') -> map d_stake st' = map d_stake st.
Proof.
  intros st w st' Htick.
  unfold tick in Htick.
  destruct (pick_winner (credit_increment st)) as [winner|] eqn:Hpw;
    [|discriminate].
  injection Htick as <- <-.
  rewrite map_map.
  (* credit_increment preserves d_stake — inline rewrite. *)
  unfold credit_increment.
  rewrite map_map.
  apply map_ext. intros d. cbn.
  destruct (Nat.eqb (d_id d) winner); reflexivity.
Qed.

Lemma tick_preserves_total_stake : forall st w st',
  tick st = Some (w, st') -> total_stake st' = total_stake st.
Proof.
  intros st w st' Htick.
  unfold tick in Htick.
  destruct (pick_winner (credit_increment st)) as [winner|] eqn:Hpw;
    [|discriminate].
  injection Htick as <- <-.
  rewrite <- (credit_increment_total_stake st).
  unfold total_stake.
  assert (Haux : forall l z,
    fold_left (fun acc d => acc + d_stake d)
              (map (fun d => if Nat.eqb (d_id d) winner
                             then mkDelegateState (d_id d) (d_stake d)
                                    (d_credit d - total_stake (credit_increment st))
                             else d) l) z
    = fold_left (fun acc d => acc + d_stake d) l z).
  { induction l as [|d rest IH]; intros z; cbn; [reflexivity|].
    destruct (Nat.eqb (d_id d) winner); cbn; apply IH. }
  apply Haux.
Qed.


Lemma tick_preserves_stakes_nonneg : forall st w st',
  Forall (fun d => 0 <= d_stake d) st ->
  tick st = Some (w, st') ->
  Forall (fun d => 0 <= d_stake d) st'.
Proof.
  intros st w st' Hpos Htick.
  unfold tick in Htick.
  destruct (pick_winner (credit_increment st)) as [winner|] eqn:Hpw;
    [|discriminate].
  injection Htick as <- <-.
  apply Forall_map.
  unfold credit_increment.
  rewrite Forall_map.
  eapply Forall_impl; [|exact Hpos].
  intros d Hd. simpl.
  destruct (Nat.eqb (d_id d) winner); simpl; exact Hd.
Qed.

Lemma tick_preserves_wf : forall st w st',
  wf_state st -> tick st = Some (w, st') -> wf_state st'.
Proof.
  intros st w st' [Hpos [Hnd Htot]] Htick.
  split; [|split].
  - eapply tick_preserves_stakes_nonneg; eauto.
  - rewrite (tick_preserves_d_ids _ _ _ Htick). exact Hnd.
  - rewrite (tick_preserves_total_stake _ _ _ Htick). exact Htot.
Qed.

(* tick returns Some on any non-empty state. *)

Lemma pick_winner_some_on_nonempty : forall st,
  st <> [] -> exists w, pick_winner st = Some w.
Proof.
  intros [|d rest] Hne; [contradiction|].
  eexists. reflexivity.
Qed.

(* The fold's running [cur] is always an element of the original list,
   formulated as: the result of [fold_left] over a list with seed [d]
   is either [d] or some element of the list. *)
Lemma pick_winner_fold_in :
  forall (rest : list delegate_state) (d : delegate_state),
  In (fold_left
        (fun cur d' =>
          if Z.gtb (d_credit d') (d_credit cur) then d'
          else if andb (Z.eqb (d_credit d') (d_credit cur))
                       (order (d_id d') (d_id cur)) then d'
          else cur)
        rest d) (d :: rest).
Proof.
  induction rest as [|d' rest IH]; intros d; cbn.
  - left; reflexivity.
  - destruct (Z.gtb (d_credit d') (d_credit d));
    [|destruct (andb (Z.eqb (d_credit d') (d_credit d))
                     (order (d_id d') (d_id d)))];
    (* In both "swap to d'" branches the new seed is d'. *)
    [ (* swap to d' *)
      pose proof (IH d') as Hin; cbn in Hin;
      destruct Hin as [<-|Hin]; [right; left; reflexivity | right; right; exact Hin]
    | (* swap to d' *)
      pose proof (IH d') as Hin; cbn in Hin;
      destruct Hin as [<-|Hin]; [right; left; reflexivity | right; right; exact Hin]
    | (* keep d *)
      pose proof (IH d) as Hin; cbn in Hin;
      destruct Hin as [<-|Hin]; [left; reflexivity | right; right; exact Hin]].
Qed.

(* Therefore the [d_id] returned by [pick_winner] belongs to [map d_id st]. *)
Lemma pick_winner_in_ids :
  forall st w, pick_winner st = Some w -> In w (map d_id st).
Proof.
  intros [|d rest] w Hpw; [discriminate|].
  cbn in Hpw. injection Hpw as <-.
  apply in_map. apply pick_winner_fold_in.
Qed.

Lemma tick_some_on_nonempty : forall st,
  st <> [] -> exists w st', tick st = Some (w, st').
Proof.
  intros st Hne. unfold tick.
  assert (Hci : credit_increment st <> []).
  { intros Hempty. unfold credit_increment in Hempty.
    apply map_eq_nil in Hempty. contradiction. }
  destruct (pick_winner_some_on_nonempty _ Hci) as [w Hw].
  rewrite Hw. eauto.
Qed.

Lemma tick_some_on_wf : forall st,
  wf_state st -> exists w st', tick st = Some (w, st').
Proof.
  intros st Hwf. apply tick_some_on_nonempty.
  apply wf_state_nonempty. exact Hwf.
Qed.

(* precompute_aux length: with [wf_state], runs [n] full iterations. *)
Lemma precompute_aux_length :
  forall n st acc,
  wf_state st ->
  length (fst (precompute_aux n st acc)) = (n + length acc)%nat.
Proof.
  induction n as [|n IH]; intros st acc Hwf; cbn.
  - apply length_rev.
  - destruct (tick st) as [[w st']|] eqn:Htick.
    + assert (Hwf' : wf_state st') by (eapply tick_preserves_wf; eauto).
      rewrite (IH st' (w :: acc) Hwf'). cbn. lia.
    + exfalso. destruct (tick_some_on_wf _ Hwf) as [w' [st'' Hsome]].
      rewrite Htick in Hsome. discriminate.
Qed.

Lemma length_selected_of :
  forall st,
  wf_state st ->
  Z.of_nat (length (selected_of st)) = B.
Proof.
  intros st Hwf. unfold selected_of, precompute_cycle.
  rewrite (precompute_aux_length _ st [] Hwf). simpl Nat.add.
  rewrite Nat.add_0_r. rewrite Z2Nat.id; [reflexivity | lia].
Qed.

(* Winners produced by [precompute_aux] are drawn from the d_ids of [st]. *)

Lemma tick_winner_in_ids : forall st w st',
  tick st = Some (w, st') -> In w (map d_id st).
Proof.
  intros st w st' Htick.
  unfold tick in Htick.
  destruct (pick_winner (credit_increment st)) as [winner|] eqn:Hpw;
    [|discriminate].
  injection Htick as <- _.
  apply pick_winner_in_ids in Hpw.
  rewrite credit_increment_d_ids in Hpw. exact Hpw.
Qed.

Lemma precompute_aux_winners_in_ids :
  forall n st acc,
  wf_state st ->
  (forall w, In w acc -> In w (map d_id st)) ->
  forall w, In w (fst (precompute_aux n st acc)) -> In w (map d_id st).
Proof.
  induction n as [|n IH]; intros st acc Hwf Hacc w Hin; cbn in Hin.
  - apply Hacc. apply (proj2 (in_rev _ _)). exact Hin.
  - destruct (tick st) as [[w0 st']|] eqn:Htick.
    + assert (Hw0_in : In w0 (map d_id st))
        by (eapply tick_winner_in_ids; eauto).
      assert (Hids : map d_id st' = map d_id st)
        by (apply tick_preserves_d_ids in Htick; exact Htick).
      assert (Hwf' : wf_state st') by (eapply tick_preserves_wf; eauto).
      rewrite <- Hids.
      apply IH with (st := st') (acc := w0 :: acc); auto.
      intros w' Hw'. simpl in Hw'. destruct Hw' as [<-|Hw'].
      * rewrite Hids; exact Hw0_in.
      * rewrite Hids. apply Hacc; exact Hw'.
    + apply Hacc. apply (proj2 (in_rev _ _)). exact Hin.
Qed.

Lemma selected_of_winners_in_ids :
  forall st,
  wf_state st ->
  forall w, In w (selected_of st) -> In w (map d_id st).
Proof.
  intros st Hwf w Hin.
  unfold selected_of, precompute_cycle in Hin.
  eapply precompute_aux_winners_in_ids; [exact Hwf | | exact Hin].
  intros w' Hw'. inversion Hw'.
Qed.

(* Auxiliary 1 — pull a constant out of the fold's seed. *)
Lemma fold_count_seed_const :
  forall (sel : list delegate) (l : list delegate) (z c : Z),
  fold_left (fun acc i => acc + Z.of_nat (count_occ Nat.eq_dec sel i)) l (z + c)
  = fold_left (fun acc i => acc + Z.of_nat (count_occ Nat.eq_dec sel i)) l z + c.
Proof.
  intros sel l. revert sel.
  induction l as [|y rest IH]; intros sel z c; cbn; [reflexivity|].
  replace (z + c + Z.of_nat (count_occ Nat.eq_dec sel y))
    with ((z + Z.of_nat (count_occ Nat.eq_dec sel y)) + c) by lia.
  apply IH.
Qed.

(* Auxiliary 2 — if [x] is absent from the index list, counting [(x :: sel)]
   and counting [sel] give the same fold result. *)
Lemma fold_count_skip_x :
  forall (sel : list delegate) (l : list delegate) (x : delegate) (z : Z),
  ~ In x l ->
  fold_left (fun acc i => acc + Z.of_nat (count_occ Nat.eq_dec (x :: sel) i)) l z
  = fold_left (fun acc i => acc + Z.of_nat (count_occ Nat.eq_dec sel i)) l z.
Proof.
  intros sel l x. revert sel.
  induction l as [|y rest IH]; intros sel z Hnotin; cbn; [reflexivity|].
  assert (Hxy : x <> y) by (intros ->; apply Hnotin; left; reflexivity).
  destruct (Nat.eq_dec x y) as [Heq|_]; [contradiction|].
  apply IH. intros Hin; apply Hnotin; right; exact Hin.
Qed.

(* Auxiliary 3 — when [ids] contains exactly one [x] (witnessed by the split
   [l1 ++ x :: l2] with [x ∉ l1 ∪ l2]), the fold of [count_occ (x :: rest)]
   over [ids] exceeds the fold of [count_occ rest] over [ids] by exactly 1. *)
Lemma fold_count_cons_split :
  forall (rest : list delegate) (l1 l2 : list delegate) (x : delegate) (z : Z),
  ~ In x l1 -> ~ In x l2 ->
  fold_left (fun acc i => acc + Z.of_nat (count_occ Nat.eq_dec (x :: rest) i))
            (l1 ++ x :: l2) z
  = fold_left (fun acc i => acc + Z.of_nat (count_occ Nat.eq_dec rest i))
              (l1 ++ x :: l2) z + 1.
Proof.
  intros rest l1. revert rest.
  induction l1 as [|y l1' IH]; intros rest l2 x z Hxl1 Hxl2.
  - (* l1 = [] : the split list is [x :: l2]; the +1 comes from F z x. *)
    cbn [app fold_left].
    replace (count_occ Nat.eq_dec (x :: rest) x)
      with (S (count_occ Nat.eq_dec rest x))
      by (cbn [count_occ];
          destruct (Nat.eq_dec x x) as [_|H]; [reflexivity|contradiction]).
    rewrite Nat2Z.inj_succ.
    rewrite (fold_count_skip_x rest l2 x _ Hxl2).
    replace (Z.succ (Z.of_nat (count_occ Nat.eq_dec rest x)))
      with (Z.of_nat (count_occ Nat.eq_dec rest x) + 1) by lia.
    rewrite Z.add_assoc.
    rewrite fold_count_seed_const.
    reflexivity.
  - (* l1 = y :: l1' : y ≠ x by Hxl1; the y-step is identical on both sides. *)
    cbn [app fold_left].
    assert (Hyx : x <> y) by (intros ->; apply Hxl1; left; reflexivity).
    replace (count_occ Nat.eq_dec (x :: rest) y)
      with (count_occ Nat.eq_dec rest y)
      by (cbn [count_occ];
          destruct (Nat.eq_dec x y) as [H|_]; [contradiction|reflexivity]).
    apply IH.
    + intros Hin; apply Hxl1; right; exact Hin.
    + exact Hxl2.
Qed.

(* Counting lemma: summing [count_occ sel i] (lifted to [Z]) over a [NoDup]
   list [ids] that contains every element of [sel] yields [length sel].

   Proof by induction on [sel].  The inductive step splits [ids] around [x]
   via [in_split], applies [fold_count_cons_split] to extract the +1 from
   the unique [x]-match, then applies the IH on the same [ids] (since
   [rest ⊆ x :: rest ⊆ ids]). *)
Lemma fold_count_eq_length :
  forall (sel : list delegate) (ids : list delegate),
  NoDup ids ->
  (forall i, In i sel -> In i ids) ->
  fold_left (fun acc i => acc + Z.of_nat (count_occ Nat.eq_dec sel i)) ids 0
  = Z.of_nat (length sel).
Proof.
  induction sel as [|x rest IH]; intros ids Hnd Hsub.
  - (* sel = [] : the fold's body is [acc + 0]; the seed [0] propagates. *)
    cbn [length Z.of_nat].
    clear Hnd Hsub.
    induction ids as [|y l' IH']; cbn; [reflexivity|].
    apply IH'.
  - (* sel = x :: rest *)
    assert (Hx_in : In x ids) by (apply Hsub; left; reflexivity).
    destruct (in_split _ _ Hx_in) as [l1 [l2 Heq]].
    subst ids.
    pose proof (NoDup_remove _ _ _ Hnd) as [_ Hxnot].
    assert (Hxl1 : ~ In x l1)
      by (intros H; apply Hxnot; apply in_or_app; left; exact H).
    assert (Hxl2 : ~ In x l2)
      by (intros H; apply Hxnot; apply in_or_app; right; exact H).
    rewrite (fold_count_cons_split rest l1 l2 x 0 Hxl1 Hxl2).
    rewrite (IH (l1 ++ x :: l2) Hnd).
    + cbn [length]. lia.
    + intros i Hi. apply Hsub. right. exact Hi.
Qed.

(* Bridge: the LHS of P4_conservation iterates over [st] but the counting
   lemma iterates over [map d_id st].  This rewrite is a structural
   identity (the inner function [count_selected ... (d_id d)] only depends
   on [d_id d], not on the full [delegate_state]). *)
Lemma fold_count_via_d_id :
  forall (sel : list delegate) (st : state),
  fold_left (fun acc d => acc + count_selected sel (d_id d)) st 0
  = fold_left (fun acc i => acc + Z.of_nat (count_occ Nat.eq_dec sel i))
              (map d_id st) 0.
Proof.
  intros sel st. unfold count_selected.
  assert (H : forall l z,
    fold_left (fun acc d => acc + Z.of_nat (count_occ Nat.eq_dec sel (d_id d))) l z
    = fold_left (fun acc i => acc + Z.of_nat (count_occ Nat.eq_dec sel i)) (map d_id l) z).
  { induction l as [|d rest IH]; intros z; cbn; [reflexivity | apply IH]. }
  apply H.
Qed.

(* Theorem 4.4 — P4: Conservation.

   LaTeX:  Σ_{i ∈ D} Selected_i = B. *)
Theorem P4_conservation :
  forall st,
  wf_state st ->
  credit_bound_inv st ->
  fold_left (fun acc d => acc + count_selected (selected_of st) (d_id d)) st 0
    = B.
Proof.
  intros st Hwf _.
  rewrite fold_count_via_d_id.
  rewrite fold_count_eq_length.
  - apply length_selected_of. exact Hwf.
  - destruct Hwf as [_ [Hnd _]]. exact Hnd.
  - intros i Hi. apply selected_of_winners_in_ids; auto.
Qed.

(* Remark 4.1 — Predictability is implied by P2.  Stated in LaTeX only;
   no separate Rocq lemma needed since it is a direct corollary. *)

(* =========================================================================
   § 4.x — Infrastructure for [P3_dispersion] (Phase 6 step 1, deferred).

   Three pieces, all independent of [credit_bound]:

   (1) [state_at_step n st] = state after [n] applications of [tick].
       Used to express "the state just before the (n+1)-th tick".

   (2) Selected/tick correspondence: [nth_error (selected_of st) k = Some i]
       implies [tick (state_at_step k st) = Some (i, ...)].  Bridges the
       LaTeX claim ([Selected(level) = i]) to the per-tick winner condition
       on which the inequality manipulation operates.

   (3) [sum_credits] preservation by [tick] (sum-zero invariant).  The
       [P3_dispersion] derivation uses [Σ_{j ≠ i} c_j = -c_i] which requires
       sum-zero to hold at the intermediate state.

   The eventual [P3] proof will combine these with [credit_bound] (Lemma 3.1,
   Admitted) at the intermediate state and a tight pair-wise inequality
   argument over the two consecutive winner conditions.
   ========================================================================= *)

Fixpoint state_at_step (n : nat) (st : state) : state :=
  match n with
  | O => st
  | S k =>
      match tick st with
      | None => st
      | Some (_, st') => state_at_step k st'
      end
  end.

Fixpoint winners_at (n : nat) (st : state) : list delegate :=
  match n with
  | O => []
  | S k =>
      match tick st with
      | None => []
      | Some (w, st') => w :: winners_at k st'
      end
  end.

Lemma state_at_step_preserves_wf : forall n st,
  wf_state st -> wf_state (state_at_step n st).
Proof.
  induction n as [|k IH]; intros st Hwf; [exact Hwf|].
  cbn [state_at_step].
  destruct (tick st) as [[w st']|] eqn:Htick; [|exact Hwf].
  apply IH. eapply tick_preserves_wf; eauto.
Qed.

Lemma state_at_step_preserves_total_stake : forall n st,
  wf_state st -> total_stake (state_at_step n st) = total_stake st.
Proof.
  induction n as [|k IH]; intros st Hwf; [reflexivity|].
  cbn [state_at_step].
  destruct (tick st) as [[w st']|] eqn:Htick; [|reflexivity].
  assert (Hwf' : wf_state st') by (eapply tick_preserves_wf; eauto).
  rewrite (IH st' Hwf').
  eapply tick_preserves_total_stake; eauto.
Qed.

(* The recursive accumulator of [precompute_aux] is the reverse of the prefix
   already computed; the remaining suffix is [winners_at]. *)
Lemma precompute_aux_winners_at :
  forall n st acc,
  wf_state st ->
  fst (precompute_aux n st acc) = rev acc ++ winners_at n st.
Proof.
  induction n as [|k IH]; intros st acc Hwf; cbn.
  - rewrite app_nil_r. reflexivity.
  - destruct (tick st) as [[w st']|] eqn:Htick.
    + assert (Hwf' : wf_state st') by (eapply tick_preserves_wf; eauto).
      rewrite (IH st' (w :: acc) Hwf').
      cbn [rev]. rewrite <- app_assoc. cbn. reflexivity.
    + exfalso. destruct (tick_some_on_wf _ Hwf) as [w' [st'' Hsome]].
      rewrite Htick in Hsome. discriminate.
Qed.

Lemma selected_of_winners_at : forall st,
  wf_state st ->
  selected_of st = winners_at (Z.to_nat B) st.
Proof.
  intros st Hwf.
  unfold selected_of, precompute_cycle.
  rewrite (precompute_aux_winners_at _ st [] Hwf).
  reflexivity.
Qed.

(* sum_credits — sum of all delegate credits.  Used as a sum-zero invariant
   in the inequality manipulation of [P3_dispersion]. *)
Definition sum_credits (st : state) : Z :=
  fold_left (fun acc d => acc + d_credit d) st 0.

(* The fold's seed factors out additively. *)
Lemma fold_left_add_split :
  forall (f : delegate_state -> Z) (l : list delegate_state) (z : Z),
  fold_left (fun acc d => acc + f d) l z
  = z + fold_left (fun acc d => acc + f d) l 0.
Proof.
  intros f l. induction l as [|d rest IH]; intros z; cbn.
  - lia.
  - rewrite (IH (z + f d)). rewrite (IH (f d)). lia.
Qed.

(* Cons-form for sum_credits + total_stake; lets us do clean structural
   inductions without re-deriving the seed-shift each time. *)
Lemma sum_credits_cons : forall d st,
  sum_credits (d :: st) = d_credit d + sum_credits st.
Proof.
  intros d st. unfold sum_credits.
  cbn. rewrite (fold_left_add_split d_credit st (d_credit d)).
  reflexivity.
Qed.

Lemma total_stake_cons : forall d st,
  total_stake (d :: st) = d_stake d + total_stake st.
Proof.
  intros d st. unfold total_stake.
  cbn. rewrite (fold_left_add_split d_stake st (d_stake d)).
  reflexivity.
Qed.

Lemma credit_increment_sum_credits : forall st,
  sum_credits (credit_increment st) = sum_credits st + total_stake st.
Proof.
  intros st. induction st as [|d rest IH]; [reflexivity|].
  cbn [credit_increment map].
  rewrite !sum_credits_cons. rewrite total_stake_cons.
  cbn [d_credit].
  fold (credit_increment rest). rewrite IH.
  lia.
Qed.

(* If [winner] is absent from the id-list, the conditional deduction map is
   the identity. *)
Lemma map_deduct_no_winner :
  forall (l : list delegate_state) (winner : delegate) (S0 : Z),
  ~ In winner (map d_id l) ->
  map (fun d => if Nat.eqb (d_id d) winner
                then mkDelegateState (d_id d) (d_stake d) (d_credit d - S0)
                else d) l = l.
Proof.
  intros l winner S0 Hnotin.
  induction l as [|d rest IH]; cbn; [reflexivity|].
  assert (Hne : Nat.eqb (d_id d) winner = false)
    by (apply Nat.eqb_neq; intros He; apply Hnotin; left; exact He).
  rewrite Hne. f_equal.
  apply IH. intros Hin; apply Hnotin; right; exact Hin.
Qed.

(* Deducting [S0] from the winner's credit drops sum_credits by exactly [S0]
   when the winner is the unique matching id in the list (i.e., NoDup). *)
Lemma sum_credits_deduct_winner :
  forall (l : list delegate_state) (winner : delegate) (S0 : Z),
  NoDup (map d_id l) ->
  In winner (map d_id l) ->
  sum_credits (map (fun d => if Nat.eqb (d_id d) winner
                              then mkDelegateState (d_id d) (d_stake d) (d_credit d - S0)
                              else d) l)
  = sum_credits l - S0.
Proof.
  induction l as [|d rest IH]; intros winner S0 Hnd Hin; cbn in Hin.
  - exfalso. exact Hin.
  - cbn in Hnd. inversion Hnd as [|? ? Hnotin Hnd_rest]; subst.
    destruct Hin as [Hid|Hin].
    + (* d is the winner. *)
      assert (Hdid_eq : Nat.eqb (d_id d) winner = true)
        by (rewrite Nat.eqb_eq; exact Hid).
      cbn [map]. rewrite Hdid_eq.
      assert (Hnotin' : ~ In winner (map d_id rest))
        by (rewrite <- Hid; exact Hnotin).
      rewrite (map_deduct_no_winner rest winner S0 Hnotin').
      rewrite !sum_credits_cons. cbn [d_credit]. lia.
    + (* d is not the winner. *)
      assert (Hdid_neq : Nat.eqb (d_id d) winner = false).
      { apply Nat.eqb_neq. intros He.
        apply Hnotin. rewrite He. exact Hin. }
      cbn [map]. rewrite Hdid_neq.
      rewrite !sum_credits_cons.
      rewrite (IH winner S0 Hnd_rest Hin). lia.
Qed.

Lemma tick_preserves_sum_credits : forall st w st',
  wf_state st ->
  tick st = Some (w, st') -> sum_credits st' = sum_credits st.
Proof.
  intros st w st' Hwf Htick.
  unfold tick in Htick.
  destruct (pick_winner (credit_increment st)) as [winner|] eqn:Hpw;
    [|discriminate].
  injection Htick as <- <-.
  rewrite (credit_increment_total_stake st).
  assert (Hnd_ci : NoDup (map d_id (credit_increment st))).
  { rewrite credit_increment_d_ids. destruct Hwf as [_ [Hnd _]]. exact Hnd. }
  assert (Hin_ci : In winner (map d_id (credit_increment st)))
    by (apply pick_winner_in_ids; exact Hpw).
  rewrite (sum_credits_deduct_winner _ winner (total_stake st) Hnd_ci Hin_ci).
  rewrite credit_increment_sum_credits. lia.
Qed.

Lemma state_at_step_preserves_sum_credits : forall n st,
  wf_state st -> sum_credits (state_at_step n st) = sum_credits st.
Proof.
  induction n as [|k IH]; intros st Hwf; [reflexivity|].
  cbn [state_at_step].
  destruct (tick st) as [[w st']|] eqn:Htick; [|reflexivity].
  assert (Hwf' : wf_state st') by (eapply tick_preserves_wf; eauto).
  rewrite (IH st' Hwf').
  eapply tick_preserves_sum_credits; eauto.
Qed.

(* =========================================================================
   § 4.y — Nemkovych structural relation (Phase 6 step 1).

   Discharges the auxiliary invariant flagged in [credit_bound]'s comment:

     c_i^{(t)} = c_i^{(entry)} + t · s_i − k_i^{(t)} · S

   where t = ticks elapsed, k_i^{(t)} = #wins for i in those t ticks, and
   S = total_stake (invariant across the cycle).  This is the unblocker
   for the credit_bound / P1 / P3 entanglement: once in hand, |c_i| < S
   reduces to a bound on |k_i − t · s_i / S|, i.e. the per-tick form of
   P1 (proportionality).

   Proof structure:
     (a) generic find/map preservation lemma for [d_id]-preserving f
     (b) [lookup_stake] and [lookup_credit] lemmas for [credit_increment]
     (c) per-tick step equation for [lookup_credit] and [lookup_stake]
     (d) the structural relation by induction on the number of ticks
   ========================================================================= *)

(* (a) Generic find/map: if [f] preserves [d_id], find by id through [map f]
       is [option_map f] applied to the original find. *)
Lemma find_map_preserves_d_id :
  forall (f : delegate_state -> delegate_state) (l : list delegate_state) i,
  (forall d, d_id (f d) = d_id d) ->
  find (fun d => Nat.eqb (d_id d) i) (map f l)
  = option_map f (find (fun d => Nat.eqb (d_id d) i) l).
Proof.
  intros f l i Hid.
  induction l as [|d rest IH]; cbn; [reflexivity|].
  rewrite Hid.
  destruct (Nat.eqb (d_id d) i); [reflexivity | exact IH].
Qed.

(* (b1) [lookup_stake] is unchanged by [credit_increment]. *)
Lemma lookup_stake_credit_increment : forall st i,
  lookup_stake (credit_increment st) i = lookup_stake st i.
Proof.
  intros st i. unfold lookup_stake, credit_increment.
  rewrite find_map_preserves_d_id; [|intros d; reflexivity].
  destruct (find (fun d => Nat.eqb (d_id d) i) st) as [d|]; reflexivity.
Qed.

(* (b2) [lookup_credit] after [credit_increment] adds the corresponding stake. *)
Lemma lookup_credit_credit_increment : forall st i,
  lookup_credit (credit_increment st) i = lookup_credit st i + lookup_stake st i.
Proof.
  intros st i. unfold lookup_credit, lookup_stake, credit_increment.
  rewrite find_map_preserves_d_id; [|intros d; reflexivity].
  destruct (find (fun d => Nat.eqb (d_id d) i) st) as [d|]; cbn; lia.
Qed.

(* (b3) [lookup_stake] is unchanged by the winner-deduct map. *)
Lemma lookup_stake_deduct_map : forall l winner S0 i,
  lookup_stake
    (map (fun d => if Nat.eqb (d_id d) winner
                   then mkDelegateState (d_id d) (d_stake d) (d_credit d - S0)
                   else d) l) i
  = lookup_stake l i.
Proof.
  intros l winner S0 i. unfold lookup_stake.
  rewrite find_map_preserves_d_id;
    [|intros d; destruct (Nat.eqb (d_id d) winner); reflexivity].
  destruct (find (fun d => Nat.eqb (d_id d) i) l) as [d|]; cbn; [|reflexivity].
  destruct (Nat.eqb (d_id d) winner); reflexivity.
Qed.

(* (b4) [lookup_credit] after the winner-deduct map: subtracts [S0] iff
       i = winner AND i is present in l. *)
Lemma lookup_credit_deduct_map_match : forall l winner S0 i d,
  find (fun d => Nat.eqb (d_id d) i) l = Some d ->
  lookup_credit
    (map (fun d => if Nat.eqb (d_id d) winner
                   then mkDelegateState (d_id d) (d_stake d) (d_credit d - S0)
                   else d) l) i
  = d_credit d - (if Nat.eqb i winner then S0 else 0).
Proof.
  intros l winner S0 i d Hfind. unfold lookup_credit.
  rewrite find_map_preserves_d_id;
    [|intros d'; destruct (Nat.eqb (d_id d') winner); reflexivity].
  rewrite Hfind. cbn.
  (* find returns d with [d_id d = i], so [Nat.eqb (d_id d) winner = Nat.eqb i winner]. *)
  assert (Hid : d_id d = i).
  { apply find_some in Hfind. destruct Hfind as [_ Hb]. apply Nat.eqb_eq in Hb. exact Hb. }
  rewrite Hid.
  destruct (Nat.eqb i winner); cbn; lia.
Qed.

Lemma lookup_credit_deduct_map_nomatch : forall l winner S0 i,
  find (fun d => Nat.eqb (d_id d) i) l = None ->
  lookup_credit
    (map (fun d => if Nat.eqb (d_id d) winner
                   then mkDelegateState (d_id d) (d_stake d) (d_credit d - S0)
                   else d) l) i = 0.
Proof.
  intros l winner S0 i Hfind. unfold lookup_credit.
  rewrite find_map_preserves_d_id;
    [|intros d'; destruct (Nat.eqb (d_id d') winner); reflexivity].
  rewrite Hfind. reflexivity.
Qed.

(* (c1) [lookup_stake] is unchanged across a tick. *)
Lemma lookup_stake_tick : forall st w st' i,
  tick st = Some (w, st') -> lookup_stake st' i = lookup_stake st i.
Proof.
  intros st w st' i Htick. unfold tick in Htick.
  destruct (pick_winner (credit_increment st)) as [winner|] eqn:Hpw;
    [|discriminate].
  injection Htick as <- <-.
  rewrite lookup_stake_deduct_map.
  apply lookup_stake_credit_increment.
Qed.

(* (c2) Per-tick step equation for [lookup_credit].

   Note: [pick_winner_in_ids] guarantees [w ∈ map d_id st]; the case
   "i = w but i not in st" is therefore impossible.  We don't need an
   explicit hypothesis for this — it falls out of the case analysis. *)
Lemma lookup_credit_tick : forall st w st' i,
  wf_state st ->
  tick st = Some (w, st') ->
  lookup_credit st' i
  = lookup_credit st i + lookup_stake st i
    - (if Nat.eqb i w then total_stake st else 0).
Proof.
  intros st w st' i Hwf Htick.
  unfold tick in Htick.
  destruct (pick_winner (credit_increment st)) as [winner|] eqn:Hpw;
    [|discriminate].
  injection Htick as <- <-.
  destruct (find (fun d => Nat.eqb (d_id d) i) (credit_increment st)) as [d|] eqn:Hfind.
  - (* i is in credit_increment st (hence in st). *)
    erewrite lookup_credit_deduct_map_match by exact Hfind.
    (* d_credit d = lookup_credit st i + lookup_stake st i *)
    assert (Hci : d_credit d = lookup_credit st i + lookup_stake st i).
    { pose proof (lookup_credit_credit_increment st i) as Hlc.
      unfold lookup_credit in Hlc at 1. rewrite Hfind in Hlc. exact Hlc. }
    rewrite Hci.
    rewrite credit_increment_total_stake.
    destruct (Nat.eqb i winner); lia.
  - (* i is not in credit_increment st; derive find ... st = None too. *)
    rewrite (lookup_credit_deduct_map_nomatch _ _ _ _ Hfind).
    assert (Hfind_st : find (fun d => Nat.eqb (d_id d) i) st = None).
    { pose proof (find_map_preserves_d_id
        (fun d => mkDelegateState (d_id d) (d_stake d) (d_credit d + d_stake d))
        st i (fun d => eq_refl)) as Hfm.
      unfold credit_increment in Hfind. rewrite Hfm in Hfind.
      destruct (find (fun d => Nat.eqb (d_id d) i) st) as [d|];
        [discriminate Hfind | reflexivity]. }
    unfold lookup_credit, lookup_stake.
    rewrite Hfind_st.
    destruct (Nat.eqb i winner) eqn:Hiw; [|lia].
    (* If i = winner, winner is in (credit_increment st)'s ids — contradiction. *)
    apply Nat.eqb_eq in Hiw. subst i.
    pose proof (pick_winner_in_ids _ _ Hpw) as Hwin.
    rewrite credit_increment_d_ids in Hwin.
    rewrite in_map_iff in Hwin.
    destruct Hwin as [d [Hid Hin]].
    pose proof (find_none _ _ Hfind_st d Hin) as Hcontra.
    cbn in Hcontra.
    rewrite Hid in Hcontra. rewrite Nat.eqb_refl in Hcontra. discriminate.
Qed.

(* (d) The Nemkovych structural relation: after [n] ticks starting from
   [st_entry], credit of [i] equals entry credit + (n · stake) − (wins · S). *)
Theorem nemkovych_structural_relation :
  forall n st_entry i,
  wf_state st_entry ->
  lookup_credit (state_at_step n st_entry) i
  = lookup_credit st_entry i
    + Z.of_nat n * lookup_stake st_entry i
    - Z.of_nat (count_occ Nat.eq_dec (winners_at n st_entry) i)
      * total_stake st_entry.
Proof.
  induction n as [|k IH]; intros st_entry i Hwf.
  - cbn [state_at_step winners_at count_occ]. lia.
  - cbn [state_at_step winners_at].
    destruct (tick st_entry) as [[w st']|] eqn:Htick.
    + assert (Hwf' : wf_state st') by (eapply tick_preserves_wf; eauto).
      rewrite (IH st' i Hwf').
      (* Substitute: lookup_credit st' i, lookup_stake st' i, total_stake st'. *)
      rewrite (lookup_credit_tick _ _ _ _ Hwf Htick).
      rewrite (lookup_stake_tick _ _ _ _ Htick).
      rewrite (tick_preserves_total_stake _ _ _ Htick).
      cbn [count_occ].
      destruct (Nat.eq_dec w i) as [Hwi|Hwi].
      * (* w = i: count grows by 1 *)
        assert (Hiw : Nat.eqb i w = true)
          by (apply Nat.eqb_eq; symmetry; exact Hwi).
        rewrite Hiw. rewrite Nat2Z.inj_succ.
        rewrite Nat2Z.inj_succ. lia.
      * (* w ≠ i: count unchanged, no deduction *)
        assert (Hiw : Nat.eqb i w = false)
          by (apply Nat.eqb_neq; intros H; apply Hwi; symmetry; exact H).
        rewrite Hiw. rewrite Nat2Z.inj_succ. lia.
    + exfalso. destruct (tick_some_on_wf _ Hwf) as [w' [st'' Hsome]].
      rewrite Htick in Hsome. discriminate.
Qed.

(* =========================================================================
   § 4.z — Credit bound (Lemma 3.1, strengthened).

   The original [credit_bound] hypothesis [credit_bound_inv st_entry] is
   too weak: counterexample st = (3, 3, -3, -3), s = (1,1,1,1), S = 4 —
   wf, sum-zero, all c_i ∈ (-4, 4), yet one [tick] yields (0, 4, -2, -2)
   violating the strict bound.  The unreachability of (3, 3, -3, -3) from
   any clean genesis is enforced by the Nemkovych structural relation
   [c_i = t·s_i − k_i·S] + integrality of [k_i] — but that requires the
   stronger entry condition codified here as [is_valid_cycle_entry].
   ========================================================================= *)

Inductive is_valid_cycle_entry : state -> Prop :=
  | clean_genesis : forall st,
      wf_state st ->
      max_stake_third_bound st ->
      (forall d, In d st -> d_credit d = 0) ->
      is_valid_cycle_entry st
  | reach_step : forall st w st',
      is_valid_cycle_entry st ->
      tick st = Some (w, st') ->
      is_valid_cycle_entry st'.

Lemma is_valid_cycle_entry_wf : forall st,
  is_valid_cycle_entry st -> wf_state st.
Proof.
  induction 1 as [|st w st' Hvalid IH Htick]; auto.
  eapply tick_preserves_wf; eauto.
Qed.

(* [c_bracket] / [bracket_inv] / [bracket_inv_implies_credit_bound]
   (retired 2026-05-27): the bracket machinery discharged the *tight*
   [c < S0] bound and is dead code under the relaxed [c < 2·S0] bound.
   The lower bound is now proven directly via [credit_lower_bound]
   below; see DIVERGENCE_FINDINGS.md §F-02. *)


(* ---- Per-tick correspondence ----

   Each [d ∈ st'] has the same id and stake as some [d_old ∈ st], and
   credit transformed by either [+ s_old] (loser) or [+ s_old − S0] (winner). *)
Lemma tick_state_correspondence :
  forall st w st' d,
  tick st = Some (w, st') ->
  In d st' ->
  exists d_old,
    In d_old st
    /\ d_id d = d_id d_old
    /\ d_stake d = d_stake d_old
    /\ d_credit d = d_credit d_old + d_stake d_old
                  - (if Nat.eqb (d_id d_old) w then total_stake st else 0).
Proof.
  intros st w st' d Htick Hd.
  unfold tick in Htick.
  destruct (pick_winner (credit_increment st)) as [winner|] eqn:Hpw;
    [|discriminate].
  injection Htick as Hwin Hst'.
  subst winner. subst st'.
  apply in_map_iff in Hd.
  destruct Hd as [d_inc [Hd_eq Hd_inc_in]].
  unfold credit_increment in Hd_inc_in.
  apply in_map_iff in Hd_inc_in.
  destruct Hd_inc_in as [d_old [Hd_inc_eq Hd_old_in]].
  exists d_old. split; [exact Hd_old_in|].
  subst d_inc. cbn [d_id d_stake d_credit] in Hd_eq.
  destruct (Nat.eqb (d_id d_old) w) eqn:Heq.
  - subst d. cbn [d_id d_stake d_credit].
    rewrite (credit_increment_total_stake st).
    repeat split; lia.
  - subst d. cbn [d_id d_stake d_credit].
    repeat split; lia.
Qed.

(* ---- Selection-rule max property ----

   The winner of [pick_winner] has [d_credit] ≥ every element's
   [d_credit] in the list. *)

(* The fold's running [cur] dominates the seed. *)
Lemma fold_pick_winner_seed_ge :
  forall (l : list delegate_state) (d : delegate_state),
  d_credit d <= d_credit (fold_left
    (fun cur d' =>
      if Z.gtb (d_credit d') (d_credit cur) then d'
      else if andb (Z.eqb (d_credit d') (d_credit cur))
                   (order (d_id d') (d_id cur)) then d'
      else cur)
    l d).
Proof.
  induction l as [|a rest IH]; intros d; cbn; [lia|].
  set (new_cur := if Z.gtb (d_credit a) (d_credit d) then a
                  else if andb (Z.eqb (d_credit a) (d_credit d))
                                (order (d_id a) (d_id d)) then a
                  else d).
  assert (Hcur_ge_d : d_credit d <= d_credit new_cur).
  { unfold new_cur.
    destruct (Z.gtb (d_credit a) (d_credit d)) eqn:Hgt.
    - apply Z.gtb_lt in Hgt. lia.
    - destruct (andb (Z.eqb (d_credit a) (d_credit d))
                     (order (d_id a) (d_id d))) eqn:Hand; [|lia].
      rewrite Bool.andb_true_iff in Hand.
      destruct Hand as [Heq _]. apply Z.eqb_eq in Heq. lia. }
  pose proof (IH new_cur) as Hfold.
  fold new_cur. lia.
Qed.

(* Every element of the input list has d_credit ≤ the fold result. *)
Lemma fold_pick_winner_elem_ge :
  forall (l : list delegate_state) (d : delegate_state) (a : delegate_state),
  In a l ->
  d_credit a <= d_credit (fold_left
    (fun cur d' =>
      if Z.gtb (d_credit d') (d_credit cur) then d'
      else if andb (Z.eqb (d_credit d') (d_credit cur))
                   (order (d_id d') (d_id cur)) then d'
      else cur)
    l d).
Proof.
  induction l as [|h rest IH]; intros d a Hin; cbn in Hin; [contradiction|].
  cbn.
  destruct Hin as [->|Hin].
  - (* a = h: head element.  After one fold step, new_cur ≥ d_credit a. *)
    set (new_cur := if Z.gtb (d_credit a) (d_credit d) then a
                    else if andb (Z.eqb (d_credit a) (d_credit d))
                                  (order (d_id a) (d_id d)) then a
                    else d).
    assert (Hcur_ge_a : d_credit a <= d_credit new_cur).
    { unfold new_cur.
      destruct (Z.gtb (d_credit a) (d_credit d)) eqn:Hgt.
      - lia.
      - destruct (andb (Z.eqb (d_credit a) (d_credit d))
                       (order (d_id a) (d_id d))) eqn:Hand; [lia|].
        apply Bool.not_true_iff_false in Hgt.
        rewrite Z.gtb_lt in Hgt. lia. }
    pose proof (fold_pick_winner_seed_ge rest new_cur) as Hfold.
    fold new_cur. lia.
  - apply IH. exact Hin.
Qed.

Lemma pick_winner_max :
  forall st w,
  pick_winner st = Some w ->
  forall d', In d' st ->
  exists d_w, In d_w st /\ d_id d_w = w /\ d_credit d' <= d_credit d_w.
Proof.
  intros [|d rest] w Hpw d' Hin; [discriminate|].
  cbn in Hpw. injection Hpw as <-.
  exists (fold_left
    (fun cur d' =>
      if Z.gtb (d_credit d') (d_credit cur) then d'
      else if andb (Z.eqb (d_credit d') (d_credit cur))
                   (order (d_id d') (d_id cur)) then d'
      else cur)
    rest d).
  split; [apply pick_winner_fold_in|].
  split; [reflexivity|].
  cbn in Hin. destruct Hin as [->|Hin].
  - apply fold_pick_winner_seed_ge.
  - apply fold_pick_winner_elem_ge; exact Hin.
Qed.

(* NoDup on d_id makes d_id "injective on st": two elements with same d_id are equal. *)
Lemma nodup_map_d_id_inj : forall st d1 d2,
  NoDup (map d_id st) ->
  In d1 st -> In d2 st -> d_id d1 = d_id d2 -> d1 = d2.
Proof.
  induction st as [|h r IH]; intros d1 d2 Hnd H1 H2 Hid; [contradiction|].
  cbn in Hnd. inversion Hnd as [|? ? Hnotin Hnd_r]. subst.
  cbn in H1, H2.
  destruct H1 as [Heq1 | H1]; destruct H2 as [Heq2 | H2].
  - congruence.
  - exfalso. apply Hnotin. apply in_map_iff. exists d2.
    rewrite <- Hid, Heq1. split; reflexivity || exact H2.
  - exfalso. apply Hnotin. apply in_map_iff. exists d1.
    rewrite Hid, Heq2. split; reflexivity || exact H1.
  - apply IH; auto.
Qed.

(* A list with sum_credits > 0 has at least one positively-credited element.
   Used by [winner_credit_plus_stake_pos]. *)
Lemma sum_credits_pos_exists : forall l,
  sum_credits l > 0 -> exists d, In d l /\ d_credit d > 0.
Proof.
  induction l as [|d rest IH]; intros Hsum.
  - cbn in Hsum. unfold sum_credits in Hsum. cbn in Hsum. lia.
  - rewrite sum_credits_cons in Hsum.
    destruct (Z_lt_le_dec 0 (d_credit d)) as [Hd|Hd].
    + exists d. split; [left; reflexivity|lia].
    + assert (Hrest_pos : sum_credits rest > 0) by lia.
      destruct (IH Hrest_pos) as [d' [Hd'_in Hd'_pos]].
      exists d'. split; [right; exact Hd'_in|exact Hd'_pos].
Qed.

(* The winner's pre-tick (c + s) is strictly positive (under sum_credits=0
   and wf-state).  Used by DeltaInv § 9.6.1 ([credit_strict_lower]). *)
Lemma winner_credit_plus_stake_pos :
  forall st w st',
  wf_state st ->
  sum_credits st = 0 ->
  tick st = Some (w, st') ->
  forall d_w_old, In d_w_old st -> d_id d_w_old = w ->
  d_credit d_w_old + d_stake d_w_old > 0.
Proof.
  intros st w st' Hwf_st Hsum0 Htick d_w_old Hd_w_in Hd_w_id.
  unfold tick in Htick.
  destruct (pick_winner (credit_increment st)) as [winner|] eqn:Hpw;
    [|discriminate].
  injection Htick as <- _.
  assert (Hci_sum : sum_credits (credit_increment st) > 0).
  { rewrite credit_increment_sum_credits. rewrite Hsum0.
    destruct Hwf_st as [_ [_ Htot_pos]]. lia. }
  destruct (sum_credits_pos_exists _ Hci_sum) as [d_x [Hd_x_in Hd_x_pos]].
  pose proof (pick_winner_max _ _ Hpw d_x Hd_x_in)
    as [d_w_inc [Hd_w_inc_in [Hd_w_inc_id Hd_w_inc_ge]]].
  assert (Hd_w_inc_pos : d_credit d_w_inc > 0) by lia.
  unfold credit_increment in Hd_w_inc_in.
  apply in_map_iff in Hd_w_inc_in.
  destruct Hd_w_inc_in as [d_w_old' [Hd_w_inc_eq Hd_w_old'_in]].
  subst d_w_inc. cbn [d_credit d_id] in Hd_w_inc_pos, Hd_w_inc_id.
  assert (Hd_w_old_eq : d_w_old' = d_w_old).
  { destruct Hwf_st as [_ [Hnd _]].
    apply (nodup_map_d_id_inj st _ _ Hnd Hd_w_old'_in Hd_w_in).
    rewrite Hd_w_inc_id. symmetry. exact Hd_w_id. }
  subst d_w_old'. exact Hd_w_inc_pos.
Qed.

(* =========================================================================
   credit_bound — PROVEN lower bound + single upper Hypothesis  [2026-05-27]

   The 2026-05-27 rewrite (DIVERGENCE_FINDINGS.md §F-02) replaces the
   cont. 41 [Hypothesis credit_bound] (and the retired DeltaInv.v
   discharge chain) with an asymmetric bound that holds for the ABSTRACT
   order:

     - lower  [-S0 < c_d]   : PROVEN unconditionally ([credit_lower_bound]
                              below) — the colleague's contradiction proof
                              (winner's intermediate credit is positive by
                              conservation, so post-deduction it stays
                              above -S0; losers stay above by IH + s_d ≥ 0).
     - upper  [c_d < 2·S0]  : the SOLE [Hypothesis] ([credit_upper_bound]).
                              Conjectural under bare [max_stake_third_bound]
                              (no sweep yet); empirically the sup is ~1.25·S0
                              across tested orders, never near 2·S0.

   [credit_bound] assembles the two into [credit_bound_inv] on every
   reachable state.

   Verification note ([[feedback-print-assumptions-section-pitfall]]):
   [credit_upper_bound] is a Section [Hypothesis], so on [End SWRRSpec]
   it discharges into the TYPE of every consumer (visible via
   [Check credit_bound]), NOT into a global axiom.  Hence
   [Print Assumptions credit_bound] reports "Closed under the global
   context" (confirming no [Admitted]/[Axiom] leaked); the
   [credit_upper_bound] obligation is the explicit forall-bound
   hypothesis in [Check credit_bound]'s output. *)

(* All-zero credits ⇒ sum_credits = 0 (clean-genesis base case). *)
Lemma sum_credits_all_zero : forall st,
  (forall d, In d st -> d_credit d = 0) -> sum_credits st = 0.
Proof.
  induction st as [|d rest IH]; intros Hz; [reflexivity|].
  rewrite sum_credits_cons.
  rewrite (Hz d (or_introl eq_refl)).
  rewrite IH; [lia|]. intros d' Hd'. apply Hz. right. exact Hd'.
Qed.

(* Conservation: every valid cycle entry has sum_credits = 0. *)
Lemma total_credit_zero : forall st,
  is_valid_cycle_entry st -> sum_credits st = 0.
Proof.
  intros st Hv. induction Hv as [s _ _ Hclean | s w s' Hvalid IH Htick].
  - apply sum_credits_all_zero. exact Hclean.
  - rewrite (tick_preserves_sum_credits s w s'
               (is_valid_cycle_entry_wf s Hvalid) Htick). exact IH.
Qed.

(* PROVEN lower bound: -S0 < c_d on every valid cycle entry (the
   colleague's contradiction argument, by induction on the entry). *)
Theorem credit_lower_bound : forall st,
  is_valid_cycle_entry st ->
  Forall (fun d => - total_stake st < d_credit d) st.
Proof.
  intros st Hv. induction Hv as [s Hwf _ Hclean | s w s' Hvalid IH Htick].
  - (* clean genesis: c = 0 > -S0 (S0 > 0). *)
    apply Forall_forall. intros d Hd.
    rewrite (Hclean d Hd). destruct Hwf as [_ [_ Hpos]]. lia.
  - (* tick step. *)
    pose proof (is_valid_cycle_entry_wf s Hvalid) as Hwf_st.
    pose proof (total_credit_zero s Hvalid) as Hsum0.
    pose proof (tick_preserves_total_stake s w s' Htick) as Htot.
    apply Forall_forall. intros d' Hd'. rewrite Htot.
    destruct (tick_state_correspondence s w s' d' Htick Hd')
      as [d_old [Hin_old [_ [_ Hcred]]]].
    rewrite Forall_forall in IH. pose proof (IH d_old Hin_old) as Hc_old.
    assert (Hs_old : 0 <= d_stake d_old).
    { pose proof Hwf_st as Hw. destruct Hw as [Hstk _].
      rewrite Forall_forall in Hstk. exact (Hstk d_old Hin_old). }
    rewrite Hcred.
    destruct (Nat.eqb (d_id d_old) w) eqn:Hdw.
    + apply Nat.eqb_eq in Hdw.
      pose proof (winner_credit_plus_stake_pos s w s' Hwf_st Hsum0 Htick
                    d_old Hin_old Hdw) as Hpos. lia.
    + lia.
Qed.

(* ---- Winner-increment domination ----

   The winner's pre-deduction increment [c + s] is ≥ every delegate's
   increment.  Direct consequence of [pick_winner_max] on
   [credit_increment st].  Used by the same-stake bound below. *)
Lemma tick_winner_increment_ge :
  forall st w st',
  wf_state st ->
  tick st = Some (w, st') ->
  forall i_old, In i_old st -> d_id i_old = w ->
  forall e, In e st ->
  d_credit e + d_stake e <= d_credit i_old + d_stake i_old.
Proof.
  intros st w st' Hwf Htick i_old Hi_in Hi_id e He_in.
  unfold tick in Htick.
  destruct (pick_winner (credit_increment st)) as [winner|] eqn:Hpw;
    [|discriminate].
  injection Htick as <- _.
  assert (He_inc : In (mkDelegateState (d_id e) (d_stake e)
                         (d_credit e + d_stake e)) (credit_increment st)).
  { unfold credit_increment. apply in_map_iff.
    exists e. split; [reflexivity | exact He_in]. }
  pose proof (pick_winner_max _ _ Hpw _ He_inc)
    as [d_w [Hd_w_in [Hd_w_id Hd_w_ge]]].
  cbn [d_credit] in Hd_w_ge.
  unfold credit_increment in Hd_w_in. apply in_map_iff in Hd_w_in.
  destruct Hd_w_in as [e' [He'_eq He'_in]].
  subst d_w. cbn [d_id d_credit] in Hd_w_id, Hd_w_ge.
  assert (He'_iold : e' = i_old).
  { destruct Hwf as [_ [Hnd _]].
    apply (nodup_map_d_id_inj st e' i_old Hnd He'_in Hi_in).
    rewrite Hd_w_id. symmetry. exact Hi_id. }
  subst e'. exact Hd_w_ge.
Qed.

(* ---- Same-stake credit gap (colleague's tool toward [credit_upper_bound]) ----

   Two delegates with the SAME stake never differ in credit by more than
   S0, on every valid cycle entry.  (At clean entry both are 0; under a
   tick, equal stakes make the credit-increment order coincide with the
   credit order, so the winner among an equal-stake pair is the one with
   ≥ credit — keeping the gap within S0.)  PROVEN, axiom-free.

   NB: by itself this bounds the max-credit delegate by (D/K)·S0 where K
   is its equal-stake group size — it gives [c < 2·S0] only for K ≥ D/2.
   Kept as a building block; see DIVERGENCE_FINDINGS.md §F-02. *)
Definition same_stake_diff_inv (st : state) : Prop :=
  forall i j, In i st -> In j st -> d_stake i = d_stake j ->
  Z.abs (d_credit i - d_credit j) <= total_stake st.

Theorem same_stake_credit_diff_bound : forall st,
  is_valid_cycle_entry st -> same_stake_diff_inv st.
Proof.
  intros st Hv. induction Hv as [s Hwf _ Hclean | s w s' Hvalid IH Htick].
  - (* clean genesis: all credits 0. *)
    intros i j Hi Hj _.
    rewrite (Hclean i Hi), (Hclean j Hj).
    destruct Hwf as [_ [_ Hpos]]. apply Z.abs_le; split; lia.
  - (* tick step. *)
    pose proof (is_valid_cycle_entry_wf s Hvalid) as Hwf_s.
    pose proof (tick_preserves_total_stake s w s' Htick) as Htot.
    assert (Hpos : total_stake s > 0)
      by (pose proof Hwf_s as Hw; destruct Hw as [_ [_ H]]; exact H).
    intros i' j' Hi' Hj' Hstk'. rewrite Htot.
    destruct (tick_state_correspondence s w s' i' Htick Hi')
      as [i_old [Hi_in [_ [Hi_stk Hi_cred]]]].
    destruct (tick_state_correspondence s w s' j' Htick Hj')
      as [j_old [Hj_in [_ [Hj_stk Hj_cred]]]].
    assert (Hstk_old : d_stake i_old = d_stake j_old)
      by (rewrite <- Hi_stk, <- Hj_stk; exact Hstk').
    pose proof (IH i_old j_old Hi_in Hj_in Hstk_old) as Hdiff.
    rewrite Hi_cred, Hj_cred. rewrite Z.abs_le in Hdiff.
    destruct (Nat.eqb (d_id i_old) w) eqn:Hiw;
      destruct (Nat.eqb (d_id j_old) w) eqn:Hjw.
    + (* both win — the two S0 deductions cancel. *)
      apply Z.abs_le; split; lia.
    + (* i_old wins, j_old loses. *)
      apply Nat.eqb_eq in Hiw.
      pose proof (tick_winner_increment_ge s w s' Hwf_s Htick
                    i_old Hi_in Hiw j_old Hj_in) as Hge.
      apply Z.abs_le; split; lia.
    + (* j_old wins, i_old loses. *)
      apply Nat.eqb_eq in Hjw.
      pose proof (tick_winner_increment_ge s w s' Hwf_s Htick
                    j_old Hj_in Hjw i_old Hi_in) as Hge.
      apply Z.abs_le; split; lia.
    + (* neither wins. *)
      apply Z.abs_le; split; lia.
Qed.

(* States reachable within a cycle from a valid entry are valid entries. *)
Lemma reachable_preserves_valid_entry : forall st_entry st,
  is_valid_cycle_entry st_entry ->
  reachable_in_cycle st_entry st ->
  is_valid_cycle_entry st.
Proof.
  intros st_entry st Hentry Hreach.
  induction Hreach as [|st1 w st2 Hr IH Htick].
  - exact Hentry.
  - eapply reach_step; [exact IH | exact Htick].
Qed.

(* Total stake is non-negative (stakes are). *)
Lemma total_stake_nonneg : forall st,
  Forall (fun d => 0 <= d_stake d) st -> 0 <= total_stake st.
Proof.
  induction st as [|a rest IH]; intros Hnn.
  - rewrite total_stake_nil. lia.
  - inversion Hnn as [|? ? Ha Hrest]; subst.
    rewrite total_stake_cons. pose proof (IH Hrest). lia.
Qed.

(* Each member's stake is ≤ the total. *)
Lemma in_stake_le_total_stake : forall st d,
  Forall (fun d => 0 <= d_stake d) st -> In d st ->
  d_stake d <= total_stake st.
Proof.
  induction st as [|a rest IH]; intros d Hnn Hin; [inversion Hin|].
  inversion Hnn as [|? ? Ha Hrest]; subst.
  rewrite total_stake_cons. cbn in Hin. destruct Hin as [->|Hin].
  - pose proof (total_stake_nonneg rest Hrest). lia.
  - pose proof (IH d Hrest Hin). lia.
Qed.

(* There is a delegate in [st] whose id is the tick winner. *)
Lemma tick_winner_in_state : forall st w st',
  tick st = Some (w, st') -> exists d_w, In d_w st /\ d_id d_w = w.
Proof.
  intros st w st' Htick. unfold tick in Htick.
  destruct (pick_winner (credit_increment st)) as [winner|] eqn:Hpw;
    [|discriminate].
  injection Htick as <- _.
  pose proof (pick_winner_in_ids _ _ Hpw) as Hin.
  rewrite credit_increment_d_ids in Hin.
  apply in_map_iff in Hin. destruct Hin as [d_w [Hid Hd_in]].
  exists d_w. split; [exact Hd_in | exact Hid].
Qed.

(* ---- Shared helpers for the UNCONDITIONAL credit bounds ----

   [sum_credits] permutation-invariance + a constant per-element lower
   bound; both feed [credit_upper_bound_unconditional] ((D-1)·S0) below.

   cont. 104 DELETED the dead [c < 2·S0] framework that used to live here:
   the [at_most_one_near2S0] Definition + its (NON-reachable) Section
   [Hypothesis], the single-tick [credit_upper_step], the D <= 5 discharge
   [at_most_one_near2S0_at_D5], and the [is_valid_cycle_entry_max_stake]
   helper.  F-02 is RESOLVED-NEGATIVE: [c < 2·S0] is FALSE under
   [max_stake_third_bound] alone (clean-entry CE reaches c = 2.045·S0 on
   the real [tick] AND proto [tick_mtf]; notes/witness6b.v).  The honest
   ceilings are [credit_lower_bound] (-S0 < c) and
   [credit_upper_bound_unconditional] (c <= (D-1)·S0).  See
   findings/DIVERGENCE_FINDINGS.md §F-02 + notes/F02_SYNTHESIS.md. *)

(* [sum_credits] is invariant under permutation of the delegate list. *)

(* [sum_credits] is invariant under permutation of the delegate list. *)
Lemma sum_credits_Permutation : forall l l',
  Permutation l l' -> sum_credits l = sum_credits l'.
Proof.
  intros l l' Hperm.
  induction Hperm as [| a t1 t2 Hp IH | a b t | t1 t2 t3 Hp1 IH1 Hp2 IH2].
  - reflexivity.
  - rewrite !sum_credits_cons. rewrite IH. reflexivity.
  - rewrite !sum_credits_cons. lia.
  - rewrite IH1. exact IH2.
Qed.

(* A constant per-element credit floor gives a linear [sum_credits] floor. *)
Lemma sum_credits_lower_const : forall l lb,
  (forall d, In d l -> lb <= d_credit d) ->
  Z.of_nat (length l) * lb <= sum_credits l.
Proof.
  induction l as [|d rest IH]; intros lb Hlb.
  - cbn. lia.
  - rewrite sum_credits_cons. cbn [length]. rewrite Nat2Z.inj_succ.
    pose proof (IH lb (fun x Hx => Hlb x (or_intror Hx))) as Hrest.
    pose proof (Hlb d (or_introl eq_refl)) as Hd_lb.
    nia.
Qed.

(* ---- UNCONDITIONAL upper backstop (cont. 96; the honest ceiling, cont. 104) ----

   With NO Hypothesis, conservation ([total_credit_zero]) + the proven lower
   bound ([credit_lower_bound]) already give a finite per-delegate ceiling
   [c <= (D-1)*S0]  (D = number of delegates; strict for D >= 2, equality only
   at D = 1 where c is pinned to 0).  This is the axiom-free guarantee that no
   delegate's credit can diverge, and (cont. 104) it is THE established upper
   bound: the old [c < 2*S0] sharpening was DELETED because its premise
   [at_most_one_near2S0] is FALSE under [max_stake_third_bound] alone (CE
   2.045*S0).  The honest tightening direction is the harmonic [H(D)*S0]
   (C2, optional), not [2*S0].  See notes/F02_SYNTHESIS.md Part III. *)
Theorem credit_upper_bound_unconditional : forall st,
  is_valid_cycle_entry st ->
  Forall (fun d => d_credit d <= (Z.of_nat (length st) - 1) * total_stake st) st.
Proof.
  intros st Hv.
  pose proof (total_credit_zero st Hv) as Hsum0.
  pose proof (credit_lower_bound st Hv) as Hlow.
  rewrite Forall_forall in Hlow |- *. intros d Hd.
  set (S := total_stake st) in *.
  apply in_split in Hd. destruct Hd as [l1 [l2 Hsplit]].
  assert (Hperm : Permutation st (d :: (l1 ++ l2))).
  { rewrite Hsplit. symmetry. apply Permutation_middle. }
  pose proof (sum_credits_Permutation st (d :: (l1 ++ l2)) Hperm) as Hsp.
  rewrite sum_credits_cons in Hsp.
  assert (Hrest_lb : forall x, In x (l1 ++ l2) -> - S <= d_credit x).
  { intros x Hx.
    assert (Hin_st : In x st).
    { eapply Permutation_in;
        [apply Permutation_sym; exact Hperm | right; exact Hx]. }
    pose proof (Hlow x Hin_st). lia. }
  pose proof (sum_credits_lower_const (l1 ++ l2) (- S) Hrest_lb) as Hrs.
  set (m := Z.of_nat (length (l1 ++ l2))) in *.
  assert (Hlen : Z.of_nat (length st) - 1 = m).
  { unfold m. rewrite Hsplit, !app_length. cbn [length].
    rewrite Nat2Z.inj_add, Nat2Z.inj_add, Nat2Z.inj_succ. lia. }
  replace (m * - S) with (- (m * S)) in Hrs by ring.
  rewrite Hsum0 in Hsp. rewrite Hlen. lia.
Qed.

(* Assembly: the two UNCONDITIONAL bounds ⇒ credit_bound_inv.  AXIOM-FREE
   (cont. 104): assembles the proven lower bound [credit_lower_bound]
   ([-S < c]) with the proven upper backstop
   [credit_upper_bound_unconditional] ([c ≤ (D-1)·S]).  No Section
   [Hypothesis] in this chain (the old [at_most_one_near2S0_inv]-gated
   [credit_upper_bound] route was deleted in cont. 104). *)
Lemma credit_bound :
  forall st_entry st,
  is_valid_cycle_entry st_entry ->
  reachable_in_cycle st_entry st ->
  credit_bound_inv st.
Proof.
  intros st_entry st Hentry Hreach.
  pose proof (reachable_preserves_valid_entry st_entry st Hentry Hreach)
    as Hvalid_st.
  pose proof (credit_lower_bound st Hvalid_st) as Hlo.
  pose proof (credit_upper_bound_unconditional st Hvalid_st) as Hhi.
  unfold credit_bound_inv. apply Forall_forall. intros d Hd.
  rewrite Forall_forall in Hlo, Hhi.
  split; [exact (Hlo d Hd) | exact (Hhi d Hd)].
Qed.








(* =========================================================================
   § 4 Properties (continued): P1 proof.

   P1_proportionality was declared at §4 but its proof depends on
   [credit_bound] (now AXIOM-FREE — the two unconditional bounds; cont. 104,
   see DIVERGENCE_FINDINGS.md §F-02).  So it lives here, after [credit_bound].
   (P3_dispersion lives further down; it depends on the separate F-03 Section
   [Hypothesis] [no_consecutive_repeats], not on [credit_bound].)
   ========================================================================= *)

(* Transitivity of [reachable_in_cycle]. *)
Lemma reachable_in_cycle_trans :
  forall st1 st2 st3,
  reachable_in_cycle st1 st2 ->
  reachable_in_cycle st2 st3 ->
  reachable_in_cycle st1 st3.
Proof.
  intros st1 st2 st3 H12 H23.
  induction H23 as [|st_mid w st_post _ IH Htick].
  - exact H12.
  - eapply reach_tick; eauto.
Qed.

(* [state_at_step] always lands at a reachable state. *)
Lemma state_at_step_reachable_in_cycle :
  forall n st,
  wf_state st ->
  reachable_in_cycle st (state_at_step n st).
Proof.
  induction n as [|k IH]; intros st Hwf.
  - apply reach_self.
  - cbn [state_at_step].
    destruct (tick st) as [[w st']|] eqn:Htick.
    + assert (Hwf' : wf_state st') by (eapply tick_preserves_wf; eauto).
      eapply reachable_in_cycle_trans;
        [eapply reach_tick; [apply reach_self | exact Htick]
        | apply IH; auto].
    + exfalso. destruct (tick_some_on_wf _ Hwf) as [w' [st'' Hsome]].
      rewrite Htick in Hsome. discriminate.
Qed.

(* [state_at_step] preserves the [d_id]s of the state. *)
Lemma state_at_step_preserves_d_ids :
  forall n st,
  wf_state st ->
  map d_id (state_at_step n st) = map d_id st.
Proof.
  induction n as [|k IH]; intros st Hwf.
  - reflexivity.
  - cbn [state_at_step].
    destruct (tick st) as [[w st']|] eqn:Htick.
    + assert (Hwf' : wf_state st') by (eapply tick_preserves_wf; eauto).
      rewrite (IH _ Hwf'). eapply tick_preserves_d_ids; exact Htick.
    + exfalso. destruct (tick_some_on_wf _ Hwf) as [w' [st'' Hsome]].
      rewrite Htick in Hsome. discriminate.
Qed.

(* With [NoDup (map d_id st)], [find] by id returns the unique match. *)
Lemma find_d_id_some : forall st i d,
  NoDup (map d_id st) ->
  In d st ->
  d_id d = i ->
  find (fun d' => Nat.eqb (d_id d') i) st = Some d.
Proof.
  induction st as [|d0 rest IH]; intros i d Hnd Hin Hid; [inversion Hin|].
  cbn [map] in Hnd. inversion Hnd as [|x l Hnotin Hnd_rest]. subst x l.
  cbn [find]. destruct Hin as [Heq|Hin_rest].
  - subst d0. rewrite Hid. rewrite Nat.eqb_refl. reflexivity.
  - destruct (Nat.eqb (d_id d0) i) eqn:Hcase.
    + exfalso. apply Nat.eqb_eq in Hcase. apply Hnotin.
      apply in_map_iff. exists d. split.
      * rewrite Hid. symmetry; exact Hcase.
      * exact Hin_rest.
    + apply IH; auto.
Qed.

Lemma lookup_credit_eq : forall st i d,
  wf_state st ->
  In d st ->
  d_id d = i ->
  lookup_credit st i = d_credit d.
Proof.
  intros st i d Hwf Hin Hid. destruct Hwf as [_ [Hnd _]].
  unfold lookup_credit. rewrite (find_d_id_some _ _ _ Hnd Hin Hid). reflexivity.
Qed.

Lemma lookup_stake_eq : forall st i d,
  wf_state st ->
  In d st ->
  d_id d = i ->
  lookup_stake st i = d_stake d.
Proof.
  intros st i d Hwf Hin Hid. destruct Hwf as [_ [Hnd _]].
  unfold lookup_stake. rewrite (find_d_id_some _ _ _ Hnd Hin Hid). reflexivity.
Qed.

(* Theorem 4.1 — P1: Proportionality (HONEST bound ≤ D·S under a CLEAN
   cycle entry — all inherited credits 0).  AXIOM-FREE (cont. 104).

   LaTeX: |Selected_i · S − B · s_i| ≤ D · S, i.e. |Selected_i − B·s_i/S| ≤ D.

   Proof: [nemkovych_structural_relation] gives
     count · S − B · s_i = c_i(entry) − c_i(state_at_step B).
   On a clean entry c_i(entry) = 0, so this equals − c_i(B); the
   UNCONDITIONAL [credit_bound] bounds c_i(B) ∈ (−S, (D−1)·S], hence
   |count · S − B · s_i| ≤ D·S.  (cont. 104: the old RHS was 2·S, which
   rested on the deleted [at_most_one_near2S0] Hypothesis; 2·S is FALSE
   under [max_stake_third_bound] alone — see §F-02.  The STRONG fairness
   guarantee is the exact-period [selected_count_exact_over_period]
   (deviation 0); this smoothing bound is the per-state corollary with the
   honest unconditional constant.  See SWRRSpec.tex thm:proportionality.) *)
Theorem P1_proportionality :
  forall st_entry,
  is_valid_cycle_entry st_entry ->
  (forall d, In d st_entry -> d_credit d = 0) ->
  forall i,
  In i (map d_id st_entry) ->
  Z.abs (count_selected (selected_of st_entry) i * total_stake st_entry
         - B * lookup_stake st_entry i)
    <= Z.of_nat (length st_entry) * total_stake st_entry.
Proof.
  intros st_entry Hentry Hclean i Hi.
  pose proof (is_valid_cycle_entry_wf _ Hentry) as Hwf.
  pose proof B_pos as HB_pos.
  apply in_map_iff in Hi.
  destruct Hi as [d_e [Hd_e_id Hd_e_in]].
  rewrite (lookup_stake_eq _ _ _ Hwf Hd_e_in Hd_e_id).
  rewrite (selected_of_winners_at _ Hwf).
  unfold count_selected.
  pose proof (nemkovych_structural_relation (Z.to_nat B) st_entry i Hwf) as Hnem.
  assert (HnR : Z.of_nat (Z.to_nat B) = B) by (rewrite Z2Nat.id; lia).
  rewrite HnR in Hnem.
  rewrite (lookup_credit_eq _ _ _ Hwf Hd_e_in Hd_e_id) in Hnem.
  rewrite (Hclean d_e Hd_e_in) in Hnem.
  rewrite (lookup_stake_eq _ _ _ Hwf Hd_e_in Hd_e_id) in Hnem.
  set (st_R := state_at_step (Z.to_nat B) st_entry) in *.
  assert (Hwf_R : wf_state st_R) by (apply state_at_step_preserves_wf; auto).
  assert (Hi_in_R : In i (map d_id st_R)).
  { unfold st_R. rewrite state_at_step_preserves_d_ids; auto.
    apply in_map_iff. exists d_e; split; auto. }
  apply in_map_iff in Hi_in_R.
  destruct Hi_in_R as [d_R [Hd_R_id Hd_R_in]].
  rewrite (lookup_credit_eq _ _ _ Hwf_R Hd_R_in Hd_R_id) in Hnem.
  pose proof (credit_bound _ _ Hentry (reach_self _)) as Hb_entry.
  pose proof (state_at_step_reachable_in_cycle (Z.to_nat B) st_entry Hwf) as Hreach_R.
  fold st_R in Hreach_R.
  pose proof (credit_bound _ _ Hentry Hreach_R) as Hb_R.
  unfold credit_bound_inv in Hb_entry, Hb_R.
  rewrite Forall_forall in Hb_entry, Hb_R.
  pose proof (Hb_entry d_e Hd_e_in) as [Hde_lo Hde_hi].
  pose proof (Hb_R d_R Hd_R_in) as [HdR_lo HdR_hi].
  assert (Htot_R : total_stake st_R = total_stake st_entry)
    by (apply state_at_step_preserves_total_stake; auto).
  assert (Hlen_eq : length st_R = length st_entry).
  { pose proof (state_at_step_preserves_d_ids (Z.to_nat B) st_entry Hwf) as Hids.
    apply (f_equal (@length _)) in Hids.
    rewrite !map_length in Hids. exact Hids. }
  rewrite Htot_R in HdR_lo, HdR_hi. rewrite Hlen_eq in HdR_hi.
  assert (Hpos_len : (0 < length st_entry)%nat)
    by (destruct st_entry; [inversion Hd_e_in | cbn; lia]).
  destruct Hwf as [_ [_ HS_pos]].
  apply Z.abs_le; split; nia.
Qed.

(* =========================================================================
   § 4.w — Orbit periodicity (F-06), AXIOM-FREE.

   ★ PRIMARY FAIRNESS GUARANTEE (LAYER 1, cont. 102 reframe). ★
   [orbit_periodic_at_reduced_period] + its corollary
   [selected_count_exact_over_period] ARE the headline fairness result:
   exact proportional selection (deviation 0) over one orbit period,
   UNCONDITIONAL and axiom-free.  Fairness := exact-period proportionality.
   Everything in LAYER 2 (the credit bounds, § 3.4 / § 4.P) is secondary
   smoothing and includes the conditional, NON-reachable [c < 2·S0].

   The directive's "the orbit is P = S0-periodic" target and the
   win-count / balanced-words substrate for the F-02 reachability route
   (notes/F02_explanation_fr.md §6.10/§6.12).

   Statement.  After exactly S0 = total_stake ticks from a CLEAN cycle
   entry, every delegate has won exactly [d_stake] times and all credits
   return to 0 — i.e. the abstract orbit is periodic with period S0.
   Confirmed on proto by the cont. 75 probe (P = S0, 0 violations over
   7156 runs).

   Why this is a THEOREM, not a Hypothesis.  It follows from the already
   axiom-free [credit_lower_bound] + integrality of win counts + win-count
   conservation, and does NOT depend on the open upper-bound Hypothesis
   [at_most_one_near2S0_inv].  cont. 44 (DIVERGENCE_FINDINGS.md §F-06)
   explored periodicity only as a *discharge surface* for [credit_bound],
   ruled that route out (a boundary fact does not constrain the cycle
   interior), and mischaracterised the periodicity FACT as "same research
   grade as F-02" — but never proved it.  The integrality argument below
   shows it is strictly weaker (a free corollary of the proven lower
   bound), and it is the correct finite-cyclic-word substrate for porting
   the balanced-words / Tijdeman discrepancy theory.

   Argument.  By [nemkovych_structural_relation] at n = S0 with clean
   entry, c_i(S0) = S0 · (s_i − k_i) where k_i = (win count of i in the
   first S0 ticks).  The proven [credit_lower_bound] gives c_i(S0) > −S0,
   so s_i − k_i > −1; by integrality s_i ≥ k_i.  But Σ_i k_i = S0 (one
   winner per tick) = Σ_i s_i, so Σ_i (s_i − k_i) = 0 with every summand
   ≥ 0 ⟹ every summand = 0 ⟹ k_i = s_i ⟹ c_i(S0) = 0.
   ========================================================================= *)

(* Reachability/validity is preserved by iterating [tick]: the orbit stays
   inside [is_valid_cycle_entry], so [credit_lower_bound] applies to it. *)
Lemma state_at_step_valid : forall n st,
  is_valid_cycle_entry st -> is_valid_cycle_entry (state_at_step n st).
Proof.
  induction n as [|k IH]; intros st Hv; [exact Hv|].
  cbn [state_at_step].
  destruct (tick st) as [[w st']|] eqn:Htick.
  - apply IH. eapply reach_step; eauto.
  - exfalso.
    destruct (tick_some_on_wf _ (is_valid_cycle_entry_wf _ Hv))
      as [w' [st'' Hs]]. rewrite Htick in Hs; discriminate.
Qed.

(* Each of the n ticks produces exactly one winner on a wf state. *)
Lemma winners_at_length : forall n st,
  wf_state st -> length (winners_at n st) = n.
Proof.
  induction n as [|k IH]; intros st Hwf; [reflexivity|].
  cbn [winners_at].
  destruct (tick st) as [[w st']|] eqn:Htick.
  - cbn [length]. f_equal. apply IH. eapply tick_preserves_wf; eauto.
  - exfalso. destruct (tick_some_on_wf _ Hwf) as [w' [st'' Hs]].
    rewrite Htick in Hs; discriminate.
Qed.

(* Every winner is one of the state's delegate ids (ids preserved by tick). *)
Lemma winners_at_in_ids : forall n st a,
  wf_state st -> In a (winners_at n st) -> In a (map d_id st).
Proof.
  induction n as [|k IH]; intros st a Hwf Hin.
  - inversion Hin.
  - cbn [winners_at] in Hin.
    destruct (tick st) as [[w st']|] eqn:Htick.
    + destruct Hin as [Heq|Hin].
      * subst a. eapply tick_winner_in_ids; eauto.
      * assert (Hwf' : wf_state st') by (eapply tick_preserves_wf; eauto).
        rewrite <- (tick_preserves_d_ids _ _ _ Htick).
        eapply IH; eauto.
    + inversion Hin.
Qed.

(* Pure list arithmetic: splitting a [count_occ] of a cons over a key set. *)
Lemma count_occ_cons_sum :
  forall (keys L : list delegate) (x : delegate),
  fold_right (fun i acc => (count_occ Nat.eq_dec (x :: L) i + acc)%nat)
    0%nat keys
  = (fold_right (fun i acc => (count_occ Nat.eq_dec L i + acc)%nat) 0%nat keys
     + count_occ Nat.eq_dec keys x)%nat.
Proof.
  intros keys L x. induction keys as [|k ks IH].
  - cbn [fold_right count_occ]. lia.
  - cbn [fold_right]. rewrite IH. cbn [count_occ].
    destruct (Nat.eq_dec x k); destruct (Nat.eq_dec k x);
      try (exfalso; congruence); lia.
Qed.

(* Summing per-key occurrence counts over a NoDup superset = total length. *)
Lemma sum_count_occ_eq_length :
  forall (L keys : list delegate),
  NoDup keys ->
  incl L keys ->
  fold_right (fun i acc => (count_occ Nat.eq_dec L i + acc)%nat) 0%nat keys
  = length L.
Proof.
  induction L as [|x L' IH]; intros keys Hnd Hincl.
  - clear Hnd Hincl.
    induction keys as [|k ks IHk].
    + reflexivity.
    + simpl. exact IHk.
  - assert (Hxin : In x keys) by (apply Hincl; left; reflexivity).
    assert (Hincl' : incl L' keys)
      by (intros a Ha; apply Hincl; right; exact Ha).
    rewrite (count_occ_cons_sum keys L' x).
    rewrite (IH keys Hnd Hincl').
    assert (Hcx : count_occ Nat.eq_dec keys x = 1%nat).
    { apply (proj1 (NoDup_count_occ' Nat.eq_dec keys) Hnd). exact Hxin. }
    rewrite Hcx. cbn [length]. lia.
Qed.

(* [total_stake] as a [fold_right] (the [fold_left] definition reassociated). *)
Lemma total_stake_as_fold_right :
  forall st, total_stake st = fold_right (fun d acc => d_stake d + acc) 0 st.
Proof.
  intro st. unfold total_stake.
  assert (H : forall l a,
    fold_left (fun acc d => acc + d_stake d) l a
    = a + fold_right (fun d acc => d_stake d + acc) 0 l).
  { induction l as [|d l' IHl]; intro a; [cbn; lia|].
    cbn [fold_left fold_right]. rewrite IHl. lia. }
  rewrite (H st 0). lia.
Qed.

(* The per-delegate deficit sum splits into Σ stake − Σ win-count. *)
Lemma deficit_sum :
  forall (W : list delegate) (st : state),
  fold_right (fun d acc =>
    (d_stake d - Z.of_nat (count_occ Nat.eq_dec W (d_id d))) + acc) 0 st
  = fold_right (fun d acc => d_stake d + acc) 0 st
    - Z.of_nat (fold_right (fun d acc =>
        (count_occ Nat.eq_dec W (d_id d) + acc)%nat) 0%nat st).
Proof.
  intros W st. induction st as [|d st' IH]; [cbn; lia|].
  cbn [fold_right]. rewrite IH. rewrite Nat2Z.inj_add. lia.
Qed.

(* Σ over the delegate list of i's win-count = total number of wins = |W|. *)
Lemma wincount_sum_eq_length :
  forall (st : state) (W : list delegate),
  NoDup (map d_id st) ->
  (forall a, In a W -> In a (map d_id st)) ->
  fold_right (fun d acc => (count_occ Nat.eq_dec W (d_id d) + acc)%nat)
    0%nat st
  = length W.
Proof.
  intros st W Hnd Hincl.
  transitivity (fold_right (fun i acc => (count_occ Nat.eq_dec W i + acc)%nat)
                  0%nat (map d_id st)).
  - clear Hnd Hincl. induction st as [|d st' IH]; [reflexivity|].
    cbn [map fold_right]. rewrite IH. reflexivity.
  - apply sum_count_occ_eq_length; [exact Hnd | exact Hincl].
Qed.

(* A [fold_right] of nonnegatives is nonnegative. *)
Lemma fold_right_nonneg :
  forall (f : delegate_state -> Z) (st : state),
  Forall (fun d => 0 <= f d) st ->
  0 <= fold_right (fun d acc => f d + acc) 0 st.
Proof.
  intros f st. induction st as [|d st' IH]; intros Hall; [cbn; lia|].
  pose proof (Forall_inv Hall) as Hd. cbn beta in Hd.
  pose proof (Forall_inv_tail Hall) as Hrest.
  specialize (IH Hrest). cbn [fold_right]. lia.
Qed.

(* Nonnegative summands with zero total are all zero. *)
Lemma forall_nonneg_sum_zero :
  forall (f : delegate_state -> Z) (st : state),
  Forall (fun d => 0 <= f d) st ->
  fold_right (fun d acc => f d + acc) 0 st = 0 ->
  Forall (fun d => f d = 0) st.
Proof.
  intros f st. induction st as [|d st' IH]; intros Hall Hsum; [constructor|].
  pose proof (Forall_inv Hall) as Hd. cbn beta in Hd.
  pose proof (Forall_inv_tail Hall) as Hrest.
  pose proof (fold_right_nonneg f st' Hrest) as Htail.
  cbn [fold_right] in Hsum.
  constructor.
  - change (f d = 0). lia.
  - apply IH; [exact Hrest|]. lia.
Qed.

(* === The periodicity theorem === *)
Theorem orbit_periodic_at_total_stake :
  forall st_entry,
  is_valid_cycle_entry st_entry ->
  (forall d, In d st_entry -> d_credit d = 0) ->
  forall i,
  In i (map d_id st_entry) ->
  lookup_credit
    (state_at_step (Z.to_nat (total_stake st_entry)) st_entry) i = 0.
Proof.
  intros st_entry Hentry Hclean.
  pose proof (is_valid_cycle_entry_wf _ Hentry) as Hwf.
  assert (Hnd : NoDup (map d_id st_entry))
    by (destruct Hwf as [_ [H _]]; exact H).
  assert (Htot_pos : total_stake st_entry > 0)
    by (destruct Hwf as [_ [_ H]]; exact H).
  remember (total_stake st_entry) as S0 eqn:HS0def.
  remember (Z.to_nat S0) as S0n eqn:HS0ndef.
  assert (HS0n : Z.of_nat S0n = S0)
    by (subst S0n; rewrite Z2Nat.id; lia).
  (* (1) per-delegate credit identity at the period boundary. *)
  assert (Hcred : forall d, In d st_entry ->
            lookup_credit (state_at_step S0n st_entry) (d_id d)
            = S0 * (d_stake d
                    - Z.of_nat (count_occ Nat.eq_dec
                                  (winners_at S0n st_entry) (d_id d)))).
  { intros d Hd.
    pose proof (nemkovych_structural_relation S0n st_entry (d_id d) Hwf)
      as Hnem.
    rewrite (lookup_credit_eq _ _ _ Hwf Hd eq_refl) in Hnem.
    rewrite (Hclean d Hd) in Hnem.
    rewrite (lookup_stake_eq _ _ _ Hwf Hd eq_refl) in Hnem.
    rewrite HS0n in Hnem.
    rewrite <- HS0def in Hnem.
    rewrite Hnem. ring. }
  (* (2) every deficit s_i − k_i is nonnegative, via the proven lower bound. *)
  assert (Hnn : Forall (fun d => 0 <= d_stake d
                  - Z.of_nat (count_occ Nat.eq_dec
                       (winners_at S0n st_entry) (d_id d))) st_entry).
  { apply Forall_forall. intros d Hd.
    assert (Hin_R : In (d_id d) (map d_id (state_at_step S0n st_entry))).
    { rewrite (state_at_step_preserves_d_ids S0n st_entry Hwf).
      apply in_map; exact Hd. }
    apply in_map_iff in Hin_R. destruct Hin_R as [dR [HdR_id HdR_in]].
    assert (Hwf_R : wf_state (state_at_step S0n st_entry))
      by (apply state_at_step_preserves_wf; exact Hwf).
    pose proof (credit_lower_bound _
                  (state_at_step_valid S0n st_entry Hentry)) as Hlow.
    rewrite Forall_forall in Hlow.
    pose proof (Hlow dR HdR_in) as HdR_low.
    rewrite (state_at_step_preserves_total_stake S0n st_entry Hwf) in HdR_low.
    rewrite <- HS0def in HdR_low.
    rewrite <- (lookup_credit_eq _ _ _ Hwf_R HdR_in eq_refl) in HdR_low.
    rewrite HdR_id in HdR_low.
    rewrite (Hcred d Hd) in HdR_low.
    nia. }
  (* (3) the deficit total is zero (Σ stake = S0 = Σ wins). *)
  assert (Hsum0 : fold_right (fun d acc =>
            (d_stake d - Z.of_nat (count_occ Nat.eq_dec
               (winners_at S0n st_entry) (d_id d))) + acc) 0 st_entry = 0).
  { rewrite (deficit_sum (winners_at S0n st_entry) st_entry).
    rewrite <- total_stake_as_fold_right.
    rewrite (wincount_sum_eq_length st_entry (winners_at S0n st_entry) Hnd
               (fun a Ha => winners_at_in_ids S0n st_entry a Hwf Ha)).
    rewrite (winners_at_length S0n st_entry Hwf).
    rewrite <- HS0def. rewrite HS0n. lia. }
  (* (4) hence each deficit is zero. *)
  pose proof (forall_nonneg_sum_zero
                (fun d => d_stake d - Z.of_nat (count_occ Nat.eq_dec
                            (winners_at S0n st_entry) (d_id d)))
                st_entry Hnn Hsum0) as Hzero.
  rewrite Forall_forall in Hzero.
  (* (5) conclude: credit returns to 0 for the requested id. *)
  intros i Hi.
  apply in_map_iff in Hi. destruct Hi as [d [Hd_id Hd_in]].
  subst i.
  rewrite (Hcred d Hd_in).
  pose proof (Hzero d Hd_in) as Hz. cbn beta in Hz.
  rewrite Hz. ring.
Qed.

(* =========================================================================
   ORBIT PERIODICITY AT THE REDUCED PERIOD  R = S0 / gcd_i s_i  (LaTeX P5).

   Strengthens [orbit_periodic_at_total_stake] (period S0) to the REDUCED
   period [reduced_period st] = total_stake st / gcd(stakes).  Since g | S0,
   we have R | S0, so this refines the coarser S0-period; the two coincide
   when the stakes are coprime (g = 1, the generic mainnet case).

   NOTE on notation (LaTeX <-> Rocq).  Both sides agree: B = blocks-per-cycle
   (the Section variable [B]) and R = orbit period = S / gcd_i s_i (LaTeX
   Notation "Orbit period").  The orbit period is the derived function
   [reduced_period] below (= LaTeX R).  The period must be a function of the
   state (it depends on the stakes), not a Section constant.

   Proof: a free corollary of the proven [credit_lower_bound], exactly as for
   the S0-period — c_i(R) = R*s_i - k_i*S0 = S0*(s_i/g - k_i) is a multiple of
   S0, > -S0 by the lower bound (hence >= 0), and sums to 0; so each = 0.
   ========================================================================= *)

Definition pgcd_stakes (st : state) : Z :=
  fold_right (fun d g => Z.gcd (d_stake d) g) 0 st.

Definition reduced_period (st : state) : Z :=
  total_stake st / pgcd_stakes st.

(* g divides every stake in the list. *)
Lemma pgcd_divides_stake : forall st d,
  In d st -> (pgcd_stakes st | d_stake d).
Proof.
  induction st as [|d0 st' IH]; intros d Hin; [inversion Hin|].
  cbn [pgcd_stakes]. destruct Hin as [->|Hin].
  - apply Z.gcd_divide_l.
  - apply (Z.divide_trans _ (pgcd_stakes st')); [apply Z.gcd_divide_r|].
    apply IH; exact Hin.
Qed.

(* g divides the total stake. *)
Lemma pgcd_divides_total : forall st, (pgcd_stakes st | total_stake st).
Proof.
  induction st as [|d st' IH].
  - rewrite total_stake_nil. apply Z.divide_0_r.
  - rewrite total_stake_cons. cbn [pgcd_stakes].
    apply Z.divide_add_r; [apply Z.gcd_divide_l|].
    apply (Z.divide_trans _ (pgcd_stakes st')); [apply Z.gcd_divide_r|exact IH].
Qed.

Lemma pgcd_stakes_nonneg : forall st, 0 <= pgcd_stakes st.
Proof.
  induction st as [|d st' IH]; [cbn; lia|].
  cbn [pgcd_stakes]. apply Z.gcd_nonneg.
Qed.

Lemma pgcd_stakes_pos : forall st, total_stake st > 0 -> pgcd_stakes st > 0.
Proof.
  intros st Hpos. pose proof (pgcd_stakes_nonneg st) as Hnn.
  destruct (pgcd_divides_total st) as [q Hq].
  destruct (Z.eq_dec (pgcd_stakes st) 0) as [Hz|Hnz].
  - rewrite Hz, Z.mul_0_r in Hq. lia.
  - lia.
Qed.

Lemma reduced_period_pos : forall st, total_stake st > 0 -> reduced_period st > 0.
Proof.
  intros st Hpos. pose proof (pgcd_stakes_pos st Hpos) as Hg.
  destruct (pgcd_divides_total st) as [qS HqS].
  unfold reduced_period. rewrite HqS, (Z.div_mul qS (pgcd_stakes st)) by lia.
  nia.
Qed.

(* Key rearrangement: (S0/g)*s_i = S0*(s_i/g), using g | s_i and g | S0. *)
Lemma reduced_period_times_stake : forall st d,
  total_stake st > 0 -> In d st ->
  reduced_period st * d_stake d = total_stake st * (d_stake d / pgcd_stakes st).
Proof.
  intros st d Hpos Hin.
  pose proof (pgcd_stakes_pos st Hpos) as Hg.
  destruct (pgcd_divides_total st) as [qS HqS].
  destruct (pgcd_divides_stake st d Hin) as [qd Hqd].
  unfold reduced_period. rewrite HqS, Hqd.
  rewrite (Z.div_mul qS (pgcd_stakes st)) by lia.
  rewrite (Z.div_mul qd (pgcd_stakes st)) by lia.
  ring.
Qed.

(* Sum commutes with division by g when g divides every summand. *)
Lemma sum_div_distrib : forall g L,
  g > 0 -> (forall d, In d L -> (g | d_stake d)) ->
  fold_right (fun d acc => d_stake d / g + acc) 0 L
  = (fold_right (fun d acc => d_stake d + acc) 0 L) / g.
Proof.
  intros g L Hg. induction L as [|d L' IH]; intros Hdiv.
  - cbn. reflexivity.
  - cbn [fold_right].
    rewrite IH by (intros d0 Hd0; apply Hdiv; right; exact Hd0).
    destruct (Hdiv d (or_introl eq_refl)) as [q Hq].
    rewrite Hq, (Z.div_mul q g) by lia.
    rewrite (Z.div_add_l q g (fold_right (fun d0 acc => d_stake d0 + acc) 0 L'))
      by lia.
    reflexivity.
Qed.

(* deficit_sum for a general per-delegate value [q] (deficit_sum is hardcoded
   to [d_stake]; here we need it for [d_stake d / g]). *)
Lemma gen_deficit_sum :
  forall (q : delegate_state -> Z) (W : list delegate) (st : state),
  fold_right (fun d acc =>
    (q d - Z.of_nat (count_occ Nat.eq_dec W (d_id d))) + acc) 0 st
  = fold_right (fun d acc => q d + acc) 0 st
    - Z.of_nat (fold_right (fun d acc =>
        (count_occ Nat.eq_dec W (d_id d) + acc)%nat) 0%nat st).
Proof.
  intros q W st. induction st as [|d st' IH]; [cbn; lia|].
  cbn [fold_right]. rewrite IH, Nat2Z.inj_add. lia.
Qed.

Theorem orbit_periodic_at_reduced_period :
  forall st_entry,
  is_valid_cycle_entry st_entry ->
  (forall d, In d st_entry -> d_credit d = 0) ->
  forall i,
  In i (map d_id st_entry) ->
  lookup_credit
    (state_at_step (Z.to_nat (reduced_period st_entry)) st_entry) i = 0.
Proof.
  intros st_entry Hentry Hclean.
  pose proof (is_valid_cycle_entry_wf _ Hentry) as Hwf.
  assert (Hnd : NoDup (map d_id st_entry))
    by (destruct Hwf as [_ [H _]]; exact H).
  assert (Htot_pos : total_stake st_entry > 0)
    by (destruct Hwf as [_ [_ H]]; exact H).
  pose proof (pgcd_stakes_pos st_entry Htot_pos) as Hg.
  remember (total_stake st_entry) as S0 eqn:HS0def.
  remember (reduced_period st_entry) as Rr eqn:HRrdef.
  remember (Z.to_nat Rr) as Rn eqn:HRndef.
  assert (HRr_pos : Rr > 0)
    by (rewrite HRrdef; apply reduced_period_pos; lia).
  assert (HRn : Z.of_nat Rn = Rr)
    by (rewrite HRndef, Z2Nat.id by lia; reflexivity).
  (* (1) per-delegate credit identity at the reduced period. *)
  assert (Hcred : forall d, In d st_entry ->
            lookup_credit (state_at_step Rn st_entry) (d_id d)
            = S0 * (d_stake d / pgcd_stakes st_entry
                    - Z.of_nat (count_occ Nat.eq_dec
                                  (winners_at Rn st_entry) (d_id d)))).
  { intros d Hd.
    pose proof (nemkovych_structural_relation Rn st_entry (d_id d) Hwf) as Hnem.
    rewrite (lookup_credit_eq _ _ _ Hwf Hd eq_refl) in Hnem.
    rewrite (Hclean d Hd) in Hnem.
    rewrite (lookup_stake_eq _ _ _ Hwf Hd eq_refl) in Hnem.
    rewrite HRn, <- HS0def in Hnem.
    pose proof (reduced_period_times_stake st_entry d ltac:(lia) Hd) as Hrt.
    rewrite <- HRrdef, <- HS0def in Hrt.
    rewrite Hnem, Hrt. ring. }
  (* (2) every deficit s_i/g - k_i is nonnegative, via the lower bound. *)
  assert (Hnn : Forall (fun d => 0 <= d_stake d / pgcd_stakes st_entry
                  - Z.of_nat (count_occ Nat.eq_dec
                       (winners_at Rn st_entry) (d_id d))) st_entry).
  { apply Forall_forall. intros d Hd.
    assert (Hin_R : In (d_id d) (map d_id (state_at_step Rn st_entry))).
    { rewrite (state_at_step_preserves_d_ids Rn st_entry Hwf).
      apply in_map; exact Hd. }
    apply in_map_iff in Hin_R. destruct Hin_R as [dR [HdR_id HdR_in]].
    assert (Hwf_R : wf_state (state_at_step Rn st_entry))
      by (apply state_at_step_preserves_wf; exact Hwf).
    pose proof (credit_lower_bound _
                  (state_at_step_valid Rn st_entry Hentry)) as Hlow.
    rewrite Forall_forall in Hlow.
    pose proof (Hlow dR HdR_in) as HdR_low.
    rewrite (state_at_step_preserves_total_stake Rn st_entry Hwf) in HdR_low.
    rewrite <- HS0def in HdR_low.
    rewrite <- (lookup_credit_eq _ _ _ Hwf_R HdR_in eq_refl) in HdR_low.
    rewrite HdR_id, (Hcred d Hd) in HdR_low.
    nia. }
  (* (3) the deficit total is zero (Σ s_i/g = R = Σ wins). *)
  assert (Hsum0 : fold_right (fun d acc =>
            (d_stake d / pgcd_stakes st_entry
             - Z.of_nat (count_occ Nat.eq_dec
                 (winners_at Rn st_entry) (d_id d))) + acc) 0 st_entry = 0).
  { rewrite (gen_deficit_sum (fun d => d_stake d / pgcd_stakes st_entry)
               (winners_at Rn st_entry) st_entry).
    rewrite (sum_div_distrib (pgcd_stakes st_entry) st_entry Hg
               (fun d Hd => pgcd_divides_stake st_entry d Hd)).
    rewrite <- total_stake_as_fold_right.
    rewrite (wincount_sum_eq_length st_entry (winners_at Rn st_entry) Hnd
               (fun a Ha => winners_at_in_ids Rn st_entry a Hwf Ha)).
    rewrite (winners_at_length Rn st_entry Hwf).
    replace (total_stake st_entry / pgcd_stakes st_entry) with Rr
      by (rewrite HRrdef; unfold reduced_period; reflexivity).
    rewrite HRn. lia. }
  (* (4) hence each deficit is zero; (5) conclude credit = 0. *)
  pose proof (forall_nonneg_sum_zero
                (fun d => d_stake d / pgcd_stakes st_entry
                   - Z.of_nat (count_occ Nat.eq_dec
                       (winners_at Rn st_entry) (d_id d)))
                st_entry Hnn Hsum0) as Hzero.
  rewrite Forall_forall in Hzero.
  intros i Hi.
  apply in_map_iff in Hi. destruct Hi as [d [Hd_id Hd_in]]. subst i.
  rewrite (Hcred d Hd_in).
  pose proof (Hzero d Hd_in) as Hz. cbn beta in Hz.
  rewrite Hz. ring.
Qed.

(* C1 — exact proportionality over one period (LaTeX Corollary cor:exact-prop).
   Over a full period R = S0/gcd the selection count of i is EXACTLY s_i/gcd
   (deviation 0).  Direct corollary of [orbit_periodic_at_reduced_period]
   (credit returns to 0) + Nemkovych + the [reduced_period_times_stake]
   rearrangement: from c_i(R) = 0 = R*s_i - k_i*S0 and R*s_i = S0*(s_i/gcd),
   cancel S0 > 0 to get k_i = s_i/gcd. *)
Corollary selected_count_exact_over_period :
  forall st_entry,
  is_valid_cycle_entry st_entry ->
  (forall d, In d st_entry -> d_credit d = 0) ->
  forall d, In d st_entry ->
  Z.of_nat (count_occ Nat.eq_dec
              (winners_at (Z.to_nat (reduced_period st_entry)) st_entry) (d_id d))
  = d_stake d / pgcd_stakes st_entry.
Proof.
  intros st_entry Hentry Hclean d Hd.
  pose proof (is_valid_cycle_entry_wf _ Hentry) as Hwf.
  assert (Htot_pos : total_stake st_entry > 0)
    by (destruct Hwf as [_ [_ H]]; exact H).
  pose proof (orbit_periodic_at_reduced_period st_entry Hentry Hclean (d_id d)
                (in_map d_id st_entry d Hd)) as Hzero.
  pose proof (nemkovych_structural_relation
                (Z.to_nat (reduced_period st_entry)) st_entry (d_id d) Hwf) as Hnem.
  rewrite (lookup_credit_eq _ _ _ Hwf Hd eq_refl) in Hnem.
  rewrite (Hclean d Hd) in Hnem.
  rewrite (lookup_stake_eq _ _ _ Hwf Hd eq_refl) in Hnem.
  rewrite Hzero in Hnem.
  assert (HRn : Z.of_nat (Z.to_nat (reduced_period st_entry))
                = reduced_period st_entry).
  { pose proof (reduced_period_pos st_entry Htot_pos) as Hp.
    rewrite Z2Nat.id by lia. reflexivity. }
  rewrite HRn in Hnem.
  rewrite (reduced_period_times_stake st_entry d Htot_pos Hd) in Hnem.
  assert (Hq : total_stake st_entry
                 * (d_stake d / pgcd_stakes st_entry
                    - Z.of_nat (count_occ Nat.eq_dec
                        (winners_at (Z.to_nat (reduced_period st_entry)) st_entry)
                        (d_id d))) = 0) by nia.
  apply Zmult_integral in Hq. destruct Hq as [H|H]; lia.
Qed.

(* === Reachability hypothesis: no consecutive selection of the same
   delegate ===

   STATUS: explicit Section [Hypothesis] of [P3_dispersion] (research-
   grade structural-reachability claim, analogous to the uniform-D
   [credit_bound] Hypothesis above; see DIVERGENCE_FINDINGS.md §F-03).

   Claim.  Under [is_valid_cycle_entry st_entry] (which carries
   [max_stake_third_bound] : 3·s_d ≤ S for every delegate), the
   precomputed selection sequence cannot have two equal consecutive
   entries — i.e. the Hypothesis is strictly stronger than the LaTeX
   P3 conclusion (which says only that consecutive repeats imply
   `3·s_i ≥ S`).  Under [max_stake_third_bound] the LaTeX P3
   conclusion is satisfiable only at the equality corner `3·s_i = S`;
   on mainnet (top baker ~10% of S0), this corner is never realised.

   Why a Hypothesis.  P3's proof requires bracket-aware multi-case
   analysis (winner-argmax at level + level+1 combined with bracket
   transitions on the winner's credit) that the algebraic system
   alone cannot reduce uniformly in D.  The simple analytical bound
   from winner-argmax + sum-zero gives `s_i > S/(2·D)`, which for
   D ≥ 3 is weaker than `S/3` and so doesn't contradict
   [max_stake_third_bound].  D-stratification (proving D = 2 then
   D ≥ 3 separately) is explicitly forbidden per
   feedback_d_stratification_non_converging.  The empirical sweep
   under [max_stake_third_bound] (~358K reachable runs from the
   credit_bound chain) shows no consecutive selections in any
   trace.

   Tezos protocol rationale.  Tenderbake's safety bound requires
   `max stake < S/3`; [max_stake_third_bound] uses `≤` for ease of
   `lia`-arithmetic but the corner `3·s = S` doesn't manifest on
   mainnet.  The hypothesis formalises the reachability consequence
   of the protocol's BFT [< 1/3] invariant.

   See findings/DIVERGENCE_FINDINGS.md §F-03 for the operational
   justification and the historical record of attempted proofs. *)
Hypothesis no_consecutive_repeats :
  forall st_entry,
  is_valid_cycle_entry st_entry ->
  forall level i,
  0 <= level <= B - 2 ->
  nth_error (selected_of st_entry) (Z.to_nat level) = Some i ->
  nth_error (selected_of st_entry) (Z.to_nat (level + 1)) = Some i ->
  False.

(* Theorem 4.3 — P3: Temporal dispersion.

   LaTeX: ∀ ℓ ∈ {0, …, B - 2}, if Selected(ℓ) = Selected(ℓ + 1) = i,
   then s_i ≥ S/3.

   Proof: under [max_stake_third_bound] (carried by
   [is_valid_cycle_entry]), the conclusion `3·s_i ≥ S` is
   unsatisfiable, so the claim reduces to "consecutive selection is
   impossible" — which is the [no_consecutive_repeats] Section
   Hypothesis. *)
Theorem P3_dispersion :
  forall st_entry,
  is_valid_cycle_entry st_entry ->
  forall level i,
  0 <= level <= B - 2 ->
  nth_error (selected_of st_entry) (Z.to_nat level) = Some i ->
  nth_error (selected_of st_entry) (Z.to_nat (level + 1)) = Some i ->
  3 * lookup_stake st_entry i >= total_stake st_entry.
Proof.
  intros st_entry Hentry level i Hlvl Hsel_level Hsel_level1.
  exfalso.
  eapply no_consecutive_repeats; eauto.
Qed.

End SWRRSpec.
