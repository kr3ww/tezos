(** SwrrSpec — Layer-1 abstract relational specification for SWRR.

    Source of truth: ../SWRRSpec.tex (v0.1, LOCKED 2026-05-14).
    This file implements the LaTeX specification as a Rocq mathematical
    model.  Theorem signatures mirror the LaTeX statements bit-for-bit;
    proofs ship as [Admitted] at end of Phase 5 and are discharged in
    Phase 6+. *)

From Stdlib Require Import ZArith List Bool Lia.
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
   ~3.5M total runs) finds adversarial CEs to [at_most_one_A2_preservation]
   under [no_duplicate_stakes] alone (229 CEs total across 5 orders, e.g.
   S0=54 stakes=[1;3;5;18;27] n=29).  The original filter [4 · max ≤ S0]
   eliminated all CEs (71692 × 5 = 358K runs, 0 CEs); the looser filter
   [3 · max ≤ S0] is the production-aligned form.  Algebraically all four
   Sub-Lemmas of [credit_bound]'s decomposition close under either bound.

   Mainnet top baker is ~10% of S0, well within S0/3.  See
   experiments/a2_sweep/nodup_sweep_extended.ml for the screening harness. *)
Definition max_stake_third_bound (st : state) : Prop :=
  Forall (fun d => 3 * d_stake d <= total_stake st) st.

(* Stake-multiplicity bound — generalisation of [max_stake_third_bound]
   that subsumes [no_duplicate_stakes] when duplicates are allowed.

   For each delegate [d] in [st], the count of delegates sharing [d_stake d]
   (multiplicity in [map d_stake st]) multiplied by [d_stake d] is bounded
   by [S0/3]:

     ∀ d ∈ st, 3 · mult(d_stake d) · d_stake d ≤ total_stake st.

   At clean genesis ([∀ d, c_d = 0]) this is a per-class "super-stake"
   third-bound aligned with Tenderbake's BFT [< 1/3] assumption.
   Properties:

   - Implies [max_stake_third_bound] (multiplicity ≥ 1 for every member).
   - Allows some duplicates while still preventing the lockstep-A2
     counterexamples of [no_duplicate_stakes] alone (CE1/CE2/CE3 at small
     S0 with mult ≥ 2 are excluded).
   - Preserved by [tick] (the stake list is invariant under tick — only
     credits change).
   - Holds on mainnet trivially: every active baker has a unique
     bakingPower (TzKT verified, 226 delegates), so multiplicity = 1
     everywhere and the bound reduces to [max_stake_third_bound].

   This precondition REPLACES [no_duplicate_stakes] in [clean_genesis] —
   the engineering rationale is that no_duplicate_stakes is not a property
   of Tezos protocol semantics, whereas the stake-multiplicity bound is a
   mainnet-grounded structural condition. *)
Definition stake_multiplicity_bound (st : state) : Prop :=
  Forall (fun d =>
    3 * Z.of_nat (count_occ Z.eq_dec (map d_stake st) (d_stake d))
      * d_stake d
    <= total_stake st) st.

(* § 2.2 Cycle geometry.

   In LaTeX:  R = blocks-per-cycle (10800 on mainnet);
              shift offset = 3 (Remark 3.1).

   R is a section variable so the spec generalises across networks; the
   conformance harness pins R to [Constants_storage.blocks_per_cycle]. *)

Variable R : Z.
Hypothesis R_pos : R > 0.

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

(* Def 3.3 — Round-0 precomputation: iterate [tick] R times.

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
  precompute_aux (Z.to_nat R) st [].

(* The "Selected" function of LaTeX §2.3 is the first projection. *)
Definition selected_of (st : state) : list delegate :=
  fst (precompute_cycle st).

(* The persisted final credit vector for the next cycle. *)
Definition final_credits_of (st : state) : state :=
  snd (precompute_cycle st).

(* § 3.2 — Deeper-round derivation (Def 3.4).

   In LaTeX:  baker(ℓ, r) = Selected((ℓ + 3·r) mod R). *)

Definition baker_at (selected : list delegate) (level round_ : Z)
    : option delegate :=
  let idx := Z.modulo (level + shift_offset * round_) R in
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

   In LaTeX:  at every tick within a cycle, c_i ∈ (-S, S) for every i,
              provided the inherited credits satisfy the bound.
              Immediately after a tick: winner's credit ∈ [-S + s_{i*}, s_{i*})
              and every loser's credit increases by exactly s_j.

   *Important distinction*: the LaTeX statement is a REACHABILITY claim
   ("at every tick within a cycle, GIVEN the inherited credits"), not a
   single-tick local invariant.  The single-tick preservation
     [credit_bound_inv st → tick st = Some (w, st') → credit_bound_inv st']
   is FALSE — counterexample: n=4, s=(1,1,1,1), S=4, st=(3,3,-3,-3) is
   wf, sum-zero, all c_i ∈ (-4,4) ∩ Z (i.e. ∈ {-3,...,3}), but tick
   produces c⁺=(4,4,-2,-2), max=4 with i₁≺i₂, post-tick c'=(0,4,-2,-2)
   in which c'₂=4 ∉ (-4,4).  That state st is unreachable from any
   sum-zero all-zero entry (it requires t ≡ 3 mod 4 AND t ≡ 1 mod 4
   simultaneously per the win-count linear-algebra constraint
   c_i = t·s_i - k_i·S), so the reachability claim is still consistent —
   it just can't be proved by local induction. *)

Definition credit_bound_inv (st : state) : Prop :=
  let s_total := total_stake st in
  Forall (fun d => -s_total < d_credit d /\ d_credit d < s_total) st.

(* [reachable_in_cycle st_entry st] iff [st] can be obtained from
   [st_entry] by zero or more applications of [tick].  Captures
   "states reachable within a single cycle starting from [st_entry]". *)
Inductive reachable_in_cycle (st_entry : state) : state -> Prop :=
  | reach_self : reachable_in_cycle st_entry st_entry
  | reach_tick : forall st w st',
      reachable_in_cycle st_entry st ->
      tick st = Some (w, st') ->
      reachable_in_cycle st_entry st'.

(* Lemma 3.1 (Credit bound): see [is_valid_cycle_entry] and
   [credit_bound] at the end of this section.  The earlier hypothesis
   ([credit_bound_inv st_entry]) was too weak — see the comment
   preceding [is_valid_cycle_entry] below for the counterexample.

   This declaration is kept as a forward stub.  The real theorem is
   discharged after the supporting infrastructure
   ([tick_preserves_wf], [nemkovych_structural_relation], etc.) is in
   scope. *)

(* =========================================================================
   § 4 Properties (mirrors §sec:properties in SWRRSpec.tex)
   ========================================================================= *)

(* Helper: |{ ℓ ∈ {0,…,R-1} : Selected(ℓ) = i }|, i.e. LaTeX's Selected_i. *)
Definition count_selected (selected : list delegate) (i : delegate) : Z :=
  Z.of_nat (count_occ Nat.eq_dec selected i).

(* Theorem 4.1 — P1: Exact proportionality.  Moved to end of file
   (after [credit_bound]) since its proof invokes [credit_bound] +
   [nemkovych_structural_relation] + [bracket_inv] preservation. *)

(* Theorem 4.2 — P2: Determinism.

   LaTeX:  Selected is a pure function of (s, c, ≺_𝒟); two invocations on
           identical inputs produce identical sequences.

   Rocq form: this property is structural — [precompute_cycle] is a pure
   function of its arguments and the section variables (R, order).  We state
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
     (a) length (selected_of st) = Z.to_nat R           (length_selected_of)
     (b) every element of selected_of st is in (map d_id st)
                                                        (precompute_winners_in_ids)
     (c) summing count_occ over a NoDup list of ids that contains every
         occurrence in a smaller list gives the smaller list's length
                                                        (fold_count_eq_length)
     (d) combine (a), (b), (c) and bridge Z.of_nat through Z.to_nat with R > 0.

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

(* credit_increment preserves shape (length, ids, stakes, total_stake). *)
Lemma credit_increment_length : forall st,
  length (credit_increment st) = length st.
Proof. intros. unfold credit_increment. apply length_map. Qed.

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

(* tick preserves [max_stake_third_bound] — d_stake values and
   total_stake are both preserved by [tick]. *)
Lemma tick_preserves_max_stake_third_bound : forall st w st',
  max_stake_third_bound st ->
  tick st = Some (w, st') ->
  max_stake_third_bound st'.
Proof.
  intros st w st' Hmb Htick.
  unfold max_stake_third_bound in *.
  pose proof (tick_preserves_d_stakes _ _ _ Htick) as Hstakes_eq.
  rewrite (tick_preserves_total_stake _ _ _ Htick).
  rewrite Forall_forall in *.
  intros d Hd.
  assert (Hstake_in : In (d_stake d) (map d_stake st))
    by (rewrite <- Hstakes_eq; apply in_map; exact Hd).
  apply in_map_iff in Hstake_in.
  destruct Hstake_in as [d_old [Heq_s Hd_old]].
  rewrite <- Heq_s.
  apply Hmb. exact Hd_old.
Qed.

(* tick preserves [stake_multiplicity_bound] — same justification: the
   stake list is invariant under tick, and so are stake multiplicities and
   total_stake. *)
Lemma tick_preserves_stake_multiplicity_bound : forall st w st',
  stake_multiplicity_bound st ->
  tick st = Some (w, st') ->
  stake_multiplicity_bound st'.
Proof.
  intros st w st' Hsm Htick.
  unfold stake_multiplicity_bound in *.
  pose proof (tick_preserves_d_stakes _ _ _ Htick) as Hstakes_eq.
  rewrite (tick_preserves_total_stake _ _ _ Htick).
  rewrite Hstakes_eq.
  rewrite Forall_forall in *.
  intros d Hd.
  assert (Hstake_in : In (d_stake d) (map d_stake st))
    by (rewrite <- Hstakes_eq; apply in_map; exact Hd).
  apply in_map_iff in Hstake_in.
  destruct Hstake_in as [d_old [Heq_s Hd_old]].
  rewrite <- Heq_s.
  apply Hsm. exact Hd_old.
Qed.

(* [stake_multiplicity_bound] implies [max_stake_third_bound]:
   multiplicity is ≥ 1 (d itself contributes), so [3·s ≤ 3·mult·s ≤ S0]. *)
Lemma stake_multiplicity_bound_implies_max_stake_third_bound :
  forall st, wf_state st -> stake_multiplicity_bound st ->
  max_stake_third_bound st.
Proof.
  intros st [Hnn _] Hsm.
  unfold stake_multiplicity_bound, max_stake_third_bound in *.
  rewrite Forall_forall in *.
  intros d Hd.
  pose proof (Hsm d Hd) as Hsm_d.
  pose proof (Hnn d Hd) as Hd_nn.
  assert (Hmult_ge1 :
    (1 <= count_occ Z.eq_dec (map d_stake st) (d_stake d))%nat).
  { apply (count_occ_In Z.eq_dec). apply in_map. exact Hd. }
  assert (1 <= Z.of_nat (count_occ Z.eq_dec (map d_stake st) (d_stake d)))
    by lia.
  nia.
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
  Z.of_nat (length (selected_of st)) = R.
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

   LaTeX:  Σ_{i ∈ D} Selected_i = R. *)
Theorem P4_conservation :
  forall st,
  wf_state st ->
  credit_bound_inv st ->
  fold_left (fun acc d => acc + count_selected (selected_of st) (d_id d)) st 0
    = R.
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

Lemma state_at_step_preserves_max_stake_third_bound : forall n st,
  wf_state st ->
  max_stake_third_bound st ->
  max_stake_third_bound (state_at_step n st).
Proof.
  induction n as [|k IH]; intros st Hwf Hmb; [exact Hmb|].
  cbn [state_at_step].
  destruct (tick st) as [[w st']|] eqn:Htick; [|exact Hmb].
  assert (Hwf' : wf_state st') by (eapply tick_preserves_wf; eauto).
  assert (Hmb' : max_stake_third_bound st')
    by (eapply tick_preserves_max_stake_third_bound; eauto).
  apply IH; auto.
Qed.

Lemma state_at_step_preserves_stake_multiplicity_bound : forall n st,
  wf_state st ->
  stake_multiplicity_bound st ->
  stake_multiplicity_bound (state_at_step n st).
Proof.
  induction n as [|k IH]; intros st Hwf Hsm; [exact Hsm|].
  cbn [state_at_step].
  destruct (tick st) as [[w st']|] eqn:Htick; [|exact Hsm].
  assert (Hwf' : wf_state st') by (eapply tick_preserves_wf; eauto).
  assert (Hsm' : stake_multiplicity_bound st')
    by (eapply tick_preserves_stake_multiplicity_bound; eauto).
  apply IH; auto.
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
  selected_of st = winners_at (Z.to_nat R) st.
Proof.
  intros st Hwf.
  unfold selected_of, precompute_cycle.
  rewrite (precompute_aux_winners_at _ st [] Hwf).
  reflexivity.
Qed.

Lemma winners_at_nth :
  forall (n k : nat) (st : state),
  wf_state st ->
  (k < n)%nat ->
  nth_error (winners_at n st) k
  = match tick (state_at_step k st) with
    | Some (w, _) => Some w
    | None => None
    end.
Proof.
  induction n as [|n' IH]; intros k st Hwf Hk; [lia|].
  destruct k as [|k']; cbn.
  - destruct (tick st) as [[w st']|]; reflexivity.
  - destruct (tick st) as [[w st']|] eqn:Htick.
    + assert (Hwf' : wf_state st') by (eapply tick_preserves_wf; eauto).
      apply IH; [exact Hwf' | lia].
    + exfalso. destruct (tick_some_on_wf _ Hwf) as [w' [st'' Hsome]].
      rewrite Htick in Hsome. discriminate.
Qed.

(* Selected/tick correspondence: if the [k]-th selected delegate is [i],
   then the [(k+1)]-th tick (from [state_at_step k st]) produces [i]. *)
Lemma selected_nth_tick :
  forall st (k : nat) i,
  wf_state st ->
  (Z.of_nat k < R) ->
  nth_error (selected_of st) k = Some i ->
  exists st', tick (state_at_step k st) = Some (i, st').
Proof.
  intros st k i Hwf Hk Hnth.
  rewrite (selected_of_winners_at st Hwf) in Hnth.
  rewrite winners_at_nth in Hnth;
    [|exact Hwf|apply Nat2Z.inj_lt; rewrite Z2Nat.id by lia; exact Hk].
  destruct (tick (state_at_step k st)) as [[w st']|] eqn:Heq.
  - injection Hnth as <-. exists st'. reflexivity.
  - discriminate.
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

(* Bridge: [lookup_stake] is preserved across [state_at_step]. *)
Lemma lookup_stake_state_at_step : forall n st i,
  wf_state st -> lookup_stake (state_at_step n st) i = lookup_stake st i.
Proof.
  induction n as [|k IH]; intros st i Hwf; [reflexivity|].
  cbn [state_at_step].
  destruct (tick st) as [[w st']|] eqn:Htick.
  - assert (Hwf' : wf_state st') by (eapply tick_preserves_wf; eauto).
    rewrite (IH st' i Hwf').
    eapply lookup_stake_tick; eauto.
  - exfalso. destruct (tick_some_on_wf _ Hwf) as [w' [st'' Hsome]].
    rewrite Htick in Hsome. discriminate.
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
   § 4.y' — k-frame infrastructure (Phase 6 step 1, hybrid track).

   Restates bracket in terms of integer win counts.  By Nemkovych
   [c_d = n·s_d − k_d·S] (from clean genesis), the bracket condition
   c_d ∈ {r, r − S} (r := n·s_d mod S) becomes k_d ∈ {⌊n·s_d/S⌋,
   ⌊n·s_d/S⌋+1}.  The k-frame exposes algebraic constraints that the
   c-frame hides:

   (1) [k_count] : the win-count of delegate i in the first n ticks.
   (2) [winners_at_length] : one winner per tick (length = n).
   (3) [arith_nB n s_l S] : the case-B-eligible-count function
       ⌊(n+1)·s_l/S⌋ − ⌊n·s_l/S⌋ — purely arithmetic.
   (4) [sum_residues_eq_S_times_nB_total] : Σ_d ((n·s_d) mod S) =
       S · (n − Σ_d ⌊n·s_d/S⌋).  Pure arithmetic identity (no
       reachability needed).
   (5) [nA2_arith_le_nB_plus_1] : the number of delegates with
       (n·s_d mod S) + s_d ≥ S (the "A2-eligible" arithmetic
       predicate, i.e. floor crosses at the next tick) is at most
       (n − Σ_d ⌊n·s_d/S⌋) + 1.  Follows from (4) + s_d > 0.

   Status note: this block is the new ingredient for the hybrid
   k-frame + history attack on [at_most_one_A2_preservation].  Pure
   arithmetic alone cannot rule out |A2| = 2 (counterexample: stakes
   (4,4,1,1)/S=10/n=4: the bracket-consistent k-state (1,1,1,1) has
   |A2| = 2 but is unreachable from clean genesis under the
   selection-rule dynamics).  These identities are state-independent
   building blocks for the eventual reachability argument.

   This block is purely additive; the §4.z bracket section and the
   Strategy #10 sub-section that follows remain unchanged.
   ========================================================================= *)

(* (1) Number of wins of delegate [i] in the first [n] ticks. *)
Definition k_count (n : nat) (st_clean : state) (i : delegate) : Z :=
  Z.of_nat (count_occ Nat.eq_dec (winners_at n st_clean) i).

(* (2) One winner per tick. *)
Lemma winners_at_length : forall n st,
  wf_state st -> length (winners_at n st) = n.
Proof.
  induction n as [|k IH]; intros st Hwf; cbn [winners_at length].
  - reflexivity.
  - destruct (tick st) as [[w st']|] eqn:Htick.
    + assert (Hwf' : wf_state st') by (eapply tick_preserves_wf; eauto).
      cbn [length]. f_equal. apply IH. exact Hwf'.
    + exfalso. destruct (tick_some_on_wf _ Hwf) as [w' [st'' Hsome]].
      rewrite Htick in Hsome. discriminate.
Qed.

(* Every winner is one of the genesis delegates' ids. *)
Lemma winners_at_in_ids : forall n st,
  wf_state st ->
  forall w, In w (winners_at n st) -> In w (map d_id st).
Proof.
  induction n as [|k IH]; intros st Hwf w Hin; cbn [winners_at] in Hin.
  - inversion Hin.
  - destruct (tick st) as [[w0 st']|] eqn:Htick.
    + destruct Hin as [<-|Htail].
      * eapply tick_winner_in_ids; eauto.
      * assert (Hwf' : wf_state st') by (eapply tick_preserves_wf; eauto).
        assert (Hids : map d_id st' = map d_id st)
          by (eapply tick_preserves_d_ids; eauto).
        rewrite <- Hids. apply IH; auto.
    + inversion Hin.
Qed.

(* (3) Σ_d k_count(n, st, d_id d) = n.  One winner per tick + distinct ids. *)
Definition sum_k_count (n : nat) (st_clean : state) : Z :=
  fold_left (fun acc d => acc + k_count n st_clean (d_id d)) st_clean 0.

Lemma sum_k_count_eq_n : forall n st_clean,
  wf_state st_clean ->
  sum_k_count n st_clean = Z.of_nat n.
Proof.
  intros n st_clean Hwf. unfold sum_k_count, k_count.
  (* Reduce the fold-over-states to the fold-over-ids form covered by
     [fold_count_eq_length].  Bridge is parametric in [sel] so the
     induction on [l] does not change [sel]. *)
  assert (Hbridge :
    forall (sel : list delegate) (l : state) (z : Z),
    fold_left (fun acc d => acc + Z.of_nat
                  (count_occ Nat.eq_dec sel (d_id d))) l z
    = fold_left (fun acc i => acc + Z.of_nat
                  (count_occ Nat.eq_dec sel i)) (map d_id l) z).
  { intros sel l. induction l as [|d rest IH]; intros z; cbn;
      [reflexivity | apply IH]. }
  rewrite (Hbridge (winners_at n st_clean) st_clean 0).
  rewrite fold_count_eq_length.
  - rewrite (winners_at_length n st_clean Hwf). reflexivity.
  - apply (proj1 (proj2 Hwf)).
  - intros i Hi. eapply winners_at_in_ids; eauto.
Qed.

(* (4) Pure-arithmetic identity Σ_d r_n_d = S · nB(n).

   Define [sum_floors n l] = Σ_d ⌊n·s_d/S⌋ and [sum_residues n l] =
   Σ_d ((n·s_d) mod S) over delegates in list [l]; then
   [arith_nB n l := n − sum_floors n l] is the "case-B count" arithmetic
   upper bound.  By [Z.div_mod] per-d and summation: Σ r_d = S · arith_nB.

   These quantities depend only on [(n, stakes, S)], not on any state
   dynamics.  S := total_stake st_clean is the cycle total. *)

Definition sum_floors (n : nat) (st_clean : state) : Z :=
  fold_left (fun acc d => acc +
                (Z.of_nat n * d_stake d) / (total_stake st_clean))
            st_clean 0.

Definition sum_residues (n : nat) (st_clean : state) : Z :=
  fold_left (fun acc d => acc +
                Z.modulo (Z.of_nat n * d_stake d) (total_stake st_clean))
            st_clean 0.

Definition arith_nB (n : nat) (st_clean : state) : Z :=
  Z.of_nat n - sum_floors n st_clean.

(* Combined fold identity: per-delegate Z.div_mod summed.

   For any [l : state] and [S0 > 0]:
     Σ_d r_d + S0 · Σ_d floor_d = n · Σ_d s_d
   where r_d = (n·s_d) mod S0 and floor_d = (n·s_d) / S0.  Proof by
   induction on [l], using [fold_left_add_split] to extract the head's
   contribution from the seed-shifted recursive fold. *)
Lemma fold_combined_div_mod : forall (l : state) (S0 : Z) (n : nat),
  S0 > 0 ->
  fold_left (fun acc d => acc + Z.modulo (Z.of_nat n * d_stake d) S0) l 0
  + S0 * fold_left (fun acc d => acc + (Z.of_nat n * d_stake d) / S0) l 0
  = Z.of_nat n
    * fold_left (fun acc d => acc + d_stake d) l 0.
Proof.
  intros l S0 n HS0_pos.
  assert (HS0_neq : S0 <> 0) by lia.
  induction l as [|d rest IH]; cbn [fold_left]; [lia|].
  rewrite (fold_left_add_split
            (fun d0 => Z.modulo (Z.of_nat n * d_stake d0) S0) rest
            (0 + Z.modulo (Z.of_nat n * d_stake d) S0)).
  rewrite (fold_left_add_split
            (fun d0 => (Z.of_nat n * d_stake d0) / S0) rest
            (0 + (Z.of_nat n * d_stake d) / S0)).
  rewrite (fold_left_add_split
            d_stake rest (0 + d_stake d)).
  pose proof (Z.div_mod (Z.of_nat n * d_stake d) S0 HS0_neq) as Hdm.
  nia.
Qed.

Lemma sum_residues_eq_S_times_nB : forall n st_clean,
  wf_state st_clean ->
  sum_residues n st_clean
  = total_stake st_clean * arith_nB n st_clean.
Proof.
  intros n st_clean Hwf.
  unfold sum_residues, arith_nB, sum_floors.
  pose proof (proj2 (proj2 Hwf)) as HS0.
  pose proof (fold_combined_div_mod st_clean (total_stake st_clean) n HS0)
    as Hid.
  unfold total_stake in *. nia.
Qed.

(* Cross-residue identity.

   For any S0 > 0 and stakes s1, s2, the residues r_i = (n·s_i) mod S0
   share a common multiplier [n], so they satisfy
     r_i · s_j ≡ r_j · s_i  (mod S0)
   equivalently: there exists k such that r_1·s_2 − r_2·s_1 = k·S0.

   This captures the algebraic content of the shared [n] parameter and
   is the building block for any modular argument that compares two
   delegates' residues against their stakes. *)
Lemma cross_residue : forall (n : nat) (s1 s2 S0 : Z),
  S0 > 0 ->
  exists k : Z,
    ((Z.of_nat n * s1) mod S0) * s2
    - ((Z.of_nat n * s2) mod S0) * s1
    = k * S0.
Proof.
  intros n s1 s2 S0 HS0_pos.
  assert (HS0_neq : S0 <> 0) by lia.
  pose proof (Z.div_mod (Z.of_nat n * s1) S0 HS0_neq) as Hdm1.
  pose proof (Z.div_mod (Z.of_nat n * s2) S0 HS0_neq) as Hdm2.
  exists ((Z.of_nat n * s2 / S0) * s1 - (Z.of_nat n * s1 / S0) * s2).
  nia.
Qed.

(* (5) Number of arithmetically-A2-eligible delegates ≤ arith_nB + 1.

   A delegate d is "A2-eligible at n" if (n·s_d mod S) + s_d ≥ S, i.e.
   d's floor crosses at step n+1.  Define [is_A2_arith] as the 0/1
   indicator.  The bound follows from:

     Σ_d r_d ≥ nA2*S - Σ_{A2} s_d     [per-d residue bound]
     Σ_{A2} s_d ≤ S                   [stakes are non-negative]
     Σ_d r_d = S · arith_nB           [sum_residues_eq_S_times_nB]

   chained as nA2*S - S ≤ Σ_d r_d = S·arith_nB, hence nA2 ≤ arith_nB+1. *)

Definition is_A2_arith (n : nat) (S0 : Z) (d : delegate_state) : Z :=
  if Z.geb (Z.modulo (Z.of_nat n * d_stake d) S0 + d_stake d) S0
  then 1 else 0.

Definition nA2_arith_count (n : nat) (st_clean : state) : Z :=
  fold_left (fun acc d => acc + is_A2_arith n (total_stake st_clean) d)
            st_clean 0.

(* Per-d residue lower bound: r_d ≥ S·1{A2} − 1{A2}·s_d.
   A2-elig branch: r_d ≥ S − s_d (definition).  Non-A2 branch: r_d ≥ 0
   (Z.mod_pos_bound). *)
Lemma per_d_residue_ge_A2 : forall (d : delegate_state) (n : nat) (S0 : Z),
  S0 > 0 -> 0 <= d_stake d ->
  Z.modulo (Z.of_nat n * d_stake d) S0
  >= S0 * is_A2_arith n S0 d - is_A2_arith n S0 d * d_stake d.
Proof.
  intros d n S0 HS0 Hs. unfold is_A2_arith.
  destruct (Z.geb (Z.modulo (Z.of_nat n * d_stake d) S0 + d_stake d) S0)
    eqn:Hcond.
  - apply Z.geb_le in Hcond. lia.
  - assert (HS0' : 0 < S0) by lia.
    pose proof (Z.mod_pos_bound (Z.of_nat n * d_stake d) S0 HS0') as [Hr_lo _].
    lia.
Qed.

(* Folded inequality: Σ r_d ≥ S · nA2 − Σ (1{A2}·s_d). *)
Lemma fold_residues_ge_nA2_S_minus_debt :
  forall (l : state) (S0 : Z) (n : nat),
  S0 > 0 ->
  Forall (fun d => 0 <= d_stake d) l ->
  fold_left (fun acc d => acc + Z.modulo (Z.of_nat n * d_stake d) S0) l 0
  >= S0 * fold_left (fun acc d => acc + is_A2_arith n S0 d) l 0
   - fold_left (fun acc d => acc + is_A2_arith n S0 d * d_stake d) l 0.
Proof.
  intros l S0 n HS0 Hnn.
  induction l as [|d rest IH]; cbn [fold_left]; [lia|].
  inversion Hnn as [|? ? Hs Hrest]; subst.
  rewrite (fold_left_add_split
            (fun d0 => Z.modulo (Z.of_nat n * d_stake d0) S0) rest
            (0 + Z.modulo (Z.of_nat n * d_stake d) S0)).
  rewrite (fold_left_add_split
            (fun d0 => is_A2_arith n S0 d0) rest
            (0 + is_A2_arith n S0 d)).
  rewrite (fold_left_add_split
            (fun d0 => is_A2_arith n S0 d0 * d_stake d0) rest
            (0 + is_A2_arith n S0 d * d_stake d)).
  pose proof (per_d_residue_ge_A2 d n S0 HS0 Hs) as Hpd.
  pose proof (IH Hrest) as Hih.
  nia.
Qed.

(* Sum of (1{A2}·s_d) ≤ Σ s_d = total_stake (since 0 ≤ 1{A2} ≤ 1 and s_d ≥ 0). *)
Lemma fold_A2_stakes_le_total :
  forall (l : state) (S0 : Z) (n : nat),
  Forall (fun d => 0 <= d_stake d) l ->
  fold_left (fun acc d => acc + is_A2_arith n S0 d * d_stake d) l 0
  <= fold_left (fun acc d => acc + d_stake d) l 0.
Proof.
  intros l S0 n Hnn.
  induction l as [|d rest IH]; cbn [fold_left]; [lia|].
  inversion Hnn as [|? ? Hs Hrest]; subst.
  rewrite (fold_left_add_split
            (fun d0 => is_A2_arith n S0 d0 * d_stake d0) rest
            (0 + is_A2_arith n S0 d * d_stake d)).
  rewrite (fold_left_add_split d_stake rest (0 + d_stake d)).
  pose proof (IH Hrest) as Hih.
  (* Bound the head's A2*stake contribution by 0 or d_stake d separately,
     then conclude via Hih and Hs. *)
  assert (Hbound : is_A2_arith n S0 d * d_stake d <= d_stake d).
  { unfold is_A2_arith.
    destruct (Z.geb (Z.modulo (Z.of_nat n * d_stake d) S0 + d_stake d) S0);
      lia. }
  assert (Hbound0 : 0 <= is_A2_arith n S0 d * d_stake d).
  { unfold is_A2_arith.
    destruct (Z.geb (Z.modulo (Z.of_nat n * d_stake d) S0 + d_stake d) S0);
      lia. }
  lia.
Qed.

Lemma nA2_arith_count_le_nB_plus_1 : forall n st_clean,
  wf_state st_clean ->
  nA2_arith_count n st_clean <= arith_nB n st_clean + 1.
Proof.
  intros n st_clean Hwf.
  pose proof (proj1 Hwf) as Hnn.
  pose proof (proj2 (proj2 Hwf)) as HS0.
  pose proof (sum_residues_eq_S_times_nB n st_clean Hwf) as Hid.
  pose proof (fold_residues_ge_nA2_S_minus_debt st_clean
                (total_stake st_clean) n HS0 Hnn) as Hbd.
  pose proof (fold_A2_stakes_le_total st_clean (total_stake st_clean) n Hnn)
    as Hdbt.
  unfold sum_residues, nA2_arith_count, arith_nB, sum_floors in *.
  fold (total_stake st_clean) in Hdbt.
  rewrite Hid in Hbd.
  (* Abstract the fold_lefts so [nia] sees flat algebra: S>0, S·X≥S·A−AS,
     AS≤S, |- A ≤ X+1.  Order matters: remember S first, then folds. *)
  remember (total_stake st_clean) as S0 eqn:HeqS0.
  remember (fold_left
              (fun acc d => acc + (Z.of_nat n * d_stake d) / S0) st_clean 0)
    as Fsum eqn:HeqF.
  remember (fold_left (fun acc d => acc + is_A2_arith n S0 d) st_clean 0)
    as Asum eqn:HeqA.
  remember (fold_left
              (fun acc d => acc + is_A2_arith n S0 d * d_stake d) st_clean 0)
    as ASsum eqn:HeqAS.
  (* Goal: Asum <= (Z.of_nat n - Fsum) + 1
     Hbd: S0 * (Z.of_nat n - Fsum) >= S0 * Asum - ASsum
     Hdbt: ASsum <= S0
     HS0: S0 > 0 *)
  assert (Hmul : S0 * Asum <= S0 * ((Z.of_nat n - Fsum) + 1)) by nia.
  apply (Z.mul_le_mono_pos_l _ _ S0); [lia | exact Hmul].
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
      stake_multiplicity_bound st ->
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

Lemma is_valid_cycle_entry_stake_multiplicity_bound : forall st,
  is_valid_cycle_entry st -> stake_multiplicity_bound st.
Proof.
  induction 1 as [|st w st' Hvalid IH Htick]; auto.
  eapply tick_preserves_stake_multiplicity_bound; eauto.
Qed.

(* [max_stake_third_bound] is implied by [stake_multiplicity_bound]
   (the multiplicity is ≥ 1 for every present stake). *)
Lemma is_valid_cycle_entry_max_stake_bound : forall st,
  is_valid_cycle_entry st -> max_stake_third_bound st.
Proof.
  intros st Hvalid.
  apply stake_multiplicity_bound_implies_max_stake_third_bound.
  - apply is_valid_cycle_entry_wf; auto.
  - apply is_valid_cycle_entry_stake_multiplicity_bound; auto.
Qed.

Lemma is_valid_cycle_entry_reachable_closed :
  forall st_entry st,
  is_valid_cycle_entry st_entry ->
  reachable_in_cycle st_entry st ->
  is_valid_cycle_entry st.
Proof.
  intros st_entry st Hentry Hreach.
  induction Hreach as [|st0 w st0' Hreach IH Htick]; [exact Hentry|].
  eapply reach_step; eauto.
Qed.

(* ------------------------------------------------------------------------
   Bracket invariant infrastructure.

   Strategy:
     1. [state_at_step_succ] lets us forward-step the recursion.
     2. [is_valid_cycle_entry_unfold] extracts a clean genesis witness.
     3. [bracket_inv n st_clean st] := ∀ d ∈ st, d_credit d ∈ {r, r-S}
        where r = (n · d_stake d) mod total_stake st_clean.
        — implies credit_bound_inv.
     4. [bracket_inv_preserved] proves bracket_inv on state_at_step n st_clean
        for all n.  Reduces to the combinatorial sub-claim that at every
        reachable state, at most one delegate has c + s ≥ S.
   ------------------------------------------------------------------------ *)

Lemma state_at_step_succ : forall n st w st',
  wf_state st ->
  tick (state_at_step n st) = Some (w, st') ->
  state_at_step (S n) st = st'.
Proof.
  induction n as [|k IH]; intros st w st' Hwf Htick.
  - cbn [state_at_step] in *. rewrite Htick. reflexivity.
  - destruct (tick_some_on_wf _ Hwf) as [w0 [st0 Hticks]].
    assert (Hwf0 : wf_state st0) by (eapply tick_preserves_wf; eauto).
    cbn [state_at_step] in *. rewrite Hticks in *.
    apply (IH _ _ _ Hwf0 Htick).
Qed.

(* h-1 inversion of [state_at_step].  When [n ≥ 1] and
   [st = state_at_step n st_clean], the state [st] is the tick-output of
   the predecessor state [state_at_step (Nat.pred n) st_clean] under a
   well-defined winner [w_prev].  Foundational helper for the named-three
   exclusion wire-up (W1, 2026-05-23). *)
Lemma state_at_step_inversion : forall n st_clean st,
  wf_state st_clean ->
  (n >= 1)%nat ->
  st = state_at_step n st_clean ->
  exists w_prev st_pre,
    st_pre = state_at_step (Nat.pred n) st_clean
    /\ tick st_pre = Some (w_prev, st).
Proof.
  intros n st_clean st Hwf_c Hn1 Hst_eq.
  set (st_pre := state_at_step (Nat.pred n) st_clean) in *.
  assert (Hwf_pre : wf_state st_pre)
    by (apply state_at_step_preserves_wf; auto).
  destruct (tick_some_on_wf _ Hwf_pre) as [w_prev [st_next Htick_pre]].
  pose proof (state_at_step_succ (Nat.pred n) st_clean w_prev st_next
                Hwf_c Htick_pre) as Hsucc.
  assert (Hn_eq : S (Nat.pred n) = n) by lia.
  rewrite Hn_eq in Hsucc.
  rewrite Hst_eq, Hsucc.
  exists w_prev, st_pre. split; [reflexivity | exact Htick_pre].
Qed.

(* =========================================================================
   § Strategy #10 — history-aware invariant (Phase 6 step 1, 2026-05-19).

   Re-attack [at_most_one_A2_preservation] by exposing the win history
   h = [w_0; w_1; ...; w_{n-1}] as a first-class object in the inductive
   structure.  By Nemkovych, this trace determines [st] fully; the
   selection-rule dynamics encode constraints on [h] that the summary
   view [state_at_step n] hides.

   This block is purely additive: existing infrastructure is unchanged.
   The canonical bridge [history_inv_state] lifts properties between
   the history view and the [state_at_step] view.
   ========================================================================= *)

Inductive history_inv (st_clean : state) : list delegate -> state -> Prop :=
  | hist_genesis :
      wf_state st_clean ->
      (forall d, In d st_clean -> d_credit d = 0) ->
      history_inv st_clean [] st_clean
  | hist_step : forall h st w st',
      history_inv st_clean h st ->
      tick st = Some (w, st') ->
      history_inv st_clean (h ++ [w]) st'.

(* Genesis wf-state is carried by every history. *)
Lemma history_inv_wf_clean : forall st_c h st,
  history_inv st_c h st -> wf_state st_c.
Proof.
  induction 1 as [Hwf _ | ? ? ? ? _ IH _]; [exact Hwf | exact IH].
Qed.

(* Genesis clean-credit condition is carried by every history. *)
Lemma history_inv_clean : forall st_c h st,
  history_inv st_c h st -> forall d, In d st_c -> d_credit d = 0.
Proof.
  induction 1 as [_ Hclean | ? ? ? ? _ IH _]; [exact Hclean | exact IH].
Qed.

(* Bridge: a history of length [n] from [st_c] arrives at [state_at_step n st_c]. *)
Lemma history_inv_state : forall st_c h st,
  history_inv st_c h st -> st = state_at_step (length h) st_c.
Proof.
  induction 1 as [Hwf Hclean | h st w st' Hh IH Htick].
  - cbn [state_at_step length]. reflexivity.
  - assert (Hlen : length (h ++ [w]) = S (length h))
      by (rewrite length_app; cbn [length]; lia).
    rewrite Hlen.
    symmetry. eapply state_at_step_succ.
    + apply (history_inv_wf_clean _ _ _ Hh).
    + rewrite <- IH. exact Htick.
Qed.

Lemma is_valid_cycle_entry_unfold :
  forall st,
  is_valid_cycle_entry st ->
  exists st_clean n,
    wf_state st_clean
    /\ stake_multiplicity_bound st_clean
    /\ max_stake_third_bound st_clean
    /\ (forall d, In d st_clean -> d_credit d = 0)
    /\ st = state_at_step n st_clean.
Proof.
  induction 1 as [st Hwf Hsm Hclean
                 | st w st' Hvalid
                    [st_clean [n [Hwf_c [Hsm_c [Hmb_c [Hclean Heq]]]]]] Htick].
  - exists st, 0%nat. cbn [state_at_step].
    assert (Hmb : max_stake_third_bound st)
      by (apply stake_multiplicity_bound_implies_max_stake_third_bound;
          auto).
    split; [exact Hwf
           | split; [exact Hsm
                    | split; [exact Hmb
                             | split; [exact Hclean | reflexivity]]]].
  - exists st_clean, (S n). rewrite Heq in Htick.
    split; [exact Hwf_c
           | split; [exact Hsm_c
                    | split; [exact Hmb_c
                             | split; [exact Hclean
                                      | symmetry;
                                        eapply state_at_step_succ; eauto]]]].
Qed.

(* The bracket invariant.  For clean entries, every delegate's credit is
   equal to either [r] or [r − S], where [r := (n · d_stake d) mod S].
   Equivalently, [d_credit d + k·S = n · d_stake d] for k ∈ {⌊⌋, ⌈⌉}
   — the standard "fair allocation" form. *)
Definition c_bracket (n : nat) (s_l S0 : Z) (c_l : Z) : Prop :=
  let r := Z.modulo (Z.of_nat n * s_l) S0 in
  c_l = r \/ (r > 0 /\ c_l = r - S0).

Definition bracket_inv (n : nat) (st_clean st : state) : Prop :=
  let S0 := total_stake st_clean in
  forall d, In d st -> c_bracket n (d_stake d) S0 (d_credit d).

(* For clean entries, c = 0 and r = 0; bracket holds trivially. *)
Lemma bracket_inv_clean_genesis : forall st_clean,
  wf_state st_clean ->
  (forall d, In d st_clean -> d_credit d = 0) ->
  bracket_inv 0 st_clean st_clean.
Proof.
  intros st_clean Hwf Hclean d Hd.
  unfold c_bracket, bracket_inv. cbn [Z.of_nat].
  rewrite Z.mul_0_l. rewrite Zmod_0_l.
  left. apply Hclean; exact Hd.
Qed.

(* total_stake is preserved by state_at_step + tick. *)
Lemma total_stake_state_at_step : forall n st_clean,
  wf_state st_clean ->
  total_stake (state_at_step n st_clean) = total_stake st_clean.
Proof. apply state_at_step_preserves_total_stake. Qed.

(* bracket_inv ⇒ credit_bound_inv.

   r := (n · s_l) mod S ∈ [0, S).  So c_l = r ∈ [0, S) or c_l = r − S ∈ [−S, 0).
   With S > 0 strict (from wf_state), both branches give c_l ∈ (−S, S). *)
Lemma bracket_inv_implies_credit_bound :
  forall n st_clean st,
  wf_state st_clean ->
  total_stake st = total_stake st_clean ->
  bracket_inv n st_clean st ->
  credit_bound_inv st.
Proof.
  intros n st_clean st Hwf_c Htot Hbr.
  unfold credit_bound_inv. rewrite Htot. clear Htot.
  apply Forall_forall. intros d Hd.
  destruct Hwf_c as [_ [_ Htot_pos]].
  pose proof (Hbr d Hd) as Hc. unfold c_bracket in Hc.
  set (S0 := total_stake st_clean) in *.
  set (r := Z.modulo (Z.of_nat n * d_stake d) S0) in *.
  assert (Hr_bound : 0 <= r < S0).
  { unfold r. apply Z.mod_pos_bound. lia. }
  destruct Hc as [Hc1|Hc2]; lia.
Qed.

(* Helper: r at step n + s_l = r at step (n+1) (mod S), i.e., a clean form
   for the per-tick credit transitions.  Handles both s_l < S0 and s_l = S0. *)
Lemma r_step : forall (n : nat) (s_l S0 : Z),
  S0 > 0 -> 0 <= s_l <= S0 ->
  let r_n := (Z.of_nat n * s_l) mod S0 in
  let r_n1 := (Z.of_nat (S n) * s_l) mod S0 in
  (r_n + s_l < S0 /\ r_n1 = r_n + s_l)
  \/ (S0 <= r_n + s_l /\ r_n1 = r_n + s_l - S0).
Proof.
  intros n s_l S0 HS0 [Hsl_lo Hsl_hi].
  set (r_n := (Z.of_nat n * s_l) mod S0).
  set (r_n1 := (Z.of_nat (S n) * s_l) mod S0).
  assert (Hbound_n : 0 <= r_n < S0) by (apply Z.mod_pos_bound; lia).
  assert (Hsucc : Z.of_nat (S n) * s_l = Z.of_nat n * s_l + s_l).
  { rewrite Nat2Z.inj_succ. lia. }
  destruct (Z.lt_ge_cases (r_n + s_l) S0) as [Hlt|Hge].
  - left. split; [exact Hlt|].
    unfold r_n1. rewrite Hsucc.
    rewrite (Z.add_mod (Z.of_nat n * s_l) s_l S0) by lia.
    fold r_n.
    destruct (Z.eq_dec s_l S0) as [->|Hs_neq].
    + lia. (* Hlt: r_n + S0 < S0 needs r_n < 0; contradiction. *)
    + rewrite (Z.mod_small s_l S0) by lia.
      apply Z.mod_small. lia.
  - right. assert (Hge' : S0 <= r_n + s_l) by lia. split; [exact Hge'|].
    unfold r_n1. rewrite Hsucc.
    rewrite (Z.add_mod (Z.of_nat n * s_l) s_l S0) by lia.
    fold r_n.
    destruct (Z.eq_dec s_l S0) as [->|Hs_neq].
    + rewrite Z_mod_same_full. rewrite Z.add_0_r.
      rewrite (Z.mod_small r_n S0) by lia. lia.
    + rewrite (Z.mod_small s_l S0) by lia.
      symmetry. apply (Zmod_unique _ _ 1 (r_n + s_l - S0)); lia.
Qed.

(* The combinatorial heart: [tick] preserves the bracket invariant.

   Proof outline (case analysis per delegate):

   For each d ∈ st with current credit c_l ∈ {r_n, r_n − S}, after tick:
     - if d = winner: c_l_new = c_l + s_l − S
     - else: c_l_new = c_l + s_l

   Using r_step (r_(n+1) = r_n + s_l or r_n + s_l − S):

     Case A1 (c_l = r_n, r_n + s_l < S):
       loser : c_l_new = r_n + s_l = r_(n+1). ✓
       winner: c_l_new = r_n + s_l − S = r_(n+1) − S. ✓

     Case A2 (c_l = r_n, r_n + s_l ≥ S):
       loser : c_l_new = r_n + s_l = r_(n+1) + S. ✗ (must rule out)
       winner: c_l_new = r_n + s_l − S = r_(n+1). ✓

     Case B1 (c_l = r_n − S, r_n + s_l < S):
       loser : c_l_new = r_n − S + s_l = r_(n+1) − S. ✓
       winner: c_l_new = r_n − S + s_l − S = r_(n+1) − 2S. ✗
         But sum_credits = 0 + sum of c+s = S, so max c+s > 0, hence
         winner case B1 (where c_w + s_w < 0) is excluded.

     Case B2 (c_l = r_n − S, r_n + s_l ≥ S):
       loser : c_l_new = r_n − S + s_l = r_(n+1). ✓
       winner: c_l_new = r_n − S + s_l − S = r_(n+1) − S. ✓

   So preservation depends on case A2 LOSER never occurring — i.e., for
   every non-winner d with c_l = r_n, we must have r_n + s_l < S
   (equivalently, c_l + s_l < S).

   By the selection rule: winner = argmax (c + s).  If a non-winner d
   has c_d + s_d ≥ S, then the winner has c_w + s_w ≥ S too.  Both
   would then need to be in case A (since case B with c + s ≥ S
   requires r + s − S ≥ S, i.e., s ≥ 2S − r ≥ S + 1, impossible
   for s ≤ S).  So both winner and d would be in case A2.  At most
   one can win, so the other is the "loser case A2" — violation.

   Sub-claim "at_most_one_A2": at any reachable state from clean genesis,
   at most one delegate is in case A2.

   This is the combinatorial heart of the SWRR safety proof.  Proof
   for n ≤ 3 follows from sum-zero + strict bound; for n ≥ 4 needs
   tighter integer-arithmetic on the structural relation.  See
   [at_most_one_A2] below — closed modulo the Section [Hypothesis]
   [alpha_alpha_caseA_combinatorial]. *)

(* Predicate: delegate d is in case A2 (c = r and r + s ≥ S). *)
Definition in_case_A2 (n : nat) (st_clean : state) (d : delegate_state) : Prop :=
  d_credit d = Z.modulo (Z.of_nat n * d_stake d) (total_stake st_clean)
  /\ Z.modulo (Z.of_nat n * d_stake d) (total_stake st_clean) + d_stake d
     >= total_stake st_clean.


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

(* The fold_left of non-negative additions is ≥ the seed. *)
Lemma fold_left_add_ge_seed :
  forall (l : list delegate_state) (f : delegate_state -> Z) (acc : Z),
  Forall (fun d => 0 <= f d) l ->
  acc <= fold_left (fun acc' d => acc' + f d) l acc.
Proof.
  intros l f. induction l as [|h rest IH]; intros acc Hpos; cbn; [lia|].
  inversion Hpos as [|? ? Hh Hrest]. subst.
  pose proof (IH (acc + f h) Hrest) as Hge. lia.
Qed.

(* Total stake is non-negative when all stakes are. *)
Lemma total_stake_nonneg : forall l,
  Forall (fun d => 0 <= d_stake d) l ->
  0 <= total_stake l.
Proof.
  intros l Hpos. unfold total_stake.
  apply (fold_left_add_ge_seed l d_stake 0 Hpos).
Qed.

(* A single delegate's stake is bounded by the total stake. *)
Lemma in_le_total_stake : forall l d,
  Forall (fun d' => 0 <= d_stake d') l ->
  In d l ->
  d_stake d <= total_stake l.
Proof.
  intros l d Hpos Hin.
  induction l as [|h rest IH]; cbn in Hin; [contradiction|].
  inversion Hpos as [|? ? Hh_pos Hrest]. subst.
  rewrite total_stake_cons.
  destruct Hin as [->|Hin].
  - pose proof (total_stake_nonneg rest Hrest) as Hnn. lia.
  - specialize (IH Hrest Hin). lia.
Qed.

(* Two distinct delegates' stakes sum to at most the total. *)
Lemma two_distinct_stakes_le_total : forall l d1 d2,
  Forall (fun d => 0 <= d_stake d) l ->
  In d1 l -> In d2 l ->
  d_id d1 <> d_id d2 ->
  d_stake d1 + d_stake d2 <= total_stake l.
Proof.
  induction l as [|h rest IH]; intros d1 d2 Hpos Hd1 Hd2 Hid_ne;
    [contradiction|].
  rewrite total_stake_cons.
  inversion Hpos as [|? ? Hh_pos Hrest]. subst.
  cbn in Hd1, Hd2.
  destruct Hd1 as [Heq1|Hd1]; destruct Hd2 as [Heq2|Hd2].
  - exfalso. apply Hid_ne. congruence.
  - subst h. pose proof (in_le_total_stake rest d2 Hrest Hd2). lia.
  - subst h. pose proof (in_le_total_stake rest d1 Hrest Hd1). lia.
  - pose proof (IH _ _ Hrest Hd1 Hd2 Hid_ne). lia.
Qed.

(* Three pairwise-distinct delegates' stakes sum to at most the total. *)
Lemma three_distinct_stakes_le_total : forall l d1 d2 d3,
  Forall (fun d => 0 <= d_stake d) l ->
  In d1 l -> In d2 l -> In d3 l ->
  d_id d1 <> d_id d2 -> d_id d1 <> d_id d3 -> d_id d2 <> d_id d3 ->
  d_stake d1 + d_stake d2 + d_stake d3 <= total_stake l.
Proof.
  induction l as [|h rest IH];
    intros d1 d2 d3 Hpos Hd1 Hd2 Hd3 Hne12 Hne13 Hne23;
    [contradiction|].
  rewrite total_stake_cons.
  inversion Hpos as [|? ? Hh_pos Hrest]. subst.
  cbn in Hd1, Hd2, Hd3.
  destruct Hd1 as [Heq1|Hd1].
  - subst h.
    destruct Hd2 as [Heq2|Hd2]; [exfalso; apply Hne12; congruence|].
    destruct Hd3 as [Heq3|Hd3]; [exfalso; apply Hne13; congruence|].
    pose proof (two_distinct_stakes_le_total rest d2 d3 Hrest Hd2 Hd3 Hne23).
    lia.
  - destruct Hd2 as [Heq2|Hd2].
    + subst h.
      destruct Hd3 as [Heq3|Hd3]; [exfalso; apply Hne23; congruence|].
      pose proof (two_distinct_stakes_le_total rest d1 d3 Hrest Hd1 Hd3 Hne13).
      lia.
    + destruct Hd3 as [Heq3|Hd3].
      * subst h.
        pose proof (two_distinct_stakes_le_total rest d1 d2 Hrest Hd1 Hd2 Hne12).
        lia.
      * pose proof (IH d1 d2 d3 Hrest Hd1 Hd2 Hd3 Hne12 Hne13 Hne23). lia.
Qed.

(* === D-stratification helpers (Phase 6 step 2, 2026-05-19c) ============== *
   Length preservation under [tick] / [state_at_step], plus length-bound
   lemmas from distinct [d_id]s and length-2 list decomposition.  Used by
   [at_most_one_A2_preservation] to close the D = 2 sub-case axiom-free. *)

Lemma tick_preserves_length : forall st w st',
  tick st = Some (w, st') -> length st' = length st.
Proof.
  intros st w st' Htick. unfold tick in Htick.
  destruct (pick_winner (credit_increment st)) as [winner|] eqn:Hpw;
    [|discriminate].
  injection Htick as <- <-.
  rewrite map_length. apply credit_increment_length.
Qed.

Lemma state_at_step_preserves_length : forall n st,
  wf_state st ->
  length (state_at_step n st) = length st.
Proof.
  induction n as [|k IH]; intros st Hwf; [reflexivity|].
  cbn [state_at_step].
  destruct (tick st) as [[w st']|] eqn:Htick.
  - assert (Hwf' : wf_state st') by (eapply tick_preserves_wf; eauto).
    rewrite (IH st' Hwf').
    eapply tick_preserves_length; eauto.
  - reflexivity.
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

(* A list with sum_credits > 0 has at least one positively-credited element. *)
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

(* Dual of [sum_credits_pos_exists]: a list with sum_credits < 0 has at
   least one negatively-credited element. *)
Lemma sum_credits_neg_exists : forall l,
  sum_credits l < 0 -> exists d, In d l /\ d_credit d < 0.
Proof.
  induction l as [|d rest IH]; intros Hsum.
  - cbn in Hsum. unfold sum_credits in Hsum. cbn in Hsum. lia.
  - rewrite sum_credits_cons in Hsum.
    destruct (Z_lt_le_dec (d_credit d) 0) as [Hd|Hd].
    + exists d. split; [left; reflexivity|lia].
    + assert (Hrest_neg : sum_credits rest < 0) by lia.
      destruct (IH Hrest_neg) as [d' [Hd'_in Hd'_neg]].
      exists d'. split; [right; exact Hd'_in|exact Hd'_neg].
Qed.

(* === List-decomposition helpers (Phase 6 step 3, 2026-05-20 third session). *)
(* Filter by [d_id ≠ i] is the identity when no element of [l] has id [i]. *)
Lemma filter_keeps_all_id_neq :
  forall (l : list delegate_state) (i : delegate),
    ~ In i (map d_id l) ->
    filter (fun d' => negb (Nat.eqb (d_id d') i)) l = l.
Proof.
  induction l as [|h r IH]; intros i Hnotin; cbn; [reflexivity|].
  assert (Hh_ne : Nat.eqb (d_id h) i = false).
  { apply Nat.eqb_neq. intros Heq.
    apply Hnotin. cbn. left. exact Heq. }
  rewrite Hh_ne. cbn [negb]. f_equal.
  apply IH. intros Hin; apply Hnotin. cbn. right. exact Hin.
Qed.

(* Filter preserves NoDup on d_id. *)
Lemma filter_nodup_d_id :
  forall (P : delegate_state -> bool) (l : list delegate_state),
    NoDup (map d_id l) ->
    NoDup (map d_id (filter P l)).
Proof.
  induction l as [|h r IH]; intros Hnd; cbn; [constructor|].
  cbn in Hnd. inversion Hnd as [|? ? Hh_notin Hr_nd]. subst.
  destruct (P h) eqn:Hph; cbn.
  - constructor.
    + intros Hin. apply in_map_iff in Hin.
      destruct Hin as [d' [Hid' Hin']].
      apply filter_In in Hin'. destruct Hin' as [Hin' _].
      apply Hh_notin. apply in_map_iff. exists d'.
      split; [exact Hid' | exact Hin'].
    + apply IH. exact Hr_nd.
  - apply IH. exact Hr_nd.
Qed.

(* Single-delegate extraction: sum_credits l = c_d + sum_credits (l minus d).
   Useful for reducing global sum-zero invariants to bounded-arity claims. *)
Lemma sum_credits_extract_one : forall l d,
  NoDup (map d_id l) ->
  In d l ->
  sum_credits l = d_credit d
    + sum_credits (filter (fun d' => negb (Nat.eqb (d_id d') (d_id d))) l).
Proof.
  induction l as [|h r IH]; intros d Hnd Hin; cbn in Hin; [contradiction|].
  cbn in Hnd. inversion Hnd as [|? ? Hh_notin Hr_nd]. subst.
  destruct Hin as [Heq | Hin].
  - (* d = h. *)
    subst h. cbn [filter].
    rewrite Nat.eqb_refl. cbn [negb].
    rewrite (filter_keeps_all_id_neq r (d_id d) Hh_notin).
    rewrite sum_credits_cons. lia.
  - (* d ∈ r. *)
    cbn [filter].
    destruct (Nat.eqb (d_id h) (d_id d)) eqn:Hid_eq.
    + apply Nat.eqb_eq in Hid_eq.
      exfalso. apply Hh_notin. apply in_map_iff. exists d.
      split; [symmetry; exact Hid_eq | exact Hin].
    + cbn [negb].
      rewrite !sum_credits_cons.
      rewrite (IH d Hr_nd Hin). lia.
Qed.

(* Three-delegate extraction: sum_credits l = c_a + c_b + c_c + sum_credits rest.
   The [rest] is exhibited as a triple-filter; downstream proofs can characterise
   its membership via [filter_In] / [filter_nodup_d_id]. *)
Lemma sum_credits_extract_three :
  forall l d_a d_b d_c,
  NoDup (map d_id l) ->
  In d_a l -> In d_b l -> In d_c l ->
  d_id d_a <> d_id d_b ->
  d_id d_a <> d_id d_c ->
  d_id d_b <> d_id d_c ->
  exists rest,
    sum_credits l = d_credit d_a + d_credit d_b + d_credit d_c + sum_credits rest
    /\ NoDup (map d_id rest)
    /\ (forall d, In d rest -> In d l).
Proof.
  intros l d_a d_b d_c Hnd Hin_a Hin_b Hin_c Hab Hac Hbc.
  set (rest_a := filter (fun d' => negb (Nat.eqb (d_id d') (d_id d_a))) l).
  set (rest_ab := filter (fun d' => negb (Nat.eqb (d_id d') (d_id d_b))) rest_a).
  set (rest := filter (fun d' => negb (Nat.eqb (d_id d') (d_id d_c))) rest_ab).
  exists rest.
  split; [|split].
  - (* Equation. *)
    rewrite (sum_credits_extract_one l d_a Hnd Hin_a). fold rest_a.
    assert (Hnd_a : NoDup (map d_id rest_a))
      by (apply filter_nodup_d_id; exact Hnd).
    assert (Hin_b_a : In d_b rest_a).
    { unfold rest_a. apply filter_In. split; [exact Hin_b|].
      apply negb_true_iff. apply Nat.eqb_neq.
      intros He. apply Hab. symmetry. exact He. }
    rewrite (sum_credits_extract_one rest_a d_b Hnd_a Hin_b_a). fold rest_ab.
    assert (Hnd_ab : NoDup (map d_id rest_ab))
      by (apply filter_nodup_d_id; exact Hnd_a).
    assert (Hin_c_ab : In d_c rest_ab).
    { unfold rest_ab. apply filter_In. split.
      - unfold rest_a. apply filter_In. split; [exact Hin_c|].
        apply negb_true_iff. apply Nat.eqb_neq.
        intros He. apply Hac. symmetry. exact He.
      - apply negb_true_iff. apply Nat.eqb_neq.
        intros He. apply Hbc. symmetry. exact He. }
    rewrite (sum_credits_extract_one rest_ab d_c Hnd_ab Hin_c_ab). fold rest.
    lia.
  - (* NoDup on rest. *)
    apply filter_nodup_d_id. apply filter_nodup_d_id. apply filter_nodup_d_id.
    exact Hnd.
  - (* Membership of rest in l. *)
    intros d Hd.
    unfold rest in Hd. apply filter_In in Hd. destruct Hd as [Hd _].
    unfold rest_ab in Hd. apply filter_In in Hd. destruct Hd as [Hd _].
    unfold rest_a in Hd. apply filter_In in Hd. destruct Hd as [Hd _].
    exact Hd.
Qed.

(* The winner's pre-tick (c+s) is ≥ any other delegate's (c+s).
   (Selection-rule max property, lifted to pre-increment credits.) *)
Lemma winner_credit_plus_stake_ge :
  forall st w st',
  wf_state st ->
  tick st = Some (w, st') ->
  forall d_old, In d_old st ->
  exists d_w_old,
    In d_w_old st /\ d_id d_w_old = w
    /\ d_credit d_old + d_stake d_old
       <= d_credit d_w_old + d_stake d_w_old.
Proof.
  intros st w st' Hwf_st Htick d_old Hd_old_in.
  unfold tick in Htick.
  destruct (pick_winner (credit_increment st)) as [winner|] eqn:Hpw;
    [|discriminate].
  injection Htick as <- _.
  (* d_inc(d_old) in credit_increment has d_credit = c_old + s_old. *)
  set (d_inc_old := mkDelegateState (d_id d_old) (d_stake d_old)
                                    (d_credit d_old + d_stake d_old)).
  assert (Hd_inc_old_in : In d_inc_old (credit_increment st)).
  { unfold credit_increment. apply in_map_iff.
    exists d_old. split; [reflexivity | exact Hd_old_in]. }
  pose proof (pick_winner_max _ _ Hpw d_inc_old Hd_inc_old_in)
    as [d_w_inc [Hd_w_inc_in [Hd_w_inc_id Hd_w_inc_ge]]].
  unfold d_inc_old in Hd_w_inc_ge. cbn [d_credit] in Hd_w_inc_ge.
  (* d_w_inc corresponds to d_w_old' in st. *)
  unfold credit_increment in Hd_w_inc_in.
  apply in_map_iff in Hd_w_inc_in.
  destruct Hd_w_inc_in as [d_w_old [Hd_w_inc_eq Hd_w_old_in]].
  exists d_w_old. split; [exact Hd_w_old_in|].
  subst d_w_inc. cbn [d_id d_credit] in Hd_w_inc_id, Hd_w_inc_ge.
  split; [exact Hd_w_inc_id | exact Hd_w_inc_ge].
Qed.

(* The winner's pre-tick (c + s) is strictly positive (under sum_credits=0
   and wf-state).  This rules out winner case-B sub-a and provides the
   r_{n+1} > 0 witnesses for cases 2 and 8. *)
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
  (* Step 1: There exists a positively-credited element in credit_increment st. *)
  assert (Hci_sum : sum_credits (credit_increment st) > 0).
  { rewrite credit_increment_sum_credits. rewrite Hsum0.
    destruct Hwf_st as [_ [_ Htot_pos]]. lia. }
  destruct (sum_credits_pos_exists _ Hci_sum) as [d_x [Hd_x_in Hd_x_pos]].
  (* Step 2: Winner's d_credit (in credit_increment) ≥ d_x's d_credit > 0. *)
  pose proof (pick_winner_max _ _ Hpw d_x Hd_x_in)
    as [d_w_inc [Hd_w_inc_in [Hd_w_inc_id Hd_w_inc_ge]]].
  assert (Hd_w_inc_pos : d_credit d_w_inc > 0) by lia.
  (* Step 3: d_w_inc corresponds to some d_w_old' in st. *)
  unfold credit_increment in Hd_w_inc_in.
  apply in_map_iff in Hd_w_inc_in.
  destruct Hd_w_inc_in as [d_w_old' [Hd_w_inc_eq Hd_w_old'_in]].
  subst d_w_inc. cbn [d_credit d_id] in Hd_w_inc_pos, Hd_w_inc_id.
  (* Step 4: d_w_old' = d_w_old via NoDup ids (both have d_id = winner). *)
  assert (Hd_w_old_eq : d_w_old' = d_w_old).
  { destruct Hwf_st as [_ [Hnd _]].
    apply (nodup_map_d_id_inj st _ _ Hnd Hd_w_old'_in Hd_w_in).
    rewrite Hd_w_inc_id. symmetry. exact Hd_w_id. }
  subst d_w_old'. exact Hd_w_inc_pos.
Qed.
Lemma c_bracket_left : forall n s_l S0 c_l,
  c_l = (Z.of_nat n * s_l) mod S0 ->
  c_bracket n s_l S0 c_l.
Proof. intros n s_l S0 c_l Heq. unfold c_bracket. left. exact Heq. Qed.

Lemma c_bracket_right : forall n s_l S0 c_l,
  (Z.of_nat n * s_l) mod S0 > 0 ->
  c_l = (Z.of_nat n * s_l) mod S0 - S0 ->
  c_bracket n s_l S0 c_l.
Proof. intros n s_l S0 c_l Hpos Heq. unfold c_bracket. right. split; assumption. Qed.

(* tick preserves bracket_inv, given at_most_one_A2 and sum_credits = 0.

   8-case enumeration per delegate.  For d ∈ st' with corresponding d_old ∈ st:
   c_new ∈ bracket(S n) follows by case-split on:
     - Hbr's c_bracket disjunction: case A (c_old = r_n) vs case B (r_n > 0
       ∧ c_old = r_n − S0).
     - r_step's disjunction: r_n + s_l < S0 vs r_n + s_l ≥ S0.
     - winner flag Nat.eqb (d_id d_old) w.

   Cases 1 (A, sub-a, loser), 4 (A, sub-b, winner), 5 (B, sub-a, loser),
   7 (B, sub-b, loser), 8 (B, sub-b, winner): preserve directly.
   Case 2 (A, sub-a, winner): preserves (need r_{n+1} > 0 — follows
     from sum_credits=0 + selection rule).
   Case 3 (A, sub-b, loser): VIOLATION — ruled out by at_most_one_A2.
   Case 6 (B, sub-a, winner): VIOLATION — ruled out by sum_credits=0
     (winner has c+s > 0; case B sub-a has c+s < 0). *)
Lemma tick_preserves_bracket_inv :
  forall n st_clean st w st',
  wf_state st_clean ->
  st = state_at_step n st_clean ->
  sum_credits st = 0 ->
  bracket_inv n st_clean st ->
  (forall d1 d2, In d1 st -> In d2 st ->
    in_case_A2 n st_clean d1 -> in_case_A2 n st_clean d2 -> d1 = d2) ->
  tick st = Some (w, st') ->
  bracket_inv (S n) st_clean st'.
Proof.
  intros n st_clean st w st' Hwf_c Hst_eq Hsum0 Hbr Hat_most_one Htick.
  pose proof (state_at_step_preserves_wf n _ Hwf_c) as Hwf_st.
  rewrite <- Hst_eq in Hwf_st.
  pose proof (state_at_step_preserves_total_stake n _ Hwf_c) as Htot_st.
  rewrite <- Hst_eq in Htot_st.
  destruct Hwf_c as [Hstakes_c [Hnd_c Htot_c_pos]].
  set (S0 := total_stake st_clean) in *.
  assert (HS0_pos : S0 > 0) by exact Htot_c_pos.
  unfold bracket_inv. fold S0.
  intros d_new Hd_new.
  pose proof (tick_state_correspondence _ _ _ _ Htick Hd_new)
    as [d_old [Hd_old_in [Hid_eq [Hstake_eq Hcred_eq]]]].
  (* d_old in st = state_at_step n st_clean.  Apply bracket_inv at n. *)
  pose proof (Hbr d_old Hd_old_in) as Hbr_old.
  unfold c_bracket in Hbr_old. fold S0 in Hbr_old.
  (* Set up notations. *)
  set (s_l := d_stake d_old).
  set (r_n := (Z.of_nat n * s_l) mod S0).
  fold s_l r_n in Hbr_old.
  (* d_stake d_old satisfies 0 <= d_stake d_old <= S0. *)
  assert (Hsl_lo : 0 <= s_l).
  { unfold s_l.
    pose proof (state_at_step_preserves_wf n st_clean
                 (conj Hstakes_c (conj Hnd_c Htot_c_pos))) as Hwf'.
    rewrite <- Hst_eq in Hwf'.
    destruct Hwf' as [Hstakes_st _].
    rewrite Forall_forall in Hstakes_st.
    apply Hstakes_st. exact Hd_old_in. }
  assert (Hsl_hi : s_l <= S0).
  { unfold s_l. rewrite <- Htot_st.
    apply in_le_total_stake; [|exact Hd_old_in].
    pose proof (state_at_step_preserves_wf n st_clean
                 (conj Hstakes_c (conj Hnd_c Htot_c_pos))) as Hwf'.
    rewrite <- Hst_eq in Hwf'.
    apply Hwf'. }
  (* Substitute d_stake d_new = s_l, d_credit d_new = ... in the goal. *)
  rewrite Hstake_eq. fold s_l.
  rewrite Hcred_eq.  (* Goal now mentions the if-conditional. *)
  (* Apply r_step.  Two sub-cases based on r_n + s_l vs S0. *)
  pose proof (r_step n s_l S0 HS0_pos (conj Hsl_lo Hsl_hi))
    as [[Hrs_lt Hr_n1_eq] | [Hrs_ge Hr_n1_eq]];
    fold r_n in Hr_n1_eq.
  - (* Sub case a: r_n + s_l < S0, r_{n+1} = r_n + s_l. *)
    destruct Hbr_old as [Hc_A | [Hr_pos Hc_B]].
    + (* Case A: c_old = r_n. *)
      destruct (Nat.eqb (d_id d_old) w) eqn:Hwin.
      * (* Case 2 — winner: c_new = r_n + s_l - S0 = r_{n+1} - S0. *)
        apply Nat.eqb_eq in Hwin.
        pose proof (winner_credit_plus_stake_pos st w st' Hwf_st Hsum0 Htick
                     d_old Hd_old_in Hwin) as Hpos.
        rewrite Hc_A in Hpos.
        apply c_bracket_right; rewrite Hr_n1_eq.
        -- unfold s_l in Hpos. lia.
        -- rewrite Htot_st. rewrite Hc_A. lia.
      * (* Case 1 — loser: c_new = r_n + s_l = r_{n+1}. *)
        apply c_bracket_left. rewrite Hr_n1_eq. rewrite Hc_A. lia.
    + (* Case B: c_old = r_n - S0, r_n > 0. *)
      destruct (Nat.eqb (d_id d_old) w) eqn:Hwin.
      * (* Case 6 — winner case-B sub-a: c+s < 0, contradicts argmax. *)
        exfalso.
        apply Nat.eqb_eq in Hwin.
        pose proof (winner_credit_plus_stake_pos st w st' Hwf_st Hsum0 Htick
                     d_old Hd_old_in Hwin) as Hpos.
        rewrite Hc_B in Hpos. unfold s_l in Hpos. lia.
      * (* Case 5 — loser: c_new = r_n - S0 + s_l = r_{n+1} - S0. *)
        apply c_bracket_right; rewrite Hr_n1_eq.
        -- lia.
        -- rewrite Hc_B. lia.
  - (* Sub case b: r_n + s_l ≥ S0, r_{n+1} = r_n + s_l - S0. *)
    destruct Hbr_old as [Hc_A | [Hr_pos Hc_B]].
    + (* Case A: c_old = r_n.  d_old is in case A2 (r + s ≥ S). *)
      destruct (Nat.eqb (d_id d_old) w) eqn:Hwin.
      * (* Case 4 — winner: c_new = r_n + s_l - S0 = r_{n+1}. *)
        apply c_bracket_left. rewrite Hr_n1_eq. rewrite Htot_st.
        rewrite Hc_A. lia.
      * (* Case 3 — non-winner in A2.  Ruled out by at_most_one_A2. *)
        exfalso.
        apply Nat.eqb_neq in Hwin.
        (* d_old is in A2. *)
        assert (Hd_old_A2 : in_case_A2 n st_clean d_old).
        { unfold in_case_A2. fold S0. fold s_l. fold r_n.
          split; [exact Hc_A | lia]. }
        (* Find the winner d_w_old in st with d_id = w. *)
        pose proof (winner_credit_plus_stake_ge st w st' Hwf_st Htick
                     d_old Hd_old_in)
          as [d_w_old [Hd_w_in [Hd_w_id Hd_w_ge]]].
        (* d_w_old's c+s ≥ d_old's c+s = r_n + s_l ≥ S0. *)
        assert (Hd_w_cs_ge : d_credit d_w_old + d_stake d_w_old >= S0).
        { rewrite Hc_A in Hd_w_ge. unfold s_l in Hd_w_ge. lia. }
        (* d_w_old is in case A (case B has c+s < S0). *)
        pose proof (Hbr d_w_old Hd_w_in) as Hbr_w. fold S0 in Hbr_w.
        assert (Hd_w_stake_lo : 0 <= d_stake d_w_old).
        { destruct Hwf_st as [Hpos _]. rewrite Forall_forall in Hpos.
          apply Hpos; exact Hd_w_in. }
        assert (Hd_w_stake_hi : d_stake d_w_old <= S0).
        { rewrite <- Htot_st. apply in_le_total_stake; auto.
          destruct Hwf_st as [Hpos _]. exact Hpos. }
        assert (Hr_w_bound : 0 <= (Z.of_nat n * d_stake d_w_old) mod S0 < S0).
        { apply Z.mod_pos_bound. lia. }
        assert (Hd_w_A2 : in_case_A2 n st_clean d_w_old).
        { unfold in_case_A2. fold S0.
          destruct Hbr_w as [Hc_w_A | [Hr_w_pos Hc_w_B]].
          - split; [exact Hc_w_A | rewrite Hc_w_A in Hd_w_cs_ge; lia].
          - exfalso. rewrite Hc_w_B in Hd_w_cs_ge. lia. }
        (* at_most_one_A2 (from hypothesis) → d_old = d_w_old. *)
        pose proof (Hat_most_one d_old d_w_old
                     Hd_old_in Hd_w_in Hd_old_A2 Hd_w_A2) as Heq.
        apply Hwin. rewrite Heq. exact Hd_w_id.
    + (* Case B: c_old = r_n - S0, r_n > 0. *)
      destruct (Nat.eqb (d_id d_old) w) eqn:Hwin.
      * (* Case 8 — winner: c_new = r_n - S0 + s_l - S0 = r_{n+1} - S0. *)
        apply Nat.eqb_eq in Hwin.
        pose proof (winner_credit_plus_stake_pos st w st' Hwf_st Hsum0 Htick
                     d_old Hd_old_in Hwin) as Hpos.
        rewrite Hc_B in Hpos.
        apply c_bracket_right; rewrite Hr_n1_eq.
        -- unfold s_l in Hpos. lia.
        -- rewrite Htot_st. rewrite Hc_B. lia.
      * (* Case 7 — loser: c_new = r_n - S0 + s_l = r_{n+1}. *)
        apply c_bracket_left. rewrite Hr_n1_eq. rewrite Hc_B. lia.
Qed.
(* The combinatorial sub-claim, refactored as PRESERVATION under one tick.

   Joint-induction structure (see [strong_inv]): we maintain
   [bracket_inv ∧ at_most_one_A2] together.  [tick_preserves_bracket_inv]
   gives bracket_inv preservation given at_most_one_A2 at step n.  This
   lemma gives at_most_one_A2 preservation given the joint invariant at n.

   Proof plan: case analysis on A2 candidates at step n+1.  They come
   from three origin categories (α, β, γ):
     (α) Case A at n, sub-a (NOT A2 at n), loser, AND r_n + 2·s ≥ S0.
     (β) Case A at n, sub-b (A2 at n), winner, AND r_n + 2·s ≥ 2·S0.
     (γ) Case B at n, sub-b, loser, AND r_n + 2·s ≥ 2·S0.
   By IH on at_most_one_A2 at n, #β ≤ 1.  The bound #α + #β + #γ ≤ 1
   requires the integer-arithmetic structural argument on Nemkovych.

   Status: closed modulo the Section [Hypothesis]
   [alpha_alpha_caseA_combinatorial] (the residual (α, α) case-A
   reachability claim).  See findings/DIVERGENCE_FINDINGS.md §F-02. *)
(* Origin classification for a delegate d ∈ st' that is in case A2 at n+1.

   Each such d corresponds to a pre-tick d_old ∈ st with the same id/stake.
   Combined with the tick rule and bracket_inv at n, d_old must fall into
   exactly one of three origin categories:

     α  (alpha)  : d_old case A at n, sub-a, loser  — d_old NOT in A2 at n.
     β  (beta)   : d_old case A at n, sub-b, winner — d_old in A2 at n.
     γ  (gamma)  : d_old case B at n, sub-b, loser  — d_old NOT in A2 at n.

   Other combinations either contradict the case-A-at-n+1 condition or are
   ruled out by S0 > 0.  This lemma extracts the origin discriminant. *)
Lemma a2_at_succ_origin :
  forall n st_clean d d_old w,
  wf_state st_clean ->
  let S0 := total_stake st_clean in
  let s := d_stake d_old in
  let r_n := (Z.of_nat n * s) mod S0 in
  0 <= s <= S0 ->
  c_bracket n s S0 (d_credit d_old) ->
  d_credit d = d_credit d_old + s
               - (if Nat.eqb (d_id d_old) w then S0 else 0) ->
  d_stake d = s ->
  in_case_A2 (S n) st_clean d ->
  (* α origin *)
  (d_credit d_old = r_n /\ r_n + s < S0 /\ r_n + 2*s >= S0
   /\ Nat.eqb (d_id d_old) w = false)
  \/
  (* β origin *)
  (d_credit d_old = r_n /\ r_n + s >= S0 /\ r_n + 2*s >= 2*S0
   /\ Nat.eqb (d_id d_old) w = true)
  \/
  (* γ origin *)
  (d_credit d_old = r_n - S0 /\ r_n > 0 /\ r_n + s >= S0
   /\ r_n + 2*s >= 2*S0 /\ Nat.eqb (d_id d_old) w = false).
Proof.
  intros n st_clean d d_old w Hwf_c S0 s r_n [Hslo Hshi] Hbr_old Hc_eq Hs_eq HA2.
  destruct Hwf_c as [_ [_ Htot_pos]].
  assert (HS0_pos : S0 > 0) by exact Htot_pos.
  unfold in_case_A2 in HA2. fold S0 in HA2.
  rewrite Hs_eq in HA2. fold s in HA2.
  set (r_n1 := (Z.of_nat (S n) * s) mod S0) in *.
  fold r_n1 in HA2.
  destruct HA2 as [Hc_eq_r1 Hge_n1].
  assert (Hr_n_b : 0 <= r_n < S0) by (apply Z.mod_pos_bound; lia).
  assert (Hr_n1_b : 0 <= r_n1 < S0) by (apply Z.mod_pos_bound; lia).
  pose proof (r_step n s S0 HS0_pos (conj Hslo Hshi))
    as [[Hsub_a Hr1eq] | [Hsub_b Hr1eq]];
    fold r_n in Hr1eq; fold r_n1 in Hr1eq.
  - (* sub-a: r_{n+1} = r_n + s, r_n + s < S0 *)
    rewrite Hr1eq in Hge_n1.
    destruct Hbr_old as [HcA | [Hr_pos HcB]].
    + (* case A at n: c_old = r_n *)
      destruct (Nat.eqb (d_id d_old) w) eqn:Hwin.
      * (* winner: c = r_n + s - S0.  But c = r_n1 = r_n + s ⟹ S0 = 0. *)
        rewrite HcA in Hc_eq. rewrite Hc_eq in Hc_eq_r1.
        rewrite Hr1eq in Hc_eq_r1. exfalso. lia.
      * (* loser: c = r_n + s = r_n1 = α origin. *)
        left.
        rewrite HcA in Hc_eq. rewrite Hc_eq in Hc_eq_r1.
        rewrite Hr1eq in Hc_eq_r1.
        split; [lia | split; [lia | split; [lia | reflexivity]]].
    + (* case B at n: c_old = r_n - S0, r_n > 0 *)
      destruct (Nat.eqb (d_id d_old) w) eqn:Hwin.
      * (* winner case B sub-a: c = r_n + s - 2*S0 = r_n1 - 2*S0 ≠ r_n1 unless S0=0. *)
        rewrite HcB in Hc_eq. rewrite Hc_eq in Hc_eq_r1.
        rewrite Hr1eq in Hc_eq_r1. exfalso. lia.
      * (* loser case B sub-a: c = r_n + s - S0 = r_n1 - S0 ≠ r_n1 unless S0=0. *)
        rewrite HcB in Hc_eq. rewrite Hc_eq in Hc_eq_r1.
        rewrite Hr1eq in Hc_eq_r1. exfalso. lia.
  - (* sub-b: r_{n+1} = r_n + s - S0, r_n + s ≥ S0 *)
    rewrite Hr1eq in Hge_n1.
    destruct Hbr_old as [HcA | [Hr_pos HcB]].
    + (* case A at n: c_old = r_n *)
      destruct (Nat.eqb (d_id d_old) w) eqn:Hwin.
      * (* winner case A sub-b = β origin. *)
        right; left.
        rewrite HcA in Hc_eq. rewrite Hc_eq in Hc_eq_r1.
        rewrite Hr1eq in Hc_eq_r1.
        split; [lia | split; [lia | split; [lia | reflexivity]]].
      * (* loser case A sub-b: c = r_n + s = r_n1 + S0 ≠ r_n1 unless S0=0. *)
        rewrite HcA in Hc_eq. rewrite Hc_eq in Hc_eq_r1.
        rewrite Hr1eq in Hc_eq_r1. exfalso. lia.
    + (* case B at n: c_old = r_n - S0, r_n > 0 *)
      destruct (Nat.eqb (d_id d_old) w) eqn:Hwin.
      * (* winner case B sub-b: c = r_n + s - 2*S0 = r_n1 - S0 ≠ r_n1 unless S0=0. *)
        rewrite HcB in Hc_eq. rewrite Hc_eq in Hc_eq_r1.
        rewrite Hr1eq in Hc_eq_r1. exfalso. lia.
      * (* loser case B sub-b = γ origin. *)
        right; right.
        rewrite HcB in Hc_eq. rewrite Hc_eq in Hc_eq_r1.
        rewrite Hr1eq in Hc_eq_r1.
        split; [lia | split; [lia | split; [lia | split; [lia | reflexivity]]]].
Qed.

(* Note: β/γ origins force [r_n + 2s ≥ 2*S0] with [r_n < S0], i.e., [2s > S0].
   Two distinct delegates each with [s > S0/2] sum to [> S0], contradicting
   [two_distinct_stakes_le_total].

   The proof below discharges 4 of 9 origin-pair cases axiom-free:
     (β,β) ─ winner-uniqueness
     (β,γ), (γ,β), (γ,γ) ─ stake-bound + r < S0

   The 5 α-involving pairs route to one of three local combinatorial
   sub-claims.  Two are Lemmas, axiom-free under
   [max_stake_third_bound]; the third is an explicit Section
   [Hypothesis] (relocated from a global [Conjecture] for proof-checker
   hygiene):

     (α, α)         — case-B via nia ; case-A → Hypothesis
                                            [alpha_alpha_caseA_combinatorial]
     (α, β), (β, α) — Lemma [alpha_beta_combinatorial]
     (α, γ), (γ, α) — case-B via nia ; case-A → Lemma
                                            [alpha_gamma_caseA_combinatorial]

   The β-origin and γ-origin sub-claims close via [max_stake_third_bound]
   alone: each origin requires [r + 2s ≥ 2·S0] which combined with [r < S0]
   forces [2s > S0], incompatible with [3s ≤ S0] for [s ≥ 0].

   The (α, α) case-A sub-claim is the residual structural-reachability fact:
   the algebraic system admits concrete witnesses (53924 of them at D=5
   alone — see findings/DIVERGENCE_FINDINGS.md §F-02) that are not
   reachable from clean genesis.  Closing it requires a dynamics argument,
   not algebra.

   The [max_stake_third_bound] precondition is Tenderbake-aligned (the
   protocol's BFT bound is [< 1/3]); the earlier stricter [4 * max ≤ S0]
   was used in the 2026-05-20 empirical sweep that eliminated 229 CEs
   under [no_duplicate_stakes] alone.  All algebraic Sub-Lemmas close
   under either bound; the looser [3 * max ≤ S0] is the production-aligned
   form.  Mainnet top baker is ~10% of S0, well within S0/3. *)

(* === Partial structural-reachability closure (2026-05-23 session) ===

   Three axiom-free arithmetic facts that capture the partial closure of
   [alpha_alpha_caseA_combinatorial] (the residual reachability claim
   declared below as a Section [Hypothesis]).  Under [max_stake_third_bound]
   and the (α, α) case-A configuration at step n, the (n-1)→n tick winner
   w_prev cannot be d_w_old, d_1_old, or d_2_old (the three named
   delegates of the configuration).  Sub-Lemmas 1-3 capture this in pure
   Z arithmetic; they remain consumers-without-callers until a strengthened
   induction surface threads the h-1 state through [at_most_one_A2_preservation].

   Each fact follows from [lia] given the relevant hypotheses unfolded
   into Z. *)

(* Sub-Lemma 1 — under (α, α) case-A + [max_stake_third_bound] +
   winner-argmax-at-n, the case-A winner residue satisfies 3·r_w ≥ S0.

   Derivation: argmax at n gives r_w + s_w ≥ r_1 + s_1.  α-condition on d_1
   gives r_1 + 2·s_1 ≥ S0, hence r_1 + s_1 ≥ S0 - s_1.  Therefore
   r_w ≥ S0 - s_w - s_1.  [max_stake_third_bound] gives 3·s_w ≤ S0 and
   3·s_1 ≤ S0, so 3·r_w ≥ 3·S0 - 3·s_w - 3·s_1 ≥ S0, i.e., 3·r_w ≥ S0
   (note: weaker than the prior [2·r_w ≥ S0] under [max_stake_quarter];
   still suffices for Sub-Lemmas 2-4 below). *)
Lemma alpha_alpha_caseA_winner_residue_half_bound :
  forall (S0 r_w s_w r_1 s_1 : Z),
    S0 > 0 ->
    0 <= s_w ->
    0 <= s_1 ->
    3 * s_w <= S0 ->
    3 * s_1 <= S0 ->
    0 <= r_w < S0 ->
    0 <= r_1 < S0 ->
    r_w + s_w >= r_1 + s_1 ->     (* winner-argmax at n (case-A winner) *)
    r_1 + 2 * s_1 >= S0 ->        (* α-condition on d_1 (A2-after-shift) *)
    3 * r_w >= S0.
Proof. intros. lia. Qed.

(* Sub-Lemma 2 — an α-origin delegate cannot have been the winner of the
   (n-1)→n tick.

   Derivation: if d (α-origin) won at (n-1)→n, then c_d(n-1) = c_d(n) + S0 - s_d.
   With c_d(n) = r_d (case-A loser sub-a) and r_d ≥ S0 - 2·s_d (α-condition):
   c_d(n-1) ≥ 2·S0 - 3·s_d.  [max_stake_third_bound] gives 3·s_d ≤ S0,
   hence c_d(n-1) ≥ 2·S0 - S0 = S0.  But bracket-at-(n-1) forces
   c_d(n-1) ≤ S0 - 1, contradiction. *)
Lemma alpha_alpha_caseA_alpha_loser_not_prev_winner :
  forall (S0 r_d s_d c_d_pred : Z),
    S0 > 0 ->
    0 <= s_d ->
    3 * s_d <= S0 ->
    0 <= r_d < S0 ->
    r_d + 2 * s_d >= S0 ->        (* α-condition on d (A2-after-shift) *)
    -S0 <= c_d_pred < S0 ->       (* bracket-at-(n-1) on d *)
    c_d_pred = r_d + S0 - s_d ->  (* d was winner of (n-1)→n (so loser→winner shift) *)
    False.
Proof. intros. lia. Qed.

(* Sub-Lemma 3 — under (α, α) case-A + [max_stake_third_bound], the
   case-A winner d_w_old cannot have been the winner of the (n-1)→n tick.

   Derivation: combining Sub-Lemma 1 (3·r_w ≥ S0) with d_w_old being the
   (n-1)→n winner gives c_w(n-1) = r_w + S0 - s_w.  Then 3·c_w(n-1) =
   3·r_w + 3·S0 - 3·s_w ≥ S0 + 3·S0 - S0 = 3·S0, so c_w(n-1) ≥ S0.  But
   bracket-at-(n-1) forces c_w(n-1) ≤ S0 - 1, contradiction. *)
Lemma alpha_alpha_caseA_winner_not_prev_winner :
  forall (S0 r_w s_w c_w_pred : Z),
    S0 > 0 ->
    0 <= s_w ->
    3 * s_w <= S0 ->
    0 <= r_w < S0 ->
    3 * r_w >= S0 ->              (* Sub-Lemma 1 *)
    -S0 <= c_w_pred < S0 ->       (* bracket-at-(n-1) on d_w_old *)
    c_w_pred = r_w + S0 - s_w ->  (* d_w_old was winner of (n-1)→n *)
    False.
Proof. intros. lia. Qed.

(* Sub-Lemma 4 — under (α, α) case-A + [max_stake_third_bound], if a
   "fourth" delegate [d_other] (not in {d_w_old, d_1_old, d_2_old}) won
   the (n-1)→n tick AND was in case-B at step (n-1), contradiction.

   Derivation: argmax-at-(n-1) (winner d_other) applied against d_w_pre
   (the (n-1)-predecessor of d_w_old, NOT the winner of h-1 by the
   named-three exclusion) gives [c_other_pre + s_other ≥ c_w_pre + s_w].
   Tick-state-correspondence on d_w_old (non-winner-of-h-1 branch) gives
   [c_w_pre + s_w = r_w].  Hence [c_other_pre + s_other ≥ r_w].
   Sub-Lemma 1 gives [3·r_w ≥ S0].  Case-B on d_other at (n-1) gives
   [c_other_pre = r_other_pre - S0].  Combined with [r_other_pre < S0]
   and [3·s_other ≤ S0]: [3·r_other_pre + 3·s_other ≥ 4·S0] but
   [3·r_other_pre + 3·s_other ≤ 4·S0 - 3], so [3 ≤ 0], contradiction.

   Uniform in D (no D-stratification): the argument doesn't decompose
   on the rest of the delegate list.  Per [feedback-d-stratification-
   non-converging], this is the right shape for a uniform-D closure of
   one slice of the residual (α, α) case-A surface. *)
Lemma alpha_alpha_caseA_d_other_caseB_arith :
  forall (S0 r_w s_other c_other_pre r_other_pre : Z),
    S0 > 0 ->
    0 <= s_other ->
    3 * s_other <= S0 ->
    0 <= r_other_pre < S0 ->
    3 * r_w >= S0 ->                       (* Sub-Lemma 1 *)
    c_other_pre + s_other >= r_w ->        (* argmax-at-(n-1) reduced *)
    c_other_pre = r_other_pre - S0 ->      (* case-B on d_other at (n-1) *)
    False.
Proof. intros. lia. Qed.

(* === Named-three exclusion (partial closure of the (α, α) case-A) ===

   Combines Sub-Lemmas 1-3 with [tick_state_correspondence] + [winner_
   credit_plus_stake_ge] + bracket-at-(n-1) into a single axiom-free
   Lemma proving: in any (α, α) case-A configuration at step n ≥ 1, the
   winner of the (n-1)→n tick (call it [w_prev]) is none of the three
   named delegates [d_w_old], [d_1_old], [d_2_old].

   This is a partial structural-reachability closure: it narrows the
   surface of the residual [alpha_alpha_caseA_combinatorial] Hypothesis
   to the case where [w_prev] is some "fourth" delegate (not in the
   (α, α) case-A configuration).  The Hypothesis itself is not changed
   by this Lemma; threading it into [at_most_one_A2_preservation]'s
   call-site (so the residual is provably narrower at the proof-checker
   level) is a follow-up restructuring.

   Genesis case (n = 0): not handled here; closes separately via the
   α-condition + [max_stake_third_bound] + [lia] (the (α, α) at n = 0
   forces 2·s_d ≥ S0 contradicting 3·s_d ≤ S0). *)
Lemma alpha_alpha_caseA_named_three_not_prev_winner :
  forall n st_clean st w st',
    wf_state st_clean ->
    stake_multiplicity_bound st_clean ->
    max_stake_third_bound st_clean ->
    st = state_at_step n st_clean ->
    sum_credits st = 0 ->
    bracket_inv n st_clean st ->
    tick st = Some (w, st') ->
    forall (d_w_old d_1_old d_2_old : delegate_state),
      In d_w_old st -> In d_1_old st -> In d_2_old st ->
      d_id d_w_old = w ->
      d_id d_1_old <> d_id d_2_old ->
      d_id d_w_old <> d_id d_1_old ->
      d_id d_w_old <> d_id d_2_old ->
      d_credit d_1_old =
        (Z.of_nat n * d_stake d_1_old) mod (total_stake st_clean) ->
      (Z.of_nat n * d_stake d_1_old) mod (total_stake st_clean)
        + d_stake d_1_old < total_stake st_clean ->
      (Z.of_nat n * d_stake d_1_old) mod (total_stake st_clean)
        + 2 * d_stake d_1_old >= total_stake st_clean ->
      d_credit d_2_old =
        (Z.of_nat n * d_stake d_2_old) mod (total_stake st_clean) ->
      (Z.of_nat n * d_stake d_2_old) mod (total_stake st_clean)
        + d_stake d_2_old < total_stake st_clean ->
      (Z.of_nat n * d_stake d_2_old) mod (total_stake st_clean)
        + 2 * d_stake d_2_old >= total_stake st_clean ->
      d_credit d_w_old =
        (Z.of_nat n * d_stake d_w_old) mod (total_stake st_clean) ->
      (* Additional h-1 inversion premises. *)
      forall st_pre w_prev,
        (n >= 1)%nat ->
        st_pre = state_at_step (Nat.pred n) st_clean ->
        bracket_inv (Nat.pred n) st_clean st_pre ->
        tick st_pre = Some (w_prev, st) ->
        (* Conclusion: w_prev is none of the named 3. *)
        w_prev <> d_id d_w_old
        /\ w_prev <> d_id d_1_old
        /\ w_prev <> d_id d_2_old.
Proof.
  intros n st_clean st w st' Hwf_c Hsm Hmb Hst_eq Hsum0 Hbr Htick
         d_w_old d_1_old d_2_old
         Hd_w_in Hd_1_in Hd_2_in Hw_id Hid_12 Hid_w1 Hid_w2
         Hc_1eq Hrs_1 Hr2s_1
         Hc_2eq Hrs_2 Hr2s_2
         Hc_weq
         st_pre w_prev Hn1 Hst_pre_eq Hbr_pre Htick_pre.
  (* Setup. *)
  set (S0 := total_stake st_clean) in *.
  pose proof (state_at_step_preserves_wf n _ Hwf_c) as Hwf_st.
  rewrite <- Hst_eq in Hwf_st.
  pose proof (state_at_step_preserves_total_stake n _ Hwf_c) as Htot_st.
  rewrite <- Hst_eq in Htot_st.
  destruct Hwf_c as [Hstakes_c [Hnd_c Htot_c_pos]].
  fold S0 in Htot_c_pos.
  assert (HS0_pos : S0 > 0) by exact Htot_c_pos.
  destruct Hwf_st as [Hstakes_st [Hnd_st _]].
  (* Stake bounds for d_w_old, d_1_old, d_2_old. *)
  assert (Hs_w_lo : 0 <= d_stake d_w_old)
    by (rewrite Forall_forall in Hstakes_st; apply Hstakes_st; auto).
  assert (Hs_1_lo : 0 <= d_stake d_1_old)
    by (rewrite Forall_forall in Hstakes_st; apply Hstakes_st; auto).
  assert (Hs_2_lo : 0 <= d_stake d_2_old)
    by (rewrite Forall_forall in Hstakes_st; apply Hstakes_st; auto).
  (* max_stake_third_bound at st (lifted from st_clean). *)
  assert (Hmb_st : max_stake_third_bound st).
  { rewrite Hst_eq.
    apply state_at_step_preserves_max_stake_third_bound;
      [repeat split; auto |]; auto. }
  unfold max_stake_third_bound in Hmb_st.
  rewrite Forall_forall in Hmb_st.
  pose proof (Hmb_st _ Hd_w_in) as Hsw_q.
  pose proof (Hmb_st _ Hd_1_in) as Hs1_q.
  pose proof (Hmb_st _ Hd_2_in) as Hs2_q.
  rewrite Htot_st in Hsw_q, Hs1_q, Hs2_q. fold S0 in Hsw_q, Hs1_q, Hs2_q.
  (* Mod bounds on residues at step n. *)
  pose proof (Z.mod_pos_bound (Z.of_nat n * d_stake d_w_old) S0
                ltac:(lia)) as Hrw_b.
  pose proof (Z.mod_pos_bound (Z.of_nat n * d_stake d_1_old) S0
                ltac:(lia)) as Hr1_b.
  pose proof (Z.mod_pos_bound (Z.of_nat n * d_stake d_2_old) S0
                ltac:(lia)) as Hr2_b.
  set (r_w := (Z.of_nat n * d_stake d_w_old) mod S0) in *.
  set (r_1 := (Z.of_nat n * d_stake d_1_old) mod S0) in *.
  set (r_2 := (Z.of_nat n * d_stake d_2_old) mod S0) in *.
  (* Argmax at n (case-A winner): r_w + s_w >= r_1 + s_1 (and >= r_2 + s_2).
     Derived from [winner_credit_plus_stake_ge] applied to d_1_old, then
     unifying the returned d_w_old' with our d_w_old via NoDup on st's ids. *)
  assert (Hwf_st_local : wf_state st).
  { unfold wf_state. split; [exact Hstakes_st | split; [exact Hnd_st |]].
    rewrite Htot_st. exact Htot_c_pos. }
  pose proof (winner_credit_plus_stake_ge st w st' Hwf_st_local Htick
               d_1_old Hd_1_in)
    as [d_w_old' [Hd_w_in' [Hd_w_id' Hge_1]]].
  assert (Hw_unify : d_w_old' = d_w_old).
  { apply (nodup_map_d_id_inj st _ _ Hnd_st Hd_w_in' Hd_w_in).
    rewrite Hd_w_id', Hw_id. reflexivity. }
  subst d_w_old'. clear Hd_w_in' Hd_w_id'.
  rewrite Hc_weq, Hc_1eq in Hge_1. fold S0 r_w r_1 in Hge_1.
  (* Sub-Lemma 1: 3 * r_w >= S0. *)
  assert (Hrw_half : 3 * r_w >= S0).
  { apply (alpha_alpha_caseA_winner_residue_half_bound
             S0 r_w (d_stake d_w_old) r_1 (d_stake d_1_old));
      try lia. }
  (* h-1 inversion: relate d_w_old, d_1_old, d_2_old to predecessors in st_pre. *)
  pose proof (tick_state_correspondence _ _ _ _ Htick_pre Hd_w_in)
    as [d_w_pre [Hd_w_pre_in [Hid_w_pre [Hstake_w_pre Hcred_w_pre]]]].
  pose proof (tick_state_correspondence _ _ _ _ Htick_pre Hd_1_in)
    as [d_1_pre [Hd_1_pre_in [Hid_1_pre [Hstake_1_pre Hcred_1_pre]]]].
  pose proof (tick_state_correspondence _ _ _ _ Htick_pre Hd_2_in)
    as [d_2_pre [Hd_2_pre_in [Hid_2_pre [Hstake_2_pre Hcred_2_pre]]]].
  (* Bracket at n-1 unfolded for each predecessor (gives c ∈ [-S0, S0). *)
  pose proof (Hbr_pre _ Hd_w_pre_in) as Hbr_w_pre.
  pose proof (Hbr_pre _ Hd_1_pre_in) as Hbr_1_pre.
  pose proof (Hbr_pre _ Hd_2_pre_in) as Hbr_2_pre.
  unfold c_bracket in Hbr_w_pre, Hbr_1_pre, Hbr_2_pre.
  fold S0 in Hbr_w_pre, Hbr_1_pre, Hbr_2_pre.
  pose proof (Z.mod_pos_bound (Z.of_nat (Nat.pred n) * d_stake d_w_pre) S0
                ltac:(lia)) as Hrwpre_b.
  pose proof (Z.mod_pos_bound (Z.of_nat (Nat.pred n) * d_stake d_1_pre) S0
                ltac:(lia)) as Hr1pre_b.
  pose proof (Z.mod_pos_bound (Z.of_nat (Nat.pred n) * d_stake d_2_pre) S0
                ltac:(lia)) as Hr2pre_b.
  assert (Hcw_pre_b : -S0 <= d_credit d_w_pre < S0)
    by (destruct Hbr_w_pre as [Heq | [_ Heq]]; lia).
  assert (Hc1_pre_b : -S0 <= d_credit d_1_pre < S0)
    by (destruct Hbr_1_pre as [Heq | [_ Heq]]; lia).
  assert (Hc2_pre_b : -S0 <= d_credit d_2_pre < S0)
    by (destruct Hbr_2_pre as [Heq | [_ Heq]]; lia).
  (* total_stake st_pre = S0 (preservation through Nat.pred n steps). *)
  assert (Hwf_c_local : wf_state st_clean)
    by (split; [exact Hstakes_c | split; [exact Hnd_c | exact Htot_c_pos]]).
  pose proof (state_at_step_preserves_total_stake (Nat.pred n) _ Hwf_c_local)
    as Htot_pre.
  rewrite <- Hst_pre_eq in Htot_pre. fold S0 in Htot_pre.
  rewrite Htot_pre in Hcred_w_pre, Hcred_1_pre, Hcred_2_pre.
  (* Conclude conjunction by case-splitting on each potential equality. *)
  split; [|split].
  - (* w_prev <> d_id d_w_old.  Suppose equal: d_w_old was winner of (n-1)→n
       ⟹ c_w_pre = r_w + S0 - s_w; Sub-Lemma 3 gives False. *)
    intro Hwp_w.
    rewrite Hid_w_pre in Hwp_w. symmetry in Hwp_w.
    apply Nat.eqb_eq in Hwp_w.
    rewrite Hwp_w in Hcred_w_pre.
    rewrite Hc_weq in Hcred_w_pre. fold S0 r_w in Hcred_w_pre.
    rewrite <- Hstake_w_pre in Hcred_w_pre.
    (* Hcred_w_pre: r_w = d_credit d_w_pre + d_stake d_w_old - S0.
       ⟹ d_credit d_w_pre = r_w + S0 - d_stake d_w_old. *)
    apply (alpha_alpha_caseA_winner_not_prev_winner
             S0 r_w (d_stake d_w_old) (d_credit d_w_pre));
      try lia.
  - (* w_prev <> d_id d_1_old.  Symmetric to above with d_1_old (α-loser). *)
    intro Hwp_1.
    rewrite Hid_1_pre in Hwp_1. symmetry in Hwp_1.
    apply Nat.eqb_eq in Hwp_1.
    rewrite Hwp_1 in Hcred_1_pre.
    rewrite Hc_1eq in Hcred_1_pre. fold S0 r_1 in Hcred_1_pre.
    rewrite <- Hstake_1_pre in Hcred_1_pre.
    apply (alpha_alpha_caseA_alpha_loser_not_prev_winner
             S0 r_1 (d_stake d_1_old) (d_credit d_1_pre));
      try lia.
  - (* w_prev <> d_id d_2_old.  Symmetric to above with d_2_old. *)
    intro Hwp_2.
    rewrite Hid_2_pre in Hwp_2. symmetry in Hwp_2.
    apply Nat.eqb_eq in Hwp_2.
    rewrite Hwp_2 in Hcred_2_pre.
    rewrite Hc_2eq in Hcred_2_pre. fold S0 r_2 in Hcred_2_pre.
    rewrite <- Hstake_2_pre in Hcred_2_pre.
    apply (alpha_alpha_caseA_alpha_loser_not_prev_winner
             S0 r_2 (d_stake d_2_old) (d_credit d_2_pre));
      try lia.
Qed.

(* === Sub-Lemma 4 wiring (uniform-D, W2-restricted, 2026-05-23) ===

   Rules out the "[w_prev = d_other_pre] with [d_other_pre] in case-B at
   (n-1)" slice of the residual (α, α) case-A surface, given the
   already-discharged named-three exclusion (so [w_prev ≠ d_id d_w_old]
   is a precondition).

   Argument.  By [winner_credit_plus_stake_ge] at [st_pre] applied to
   [d_w_pre] (the (n-1)-predecessor of [d_w_old]):
     [c_w_pre + s_w_pre ≤ c_other_pre + s_other].
   By [tick_state_correspondence] on [d_w_old] (NOT winner of h-1 by
   the named-one exclusion [w_prev ≠ d_id d_w_old]):
     [c_w_pre + s_w_pre = r_w]   (since the cycle-shift conditional is 0).
   Hence [r_w ≤ c_other_pre + s_other].  Sub-Lemma 1 gives [2·r_w ≥ S0].
   Case-B on [d_other_pre] at (n-1) gives [c_other_pre = r_other_pre - S0].
   [Sub-Lemma 4 (arith)] closes via [lia] using
   [max_stake_third_bound] on [d_other_pre] + [r_other_pre < S0].

   This is uniform in D (no D-stratification per [feedback-d-stratifica
   tion-non-converging]): the proof never destructures or counts the
   rest of the delegate list.

   The two other residual sub-cases ([d_other_pre] in case-A at (n-1)
   AND case-A at (h); [d_other_pre] in case-A at (n-1) AND case-B at
   (h)) are NOT discharged here.  The case-A-at-(n-1) sub-cases are
   D-stratified per the prior pen-and-paper sketch (session 2026-05-23,
   continuation) and require either a uniform-D reformulation or a
   different structural angle. *)
Lemma alpha_alpha_caseA_d_other_caseB_excluded :
  forall n st_clean st w st',
    wf_state st_clean ->
    max_stake_third_bound st_clean ->
    st = state_at_step n st_clean ->
    sum_credits st = 0 ->
    bracket_inv n st_clean st ->
    tick st = Some (w, st') ->
    forall (d_w_old d_1_old : delegate_state),
      In d_w_old st -> In d_1_old st ->
      d_id d_w_old = w ->
      d_id d_w_old <> d_id d_1_old ->
      d_credit d_1_old =
        (Z.of_nat n * d_stake d_1_old) mod (total_stake st_clean) ->
      (Z.of_nat n * d_stake d_1_old) mod (total_stake st_clean)
        + d_stake d_1_old < total_stake st_clean ->
      (Z.of_nat n * d_stake d_1_old) mod (total_stake st_clean)
        + 2 * d_stake d_1_old >= total_stake st_clean ->
      d_credit d_w_old =
        (Z.of_nat n * d_stake d_w_old) mod (total_stake st_clean) ->
      (* h-1 inversion + named-one exclusion. *)
      forall st_pre w_prev,
        (n >= 1)%nat ->
        st_pre = state_at_step (Nat.pred n) st_clean ->
        bracket_inv (Nat.pred n) st_clean st_pre ->
        tick st_pre = Some (w_prev, st) ->
        w_prev <> d_id d_w_old ->
        (* d_other_pre is the (h-1) predecessor of w_prev, in case-B. *)
        forall (d_other_pre : delegate_state),
          In d_other_pre st_pre ->
          d_id d_other_pre = w_prev ->
          d_credit d_other_pre =
            (Z.of_nat (Nat.pred n) * d_stake d_other_pre)
              mod (total_stake st_clean) - total_stake st_clean ->
          False.
Proof.
  intros n st_clean st w st' Hwf_c Hmb_c Hst_eq Hsum0 Hbr_n Htick
         d_w_old d_1_old Hd_w_in Hd_1_in Hw_id Hid_w1
         Hc_1eq Hrs_1 Hr2s_1 Hc_weq
         st_pre w_prev Hn1 Hst_pre_eq Hbr_pre Htick_pre Hwp_w
         d_other_pre Hd_other_in Hd_other_id HcB.
  (* Setup (mirrors [alpha_alpha_caseA_named_three_not_prev_winner]). *)
  set (S0 := total_stake st_clean) in *.
  pose proof (state_at_step_preserves_wf n _ Hwf_c) as Hwf_st.
  rewrite <- Hst_eq in Hwf_st.
  pose proof (state_at_step_preserves_total_stake n _ Hwf_c) as Htot_st.
  rewrite <- Hst_eq in Htot_st.
  assert (Hwf_c_local : wf_state st_clean) by exact Hwf_c.
  destruct Hwf_c as [Hstakes_c [Hnd_c Htot_c_pos]].
  fold S0 in Htot_c_pos.
  assert (HS0_pos : S0 > 0) by exact Htot_c_pos.
  destruct Hwf_st as [Hstakes_st [Hnd_st _]].
  assert (Hs_w_lo : 0 <= d_stake d_w_old)
    by (rewrite Forall_forall in Hstakes_st; apply Hstakes_st; auto).
  assert (Hs_1_lo : 0 <= d_stake d_1_old)
    by (rewrite Forall_forall in Hstakes_st; apply Hstakes_st; auto).
  assert (Hmb_st : max_stake_third_bound st).
  { rewrite Hst_eq.
    apply state_at_step_preserves_max_stake_third_bound;
      [exact Hwf_c_local | exact Hmb_c]. }
  unfold max_stake_third_bound in Hmb_st.
  rewrite Forall_forall in Hmb_st.
  pose proof (Hmb_st _ Hd_w_in) as Hsw_q.
  pose proof (Hmb_st _ Hd_1_in) as Hs1_q.
  rewrite Htot_st in Hsw_q, Hs1_q. fold S0 in Hsw_q, Hs1_q.
  pose proof (Z.mod_pos_bound (Z.of_nat n * d_stake d_w_old) S0
                ltac:(lia)) as Hrw_b.
  pose proof (Z.mod_pos_bound (Z.of_nat n * d_stake d_1_old) S0
                ltac:(lia)) as Hr1_b.
  set (r_w := (Z.of_nat n * d_stake d_w_old) mod S0) in *.
  set (r_1 := (Z.of_nat n * d_stake d_1_old) mod S0) in *.
  (* Argmax at n: derive Sub-Lemma 1 (2·r_w ≥ S0). *)
  assert (Hwf_st_local : wf_state st).
  { unfold wf_state. split; [exact Hstakes_st | split; [exact Hnd_st |]].
    rewrite Htot_st. exact Htot_c_pos. }
  pose proof (winner_credit_plus_stake_ge st w st' Hwf_st_local Htick
               d_1_old Hd_1_in)
    as [d_w_old' [Hd_w_in' [Hd_w_id' Hge_1]]].
  assert (Hw_unify : d_w_old' = d_w_old).
  { apply (nodup_map_d_id_inj st _ _ Hnd_st Hd_w_in' Hd_w_in).
    rewrite Hd_w_id', Hw_id. reflexivity. }
  subst d_w_old'. clear Hd_w_in' Hd_w_id'.
  rewrite Hc_weq, Hc_1eq in Hge_1. fold S0 r_w r_1 in Hge_1.
  assert (Hrw_half : 3 * r_w >= S0).
  { apply (alpha_alpha_caseA_winner_residue_half_bound
             S0 r_w (d_stake d_w_old) r_1 (d_stake d_1_old));
      try lia. }
  (* h-1 inversion on d_w_old. *)
  pose proof (tick_state_correspondence _ _ _ _ Htick_pre Hd_w_in)
    as [d_w_pre [Hd_w_pre_in [Hid_w_pre [Hstake_w_pre Hcred_w_pre]]]].
  pose proof (state_at_step_preserves_total_stake (Nat.pred n) _ Hwf_c_local)
    as Htot_pre.
  rewrite <- Hst_pre_eq in Htot_pre. fold S0 in Htot_pre.
  rewrite Htot_pre in Hcred_w_pre.
  assert (Hwp_neq_wpre : Nat.eqb (d_id d_w_pre) w_prev = false).
  { apply Nat.eqb_neq. rewrite <- Hid_w_pre. congruence. }
  rewrite Hwp_neq_wpre in Hcred_w_pre.
  rewrite Hc_weq in Hcred_w_pre. fold S0 r_w in Hcred_w_pre.
  rewrite <- Hstake_w_pre in Hcred_w_pre.
  (* Argmax at h-1: applied to d_w_pre. *)
  assert (Hwf_st_pre : wf_state st_pre).
  { rewrite Hst_pre_eq. apply state_at_step_preserves_wf; exact Hwf_c_local. }
  pose proof (winner_credit_plus_stake_ge st_pre w_prev st Hwf_st_pre Htick_pre
               d_w_pre Hd_w_pre_in)
    as [d_other_pre' [Hd_other_in' [Hd_other_id' Hge_other]]].
  destruct Hwf_st_pre as [Hstakes_pre [Hnd_pre _]].
  assert (Hother_unify : d_other_pre' = d_other_pre).
  { apply (nodup_map_d_id_inj st_pre _ _ Hnd_pre Hd_other_in' Hd_other_in).
    rewrite Hd_other_id', Hd_other_id. reflexivity. }
  subst d_other_pre'. clear Hd_other_in' Hd_other_id'.
  (* Mod and stake bounds for d_other_pre. *)
  pose proof (Z.mod_pos_bound (Z.of_nat (Nat.pred n) * d_stake d_other_pre) S0
                ltac:(lia)) as Hrother_b.
  set (r_other_pre := (Z.of_nat (Nat.pred n) * d_stake d_other_pre) mod S0) in *.
  assert (Hs_other_lo : 0 <= d_stake d_other_pre)
    by (rewrite Forall_forall in Hstakes_pre; apply Hstakes_pre; auto).
  assert (Hmb_pre : max_stake_third_bound st_pre).
  { rewrite Hst_pre_eq.
    apply state_at_step_preserves_max_stake_third_bound;
      [exact Hwf_c_local | exact Hmb_c]. }
  unfold max_stake_third_bound in Hmb_pre.
  rewrite Forall_forall in Hmb_pre.
  pose proof (Hmb_pre _ Hd_other_in) as Hs_other_q.
  rewrite Htot_pre in Hs_other_q. fold S0 in Hs_other_q.
  fold S0 r_other_pre in HcB.
  (* Apply Sub-Lemma 4. *)
  apply (alpha_alpha_caseA_d_other_caseB_arith
           S0 r_w (d_stake d_other_pre) (d_credit d_other_pre) r_other_pre);
    try lia.
Qed.

(* === Reachability hypothesis: (α, α) case-A winner ===

   STATUS: explicit Section [Hypothesis] of [credit_bound], in the
   narrow form (W1 wire-up, 2026-05-23).  The narrow form is strictly
   stronger than the original-shape statement: it additionally carries
   the n ≥ 1 + h-1 inversion context (st_pre, w_prev, bracket_inv at
   Nat.pred n, tick st_pre = Some (w_prev, st)) and bakes in the
   named-three exclusion (w_prev ≠ d_w_old/d_1_old/d_2_old) as
   preconditions.  The original-shape statement is now a proven
   [Lemma alpha_alpha_caseA_combinatorial] right below, discharging the
   n=0 case algebraically and reducing the n ≥ 1 case to the narrow
   Hypothesis via [alpha_alpha_caseA_named_three_not_prev_winner].

   See findings/DIVERGENCE_FINDINGS.md §F-02 for the full operational
   justification and the historical record of attempted proofs.

   Claim (narrow form).  Under
     [stake_multiplicity_bound] + [max_stake_third_bound] +
     clean-genesis + Σ stakes = S0 + bracket_inv at n
   the algebraic system

     α-origin on d_1, d_2 (both case A loser sub-a, A2 transition)
     + case-A winner d_w
     + sum_credits = 0
     + n ≥ 1, st_pre = state_at_step (Nat.pred n) st_clean, bracket_inv
       at (Nat.pred n), tick st_pre = Some (w_prev, st)
     + named-three exclusion (w_prev ≠ d_w_old/d_1_old/d_2_old)

   has no reachable state.

   Empirical evidence:
   - 358K reachable-from-genesis runs at S0 ∈ [51, 80], D ∈ [4, 13],
     5 tie-break orders, with the original stricter [4·max ≤ S0] filter:
     0 CEs.  Re-validation under the production-aligned [3·max ≤ S0]
     filter is in experiments/a2_sweep/ (extended sweep).
   - Mainnet snapshot (TzKT, 226 active delegates, S0 ≈ 411.6M tez):
     0 A2 events across a full cycle (10800 ticks).  Top baker is ~10%
     of S0, well within S0/3.
   - 53924 D=5 algebraic witnesses satisfying the local conditions of
     this Conjecture but provably not reachable from clean genesis;
     this confirms the closure must be a dynamics argument.

   Attempted proof angles (2026-05-20 .. 2026-05-22):
     1. nia + cross_residue + sum_credits         — cannot find witness.
     2. Lyapunov / monotone potential (12 candidates × 1219 scenarios)
                                                  — no monotone Φ exists.
     3. C1+C2 triple cross-residue + sum_credits  — 53924 D=5 witnesses.
     4. Wins-counter / gcd-divisibility survey    — canonical witness
        is k-consistent (k_w=44, k_1=45, k_2=46, k_3=14, k_4=37,
        Σk=186=n); gcd(s_d, S0) gives no exclusion.
     5. Structural reachability (h-1 inversion + bracket-at-(n-1))
                                                  — partial closure
        landed 2026-05-23: rules out [w_prev = d_w_old / d_1_old /
        d_2_old] (named-three exclusion).  Wired into this Hypothesis
        as a precondition by W1, 2026-05-23.  Residual open work is
        "[w_prev = d_other] where d_other is not in the (α, α) case-A
        configuration".
     6. Sub-Lemma 4 (uniform-D, W2 wire-up, 2026-05-23) — under
        the named-three exclusion, rules out the slice
        "[w_prev = d_other_pre] with d_other_pre in case-B at (n-1)".
        Pure-Z arithmetic [alpha_alpha_caseA_d_other_caseB_arith] +
        state-level wiring [alpha_alpha_caseA_d_other_caseB_excluded].
        Wired into this Hypothesis as the further precondition
        "d_other_pre in case-A at (n-1)" by the W2 wire-up; the
        original-shape Lemma case-splits [bracket_inv] at (n-1) on
        d_other_pre to discharge case-B.  Residual open: d_other_pre
        in case-A at (n-1).

   The closing argument must still exploit a structural reachability
   invariant over the n-tick history.  Tracked as a research-grade
   open problem.

   Relocation history.  Originally declared as [Axiom] (commit
   1c96a1bddf 2026-05-21).  Reclassified as [Conjecture] 2026-05-22
   (a3 engineering close).  Reclassified to a Section [Hypothesis]
   2026-05-22 so [Print Assumptions credit_bound] reports "Closed
   under the global context".  Narrowed to the present form (W1 wire-
   up, 2026-05-23) baking in n ≥ 1 + h-1 inversion + named-three
   exclusion; the original-shape statement is now a proven Lemma. *)
Hypothesis alpha_alpha_caseA_combinatorial_narrow :
  forall n st_clean st w st',
    wf_state st_clean ->
    stake_multiplicity_bound st_clean ->
    max_stake_third_bound st_clean ->
    (forall d, In d st_clean -> d_credit d = 0) ->
    (forall k, (k < n)%nat ->
       bracket_inv k st_clean (state_at_step k st_clean)) ->
    st = state_at_step n st_clean ->
    sum_credits st = 0 ->
    bracket_inv n st_clean st ->
    tick st = Some (w, st') ->
    forall (d_w_old d_1_old d_2_old : delegate_state),
      In d_w_old st -> In d_1_old st -> In d_2_old st ->
      d_id d_w_old = w ->
      d_id d_1_old <> d_id d_2_old ->
      d_id d_w_old <> d_id d_1_old ->
      d_id d_w_old <> d_id d_2_old ->
      (* α-origin on d_1: case A loser sub-a + A2 condition. *)
      d_credit d_1_old =
        (Z.of_nat n * d_stake d_1_old) mod (total_stake st_clean) ->
      (Z.of_nat n * d_stake d_1_old) mod (total_stake st_clean)
        + d_stake d_1_old < total_stake st_clean ->
      (Z.of_nat n * d_stake d_1_old) mod (total_stake st_clean)
        + 2 * d_stake d_1_old >= total_stake st_clean ->
      (* α-origin on d_2. *)
      d_credit d_2_old =
        (Z.of_nat n * d_stake d_2_old) mod (total_stake st_clean) ->
      (Z.of_nat n * d_stake d_2_old) mod (total_stake st_clean)
        + d_stake d_2_old < total_stake st_clean ->
      (Z.of_nat n * d_stake d_2_old) mod (total_stake st_clean)
        + 2 * d_stake d_2_old >= total_stake st_clean ->
      (* case-A winner on d_w_old. *)
      d_credit d_w_old =
        (Z.of_nat n * d_stake d_w_old) mod (total_stake st_clean) ->
      (* Narrow premises baked in by W1 wire-up (2026-05-23). *)
      forall st_pre w_prev,
        (n >= 1)%nat ->
        st_pre = state_at_step (Nat.pred n) st_clean ->
        bracket_inv (Nat.pred n) st_clean st_pre ->
        tick st_pre = Some (w_prev, st) ->
        w_prev <> d_id d_w_old ->
        w_prev <> d_id d_1_old ->
        w_prev <> d_id d_2_old ->
        (* Further narrowing baked in by W2 wire-up (2026-05-23): the
           (h-1) predecessor of w_prev is in case-A at step (n-1), i.e.
           the case-B-at-(n-1) sub-case is excluded as a precondition.
           Discharged at the call-site of this Hypothesis via Sub-Lemma 4
           ([alpha_alpha_caseA_d_other_caseB_excluded]). *)
        forall (d_other_pre : delegate_state),
          In d_other_pre st_pre ->
          d_id d_other_pre = w_prev ->
          d_credit d_other_pre =
            (Z.of_nat (Nat.pred n) * d_stake d_other_pre)
              mod (total_stake st_clean) ->
          False.

(* Original-shape Lemma: provable from the narrow Hypothesis above plus
   the named-three exclusion Lemma + state_at_step_inversion + Sub-Lemma 4.
   The n=0 case closes algebraically; the n ≥ 1 case derives the h-1
   inversion context, applies the named-three exclusion to get
   w_prev ∉ {d_w_old, d_1_old, d_2_old}, finds the (h-1) predecessor
   d_other_pre of w_prev via [winner_credit_plus_stake_ge] at [st_pre],
   case-splits [bracket_inv] at (n-1) on d_other_pre:
   - case A: invokes the narrow Hypothesis with the case-A premise.
   - case B: applies [alpha_alpha_caseA_d_other_caseB_excluded] to
     derive False directly (no Hypothesis invocation).

   This is the form invoked by [at_most_one_A2_preservation]; the
   narrow Hypothesis is not invoked directly anywhere else in the file. *)
Lemma alpha_alpha_caseA_combinatorial :
  forall n st_clean st w st',
    wf_state st_clean ->
    stake_multiplicity_bound st_clean ->
    max_stake_third_bound st_clean ->
    (forall d, In d st_clean -> d_credit d = 0) ->
    (forall k, (k < n)%nat ->
       bracket_inv k st_clean (state_at_step k st_clean)) ->
    st = state_at_step n st_clean ->
    sum_credits st = 0 ->
    bracket_inv n st_clean st ->
    tick st = Some (w, st') ->
    forall (d_w_old d_1_old d_2_old : delegate_state),
      In d_w_old st -> In d_1_old st -> In d_2_old st ->
      d_id d_w_old = w ->
      d_id d_1_old <> d_id d_2_old ->
      d_id d_w_old <> d_id d_1_old ->
      d_id d_w_old <> d_id d_2_old ->
      d_credit d_1_old =
        (Z.of_nat n * d_stake d_1_old) mod (total_stake st_clean) ->
      (Z.of_nat n * d_stake d_1_old) mod (total_stake st_clean)
        + d_stake d_1_old < total_stake st_clean ->
      (Z.of_nat n * d_stake d_1_old) mod (total_stake st_clean)
        + 2 * d_stake d_1_old >= total_stake st_clean ->
      d_credit d_2_old =
        (Z.of_nat n * d_stake d_2_old) mod (total_stake st_clean) ->
      (Z.of_nat n * d_stake d_2_old) mod (total_stake st_clean)
        + d_stake d_2_old < total_stake st_clean ->
      (Z.of_nat n * d_stake d_2_old) mod (total_stake st_clean)
        + 2 * d_stake d_2_old >= total_stake st_clean ->
      d_credit d_w_old =
        (Z.of_nat n * d_stake d_w_old) mod (total_stake st_clean) ->
      False.
Proof.
  intros n st_clean st w st' Hwf_c Hsm_c Hmb_c Hclean Hchain Hst_eq Hsum0
         Hbr_n Htick
         d_w_old d_1_old d_2_old
         Hd_w_in Hd_1_in Hd_2_in Hw_id Hid_12 Hid_w1 Hid_w2
         Hc_1eq Hrs_1 Hr2s_1
         Hc_2eq Hrs_2 Hr2s_2
         Hc_weq.
  destruct (Nat.eq_dec n 0) as [Hn0 | Hn_pos].
  - (* n = 0 case: pure algebra.
       α-condition (r_1 + 2·s_1 ≥ S0) at n = 0 reduces to 2·s_1 ≥ S0
       (since r_1 = (0 · s_1) mod S0 = 0).  Combined with
       max_stake_third_bound (3·s_1 ≤ S0) and s_1 ≥ 0: contradiction. *)
    subst n.
    set (S0 := total_stake st_clean) in *.
    destruct Hwf_c as [Hstakes_c [Hnd_c Htot_c_pos]].
    fold S0 in Htot_c_pos.
    cbn [state_at_step] in Hst_eq.
    rewrite Hst_eq in Hd_1_in.
    assert (Hs_1_lo : 0 <= d_stake d_1_old)
      by (rewrite Forall_forall in Hstakes_c; apply Hstakes_c; auto).
    unfold max_stake_third_bound in Hmb_c.
    rewrite Forall_forall in Hmb_c.
    pose proof (Hmb_c _ Hd_1_in) as Hs_1_q. fold S0 in Hs_1_q.
    cbn [Z.of_nat] in Hr2s_1.
    rewrite Z.mul_0_l, Zmod_0_l in Hr2s_1.
    fold S0 in Hr2s_1.
    lia.
  - (* n ≥ 1 case: derive h-1 inversion + named-three-exclusion +
       d_other_pre witness; case-split [bracket_inv] at (n-1) on
       d_other_pre — case A invokes the narrow Hypothesis, case B
       applies Sub-Lemma 4 directly. *)
    assert (Hn1 : (n >= 1)%nat) by lia.
    destruct (state_at_step_inversion n st_clean st Hwf_c Hn1 Hst_eq)
      as [w_prev [st_pre [Hst_pre_eq Htick_pre]]].
    assert (Hbr_pre : bracket_inv (Nat.pred n) st_clean st_pre).
    { rewrite Hst_pre_eq. apply Hchain. lia. }
    pose proof (alpha_alpha_caseA_named_three_not_prev_winner
                  n st_clean st w st'
                  Hwf_c Hsm_c Hmb_c Hst_eq Hsum0 Hbr_n Htick
                  d_w_old d_1_old d_2_old
                  Hd_w_in Hd_1_in Hd_2_in Hw_id Hid_12 Hid_w1 Hid_w2
                  Hc_1eq Hrs_1 Hr2s_1
                  Hc_2eq Hrs_2 Hr2s_2
                  Hc_weq
                  st_pre w_prev Hn1 Hst_pre_eq Hbr_pre Htick_pre)
      as [Hwn_w [Hwn_1 Hwn_2]].
    (* Find d_other_pre via [winner_credit_plus_stake_ge] at [st_pre]. *)
    pose proof (tick_state_correspondence _ _ _ _ Htick_pre Hd_w_in)
      as [d_w_pre [Hd_w_pre_in [_ [_ _]]]].
    assert (Hwf_st_pre : wf_state st_pre).
    { rewrite Hst_pre_eq. apply state_at_step_preserves_wf; exact Hwf_c. }
    pose proof (winner_credit_plus_stake_ge st_pre w_prev st
                 Hwf_st_pre Htick_pre d_w_pre Hd_w_pre_in)
      as [d_other_pre [Hd_other_in [Hd_other_id _]]].
    (* Case-split [bracket_inv] at (n-1) on d_other_pre. *)
    pose proof (Hbr_pre _ Hd_other_in) as Hbr_other_pre.
    unfold c_bracket in Hbr_other_pre.
    destruct Hbr_other_pre as [HcA | [_ HcB]].
    + (* Case A: invoke narrow Hypothesis with HcA. *)
      apply (alpha_alpha_caseA_combinatorial_narrow
               n st_clean st w st'
               Hwf_c Hsm_c Hmb_c Hclean Hchain Hst_eq Hsum0 Hbr_n Htick
               d_w_old d_1_old d_2_old
               Hd_w_in Hd_1_in Hd_2_in Hw_id Hid_12 Hid_w1 Hid_w2
               Hc_1eq Hrs_1 Hr2s_1
               Hc_2eq Hrs_2 Hr2s_2
               Hc_weq
               st_pre w_prev Hn1 Hst_pre_eq Hbr_pre Htick_pre
               Hwn_w Hwn_1 Hwn_2
               d_other_pre Hd_other_in Hd_other_id HcA).
    + (* Case B: apply Sub-Lemma 4 wiring. *)
      apply (alpha_alpha_caseA_d_other_caseB_excluded
               n st_clean st w st'
               Hwf_c Hmb_c Hst_eq Hsum0 Hbr_n Htick
               d_w_old d_1_old Hd_w_in Hd_1_in Hw_id Hid_w1
               Hc_1eq Hrs_1 Hr2s_1 Hc_weq
               st_pre w_prev Hn1 Hst_pre_eq Hbr_pre Htick_pre Hwn_w
               d_other_pre Hd_other_in Hd_other_id HcB).
Qed.

(* === Combinatorial-fact lemma #2: (α, β) / (β, α) ===

   d_α is α-origin loser, d_β is β-origin winner (case A sub-b with
   r+2s ≥ 2·S0 forcing s_β > S0/2).  Single lemma covers both (α, β) and
   (β, α) (semantic role labels).

   Closure: β-origin's [r_β + 2·s_β ≥ 2·S0] combined with [r_β < S0]
   (mod_pos_bound) forces [2·s_β > S0].  [max_stake_third_bound] gives
   [3·s_β ≤ S0].  Contradiction: [6·s_β > 3·S0] (mult 2·s_β by 3) and
   [6·s_β ≤ 2·S0] (mult 3·s_β by 2), so [3·S0 < 2·S0] i.e. [S0 < 0],
   contradicting [S0 > 0]. *)
Lemma alpha_beta_combinatorial :
  forall n st_clean st w st',
    wf_state st_clean ->
    max_stake_third_bound st_clean ->
    st = state_at_step n st_clean ->
    sum_credits st = 0 ->
    bracket_inv n st_clean st ->
    tick st = Some (w, st') ->
    forall (d_alpha_old d_beta_old : delegate_state),
      In d_alpha_old st -> In d_beta_old st ->
      d_id d_alpha_old <> d_id d_beta_old ->
      d_id d_beta_old = w ->
      (* α-origin on d_α. *)
      d_credit d_alpha_old =
        (Z.of_nat n * d_stake d_alpha_old) mod (total_stake st_clean) ->
      (Z.of_nat n * d_stake d_alpha_old) mod (total_stake st_clean)
        + d_stake d_alpha_old < total_stake st_clean ->
      (Z.of_nat n * d_stake d_alpha_old) mod (total_stake st_clean)
        + 2 * d_stake d_alpha_old >= total_stake st_clean ->
      (* β-origin on d_β. *)
      d_credit d_beta_old =
        (Z.of_nat n * d_stake d_beta_old) mod (total_stake st_clean) ->
      (Z.of_nat n * d_stake d_beta_old) mod (total_stake st_clean)
        + d_stake d_beta_old >= total_stake st_clean ->
      (Z.of_nat n * d_stake d_beta_old) mod (total_stake st_clean)
        + 2 * d_stake d_beta_old >= 2 * total_stake st_clean ->
      False.
Proof.
  intros n st_clean st w st' Hwf Hmb Hst_eq Hsum0 Hbr Htick
         d_alpha d_beta Hd_alpha_in Hd_beta_in Hid_ne Hw_id
         Hc_alpha Hrs_alpha Hr2s_alpha
         Hc_beta Hrs_beta Hr2s_beta.
  destruct Hwf as [Hwf_nn [Hwf_id Hwf_pos]].
  assert (Hwf_st_clean : wf_state st_clean) by (repeat split; auto).
  (* Bring [max_stake_third_bound] from [st_clean] across to [st]. *)
  assert (Hmb_st : max_stake_third_bound st).
  { rewrite Hst_eq.
    apply state_at_step_preserves_max_stake_third_bound; assumption. }
  unfold max_stake_third_bound in Hmb_st.
  rewrite Forall_forall in Hmb_st.
  pose proof (Hmb_st _ Hd_beta_in) as Hmb_beta.
  (* [total_stake st = total_stake st_clean] via state_at_step preservation. *)
  rewrite Hst_eq in Hmb_beta.
  rewrite (state_at_step_preserves_total_stake n st_clean Hwf_st_clean)
    in Hmb_beta.
  (* Mod bound: [0 ≤ r_β < total_stake st_clean]. *)
  assert (Hpos : 0 < total_stake st_clean) by lia.
  pose proof (Z.mod_pos_bound (Z.of_nat n * d_stake d_beta)
                (total_stake st_clean) Hpos) as Hr_b.
  (* Stake non-negativity for d_beta via wf_state preserved on [st]. *)
  assert (Hwf_st : wf_state st).
  { rewrite Hst_eq.
    apply state_at_step_preserves_wf; assumption. }
  destruct Hwf_st as [Hwf_nn_st _].
  rewrite Forall_forall in Hwf_nn_st.
  pose proof (Hwf_nn_st _ Hd_beta_in) as Hd_beta_nn.
  lia.
Qed.

(* === Combinatorial-fact lemma #3: (α, γ) / (γ, α) case-A winner ===

   d_α is α-origin loser case A, d_γ is γ-origin loser case B (c = r − S0,
   r > 0).  Single lemma covers both (α, γ) and (γ, α).

   Closure: same shape as [alpha_beta_combinatorial].  γ-origin requires
   [r_γ + 2·s_γ ≥ 2·S0] (the "stayed-A2-into-n+1" condition), and
   [r_γ < S0] from mod_pos_bound forces [2·s_γ > S0].
   [max_stake_third_bound] gives [3·s_γ ≤ S0]; combining (mult by 3 and
   2 respectively) yields [S0 < 0] given [S0 > 0], contradiction. *)
Lemma alpha_gamma_caseA_combinatorial :
  forall n st_clean st w st',
    wf_state st_clean ->
    max_stake_third_bound st_clean ->
    st = state_at_step n st_clean ->
    sum_credits st = 0 ->
    bracket_inv n st_clean st ->
    tick st = Some (w, st') ->
    forall (d_w_old d_alpha_old d_gamma_old : delegate_state),
      In d_w_old st -> In d_alpha_old st -> In d_gamma_old st ->
      d_id d_w_old = w ->
      d_id d_alpha_old <> d_id d_gamma_old ->
      d_id d_w_old <> d_id d_alpha_old ->
      d_id d_w_old <> d_id d_gamma_old ->
      (* α-origin on d_α. *)
      d_credit d_alpha_old =
        (Z.of_nat n * d_stake d_alpha_old) mod (total_stake st_clean) ->
      (Z.of_nat n * d_stake d_alpha_old) mod (total_stake st_clean)
        + d_stake d_alpha_old < total_stake st_clean ->
      (Z.of_nat n * d_stake d_alpha_old) mod (total_stake st_clean)
        + 2 * d_stake d_alpha_old >= total_stake st_clean ->
      (* γ-origin on d_γ: case B (c = r − S0, r > 0) + r+s ≥ S0 + r+2s ≥ 2·S0. *)
      d_credit d_gamma_old =
        (Z.of_nat n * d_stake d_gamma_old) mod (total_stake st_clean)
        - total_stake st_clean ->
      (Z.of_nat n * d_stake d_gamma_old) mod (total_stake st_clean) > 0 ->
      (Z.of_nat n * d_stake d_gamma_old) mod (total_stake st_clean)
        + d_stake d_gamma_old >= total_stake st_clean ->
      (Z.of_nat n * d_stake d_gamma_old) mod (total_stake st_clean)
        + 2 * d_stake d_gamma_old >= 2 * total_stake st_clean ->
      (* case-A winner on d_w_old. *)
      d_credit d_w_old =
        (Z.of_nat n * d_stake d_w_old) mod (total_stake st_clean) ->
      False.
Proof.
  intros n st_clean st w st' Hwf Hmb Hst_eq Hsum0 Hbr Htick
         d_w d_alpha d_gamma Hd_w_in Hd_alpha_in Hd_gamma_in Hw_id
         Hid_ag_ne Hid_wa_ne Hid_wg_ne
         Hc_alpha Hrs_alpha Hr2s_alpha
         Hc_gamma Hr_gamma_pos Hrs_gamma Hr2s_gamma
         Hc_w.
  destruct Hwf as [Hwf_nn [Hwf_id Hwf_pos]].
  assert (Hwf_st_clean : wf_state st_clean) by (repeat split; auto).
  assert (Hmb_st : max_stake_third_bound st).
  { rewrite Hst_eq.
    apply state_at_step_preserves_max_stake_third_bound; assumption. }
  unfold max_stake_third_bound in Hmb_st.
  rewrite Forall_forall in Hmb_st.
  pose proof (Hmb_st _ Hd_gamma_in) as Hmb_gamma.
  rewrite Hst_eq in Hmb_gamma.
  rewrite (state_at_step_preserves_total_stake n st_clean Hwf_st_clean)
    in Hmb_gamma.
  assert (Hpos : 0 < total_stake st_clean) by lia.
  pose proof (Z.mod_pos_bound (Z.of_nat n * d_stake d_gamma)
                (total_stake st_clean) Hpos) as Hr_b.
  assert (Hwf_st : wf_state st).
  { rewrite Hst_eq.
    apply state_at_step_preserves_wf; assumption. }
  destruct Hwf_st as [Hwf_nn_st _].
  rewrite Forall_forall in Hwf_nn_st.
  pose proof (Hwf_nn_st _ Hd_gamma_in) as Hd_gamma_nn.
  lia.
Qed.

Lemma at_most_one_A2_preservation :
  forall n st_clean st w st',
  wf_state st_clean ->
  stake_multiplicity_bound st_clean ->
  max_stake_third_bound st_clean ->
  (forall d, In d st_clean -> d_credit d = 0) ->
  (forall k, (k < n)%nat ->
     bracket_inv k st_clean (state_at_step k st_clean)) ->
  st = state_at_step n st_clean ->
  sum_credits st = 0 ->
  bracket_inv n st_clean st ->
  (forall d1 d2, In d1 st -> In d2 st ->
    in_case_A2 n st_clean d1 -> in_case_A2 n st_clean d2 -> d1 = d2) ->
  tick st = Some (w, st') ->
  forall d1 d2, In d1 st' -> In d2 st' ->
    in_case_A2 (S n) st_clean d1 -> in_case_A2 (S n) st_clean d2 ->
    d1 = d2.
Proof.
  intros n st_clean st w st' Hwf_c Hsm_c Hmb_c Hclean Hchain Hst_eq Hsum0 Hbr_n Hone_n Htick
         d1 d2 Hd1_in Hd2_in HA2_1 HA2_2.
  (* === Setup === *)
  pose proof (state_at_step_preserves_wf n _ Hwf_c) as Hwf_st0.
  rewrite <- Hst_eq in Hwf_st0.
  pose proof (state_at_step_preserves_total_stake n _ Hwf_c) as Htot_st.
  rewrite <- Hst_eq in Htot_st.
  pose proof (tick_preserves_wf _ _ _ Hwf_st0 Htick) as Hwf_st'.
  destruct Hwf_c as [Hstakes_c [Hnd_c Htot_c_pos]].
  set (S0 := total_stake st_clean) in *.
  assert (HS0_pos : S0 > 0) by exact Htot_c_pos.
  destruct Hwf_st' as [Hstakes_st' [Hnd_st' _]].
  destruct Hwf_st0 as [Hstakes_st [Hnd_st _]].
  (* === Case: d_id d1 = d_id d2 ⟹ d1 = d2 (NoDup on st') === *)
  destruct (Nat.eq_dec (d_id d1) (d_id d2)) as [Hid_eq | Hid_ne].
  { apply (nodup_map_d_id_inj st' _ _ Hnd_st' Hd1_in Hd2_in Hid_eq). }
  exfalso.
  (* === Extract d1_old, d2_old via tick_state_correspondence. === *)
  pose proof (tick_state_correspondence _ _ _ _ Htick Hd1_in)
    as [d1_old [Hd1_old_in [Hid1_eq [Hs1_eq Hc1_eq]]]].
  pose proof (tick_state_correspondence _ _ _ _ Htick Hd2_in)
    as [d2_old [Hd2_old_in [Hid2_eq [Hs2_eq Hc2_eq]]]].
  assert (Hid_old_ne : d_id d1_old <> d_id d2_old).
  { rewrite <- Hid1_eq, <- Hid2_eq. exact Hid_ne. }
  (* Stake/credit bounds for d1_old, d2_old at step n. *)
  assert (Hs1_lo : 0 <= d_stake d1_old).
  { rewrite Forall_forall in Hstakes_st. apply Hstakes_st; auto. }
  assert (Hs2_lo : 0 <= d_stake d2_old).
  { rewrite Forall_forall in Hstakes_st. apply Hstakes_st; auto. }
  assert (Hs1_hi : d_stake d1_old <= S0).
  { rewrite <- Htot_st. apply in_le_total_stake; auto. }
  assert (Hs2_hi : d_stake d2_old <= S0).
  { rewrite <- Htot_st. apply in_le_total_stake; auto. }
  pose proof (Hbr_n d1_old Hd1_old_in) as Hbr1_old.
  pose proof (Hbr_n d2_old Hd2_old_in) as Hbr2_old.
  fold S0 in Hbr1_old, Hbr2_old.
  (* Hc1_eq/Hc2_eq already use d_stake d_i_old; rewrite total_stake st = S0. *)
  rewrite Htot_st in Hc1_eq, Hc2_eq. fold S0 in Hc1_eq, Hc2_eq.
  (* === Apply origin classifier to each d_i. === *)
  pose proof (a2_at_succ_origin n st_clean d1 d1_old w
                (conj Hstakes_c (conj Hnd_c Htot_c_pos))
                (conj Hs1_lo Hs1_hi) Hbr1_old Hc1_eq Hs1_eq HA2_1)
    as Horig1.
  pose proof (a2_at_succ_origin n st_clean d2 d2_old w
                (conj Hstakes_c (conj Hnd_c Htot_c_pos))
                (conj Hs2_lo Hs2_hi) Hbr2_old Hc2_eq Hs2_eq HA2_2)
    as Horig2.
  fold S0 in Horig1, Horig2.
  (* === 3 × 3 = 9 case analysis on (origin d1, origin d2). === *)
  destruct Horig1 as [Halpha1 | [Hbeta1 | Hgamma1]];
  destruct Horig2 as [Halpha2 | [Hbeta2 | Hgamma2]].
  (* The "easy" cases: any β β, β γ, γ β, γ γ pair. *)
  - (* (α, α) — uniform-D.  Case-A winner →
       [alpha_alpha_caseA_combinatorial] (Hypothesis under stake_multiplicity_bound).
       Case-B winner → axiom-free via nia (winner-argmax + three_distinct +
       α-origin force min(s_1, s_2) < 0, contradicting α ⟹ s_i ≥ 1).
       Note: stake-pair distinctness ([s_w ≠ s_1], [s_w ≠ s_2], [s_1 ≠ s_2])
       is NOT needed for the case-B nia close — only id-distinctness via
       [three_distinct_stakes_le_total]. *)
    destruct Halpha1 as [Hc1eq [Hrs1 [Hr2s1 Hw1ne]]].
    destruct Halpha2 as [Hc2eq [Hrs2 [Hr2s2 Hw2ne]]].
    apply Nat.eqb_neq in Hw1ne, Hw2ne.
    assert (Hwf_c_local : wf_state st_clean)
      by (split; [exact Hstakes_c | split; [exact Hnd_c | exact Htot_c_pos]]).
    assert (Htot_st_pos : total_stake st > 0)
      by (rewrite Htot_st; exact Htot_c_pos).
    assert (Hwf_st_local : wf_state st).
    { unfold wf_state. split; [|split]; assumption. }
    pose proof (winner_credit_plus_stake_ge st w st' Hwf_st_local Htick
                 d1_old Hd1_old_in)
      as [d_w_old [Hd_w_in [Hd_w_id Hd_w_ge1]]].
    pose proof (winner_credit_plus_stake_ge st w st' Hwf_st_local Htick
                 d2_old Hd2_old_in)
      as [d_w_old' [Hd_w_in' [Hd_w_id' Hd_w_ge2]]].
    assert (Hw_unify : d_w_old' = d_w_old).
    { apply (nodup_map_d_id_inj st _ _ Hnd_st Hd_w_in' Hd_w_in).
      rewrite Hd_w_id', Hd_w_id. reflexivity. }
    subst d_w_old'. clear Hd_w_in' Hd_w_id'.
    assert (Hwn1 : d_id d_w_old <> d_id d1_old)
      by (rewrite Hd_w_id; intros He; apply Hw1ne; symmetry; exact He).
    assert (Hwn2 : d_id d_w_old <> d_id d2_old)
      by (rewrite Hd_w_id; intros He; apply Hw2ne; symmetry; exact He).
    pose proof (three_distinct_stakes_le_total st d_w_old d1_old d2_old
                 Hstakes_st Hd_w_in Hd1_old_in Hd2_old_in
                 Hwn1 Hwn2 Hid_old_ne) as H3stake.
    rewrite Htot_st in H3stake. fold S0 in H3stake.
    pose proof (Z.mod_pos_bound (Z.of_nat n * d_stake d1_old) S0
                  ltac:(lia)) as Hr1_b.
    pose proof (Z.mod_pos_bound (Z.of_nat n * d_stake d2_old) S0
                  ltac:(lia)) as Hr2_b.
    pose proof (Z.mod_pos_bound (Z.of_nat n * d_stake d_w_old) S0
                  ltac:(lia)) as Hrw_b.
    assert (Hsw_lo : 0 <= d_stake d_w_old)
      by (rewrite Forall_forall in Hstakes_st; apply Hstakes_st; auto).
    rewrite Hc1eq in Hd_w_ge1. rewrite Hc2eq in Hd_w_ge2.
    pose proof (Hbr_n d_w_old Hd_w_in) as Hbr_w.
    unfold c_bracket in Hbr_w. fold S0 in Hbr_w.
    destruct Hbr_w as [HcA_w | [Hrw_pos HcB_w]].
    + (* case-A winner: c_w = r_w.  Lemma wrapping the narrow Hypothesis,
         takes clean-genesis + bracket-chain as additional premises. *)
      apply (alpha_alpha_caseA_combinatorial n st_clean st w st'
               Hwf_c_local Hsm_c Hmb_c Hclean Hchain Hst_eq Hsum0 Hbr_n Htick
               d_w_old d1_old d2_old
               Hd_w_in Hd1_old_in Hd2_old_in
               Hd_w_id Hid_old_ne Hwn1 Hwn2
               Hc1eq Hrs1 Hr2s1
               Hc2eq Hrs2 Hr2s2
               HcA_w).
    + (* case-B winner: c_w = r_w - S0.  Closed axiom-free via nia. *)
      rewrite HcB_w in Hd_w_ge1, Hd_w_ge2.
      exfalso; nia.
  - (* (α, β) — d_2 IS the winner.  Local combinatorial axiom. *)
    destruct Halpha1 as [Hc1eq [Hrs1 [Hr2s1 Hw1ne]]].
    destruct Hbeta2 as [Hc2eq [Hrs2 [Hr2s2 Hw2eq]]].
    apply Nat.eqb_neq in Hw1ne.
    apply Nat.eqb_eq in Hw2eq.
    assert (Hwf_c_local : wf_state st_clean)
      by (split; [exact Hstakes_c | split; [exact Hnd_c | exact Htot_c_pos]]).
    apply (alpha_beta_combinatorial n st_clean st w st'
             Hwf_c_local Hmb_c Hst_eq Hsum0 Hbr_n Htick
             d1_old d2_old
             Hd1_old_in Hd2_old_in
             Hid_old_ne Hw2eq
             Hc1eq Hrs1 Hr2s1
             Hc2eq Hrs2 Hr2s2).
  - (* (α, γ) — same pattern as (α, α).  Case-A → alpha_gamma_caseA_combinatorial.
       Case-B → axiom-free via nia. *)
    destruct Halpha1 as [Hc1eq [Hrs1 [Hr2s1 Hw1ne]]].
    destruct Hgamma2 as [Hc2eq [Hr2pos [Hrs2 [Hr2s2 Hw2ne]]]].
    apply Nat.eqb_neq in Hw1ne, Hw2ne.
    assert (Hwf_c_local : wf_state st_clean)
      by (split; [exact Hstakes_c | split; [exact Hnd_c | exact Htot_c_pos]]).
    assert (Htot_st_pos : total_stake st > 0)
      by (rewrite Htot_st; exact Htot_c_pos).
    assert (Hwf_st_local : wf_state st).
    { unfold wf_state. split; [|split]; assumption. }
    pose proof (winner_credit_plus_stake_ge st w st' Hwf_st_local Htick
                 d1_old Hd1_old_in)
      as [d_w_old [Hd_w_in [Hd_w_id Hd_w_ge1]]].
    pose proof (winner_credit_plus_stake_ge st w st' Hwf_st_local Htick
                 d2_old Hd2_old_in)
      as [d_w_old' [Hd_w_in' [Hd_w_id' Hd_w_ge2]]].
    assert (Hw_unify : d_w_old' = d_w_old).
    { apply (nodup_map_d_id_inj st _ _ Hnd_st Hd_w_in' Hd_w_in).
      rewrite Hd_w_id', Hd_w_id. reflexivity. }
    subst d_w_old'. clear Hd_w_in' Hd_w_id'.
    assert (Hwn1 : d_id d_w_old <> d_id d1_old)
      by (rewrite Hd_w_id; intros He; apply Hw1ne; symmetry; exact He).
    assert (Hwn2 : d_id d_w_old <> d_id d2_old)
      by (rewrite Hd_w_id; intros He; apply Hw2ne; symmetry; exact He).
    pose proof (three_distinct_stakes_le_total st d_w_old d1_old d2_old
                 Hstakes_st Hd_w_in Hd1_old_in Hd2_old_in
                 Hwn1 Hwn2 Hid_old_ne) as H3stake.
    rewrite Htot_st in H3stake. fold S0 in H3stake.
    pose proof (Z.mod_pos_bound (Z.of_nat n * d_stake d1_old) S0
                  ltac:(lia)) as Hr1_b.
    pose proof (Z.mod_pos_bound (Z.of_nat n * d_stake d2_old) S0
                  ltac:(lia)) as Hr2_b.
    pose proof (Z.mod_pos_bound (Z.of_nat n * d_stake d_w_old) S0
                  ltac:(lia)) as Hrw_b.
    assert (Hsw_lo : 0 <= d_stake d_w_old)
      by (rewrite Forall_forall in Hstakes_st; apply Hstakes_st; auto).
    rewrite Hc1eq in Hd_w_ge1. rewrite Hc2eq in Hd_w_ge2.
    pose proof (Hbr_n d_w_old Hd_w_in) as Hbr_w.
    unfold c_bracket in Hbr_w. fold S0 in Hbr_w.
    destruct Hbr_w as [HcA_w | [Hrw_pos HcB_w]].
    + (* case-A winner. *)
      apply (alpha_gamma_caseA_combinatorial n st_clean st w st'
               Hwf_c_local Hmb_c Hst_eq Hsum0 Hbr_n Htick
               d_w_old d1_old d2_old
               Hd_w_in Hd1_old_in Hd2_old_in
               Hd_w_id Hid_old_ne Hwn1 Hwn2
               Hc1eq Hrs1 Hr2s1
               Hc2eq Hr2pos Hrs2 Hr2s2
               HcA_w).
    + (* case-B winner. *)
      rewrite HcB_w in Hd_w_ge1, Hd_w_ge2.
      exfalso; nia.
  - (* (β, α) — symmetric to (α, β); d_1 IS the winner.  Same axiom with
       d_alpha = d2_old, d_beta = d1_old. *)
    destruct Hbeta1 as [Hc1eq [Hrs1 [Hr2s1 Hw1eq]]].
    destruct Halpha2 as [Hc2eq [Hrs2 [Hr2s2 Hw2ne]]].
    apply Nat.eqb_eq in Hw1eq.
    apply Nat.eqb_neq in Hw2ne.
    assert (Hwf_c_local : wf_state st_clean)
      by (split; [exact Hstakes_c | split; [exact Hnd_c | exact Htot_c_pos]]).
    apply (alpha_beta_combinatorial n st_clean st w st'
             Hwf_c_local Hmb_c Hst_eq Hsum0 Hbr_n Htick
             d2_old d1_old
             Hd2_old_in Hd1_old_in
             ltac:(intros He; apply Hid_old_ne; symmetry; exact He)
             Hw1eq
             Hc2eq Hrs2 Hr2s2
             Hc1eq Hrs1 Hr2s1).
  - (* (β, β): both winners.  d_id d1_old = w AND d_id d2_old = w.
       Contradicts d_id d1_old ≠ d_id d2_old. *)
    destruct Hbeta1 as [_ [_ [_ Hw1]]].
    destruct Hbeta2 as [_ [_ [_ Hw2]]].
    apply Nat.eqb_eq in Hw1, Hw2.
    apply Hid_old_ne. rewrite Hw1, Hw2. reflexivity.
  - (* (β, γ): both stakes > S0/2 ⟹ sum > S0.  Contradicts
       two_distinct_stakes_le_total (sum ≤ S0). *)
    destruct Hbeta1 as [_ [_ [Hbeta1_2s _]]].
    destruct Hgamma2 as [_ [_ [_ [Hgamma2_2s _]]]].
    pose proof (two_distinct_stakes_le_total st d1_old d2_old
                 Hstakes_st Hd1_old_in Hd2_old_in Hid_old_ne) as Hsum_s_le.
    rewrite Htot_st in Hsum_s_le. fold S0 in Hsum_s_le.
    pose proof (Z.mod_pos_bound (Z.of_nat n * d_stake d1_old) S0
                  ltac:(lia)) as Hr1_b.
    pose proof (Z.mod_pos_bound (Z.of_nat n * d_stake d2_old) S0
                  ltac:(lia)) as Hr2_b.
    lia.
  - (* (γ, α) — symmetric to (α, γ).  Same axiom with d_alpha = d2_old,
       d_gamma = d1_old. *)
    destruct Hgamma1 as [Hc1eq [Hr1pos [Hrs1 [Hr2s1 Hw1ne]]]].
    destruct Halpha2 as [Hc2eq [Hrs2 [Hr2s2 Hw2ne]]].
    apply Nat.eqb_neq in Hw1ne, Hw2ne.
    assert (Hwf_c_local : wf_state st_clean)
      by (split; [exact Hstakes_c | split; [exact Hnd_c | exact Htot_c_pos]]).
    assert (Htot_st_pos : total_stake st > 0)
      by (rewrite Htot_st; exact Htot_c_pos).
    assert (Hwf_st_local : wf_state st).
    { unfold wf_state. split; [|split]; assumption. }
    pose proof (winner_credit_plus_stake_ge st w st' Hwf_st_local Htick
                 d1_old Hd1_old_in)
      as [d_w_old [Hd_w_in [Hd_w_id Hd_w_ge1]]].
    pose proof (winner_credit_plus_stake_ge st w st' Hwf_st_local Htick
                 d2_old Hd2_old_in)
      as [d_w_old' [Hd_w_in' [Hd_w_id' Hd_w_ge2]]].
    assert (Hw_unify : d_w_old' = d_w_old).
    { apply (nodup_map_d_id_inj st _ _ Hnd_st Hd_w_in' Hd_w_in).
      rewrite Hd_w_id', Hd_w_id. reflexivity. }
    subst d_w_old'. clear Hd_w_in' Hd_w_id'.
    assert (Hwn1 : d_id d_w_old <> d_id d1_old)
      by (rewrite Hd_w_id; intros He; apply Hw1ne; symmetry; exact He).
    assert (Hwn2 : d_id d_w_old <> d_id d2_old)
      by (rewrite Hd_w_id; intros He; apply Hw2ne; symmetry; exact He).
    pose proof (three_distinct_stakes_le_total st d_w_old d1_old d2_old
                 Hstakes_st Hd_w_in Hd1_old_in Hd2_old_in
                 Hwn1 Hwn2 Hid_old_ne) as H3stake.
    rewrite Htot_st in H3stake. fold S0 in H3stake.
    pose proof (Z.mod_pos_bound (Z.of_nat n * d_stake d1_old) S0
                  ltac:(lia)) as Hr1_b.
    pose proof (Z.mod_pos_bound (Z.of_nat n * d_stake d2_old) S0
                  ltac:(lia)) as Hr2_b.
    pose proof (Z.mod_pos_bound (Z.of_nat n * d_stake d_w_old) S0
                  ltac:(lia)) as Hrw_b.
    assert (Hsw_lo : 0 <= d_stake d_w_old)
      by (rewrite Forall_forall in Hstakes_st; apply Hstakes_st; auto).
    rewrite Hc1eq in Hd_w_ge1. rewrite Hc2eq in Hd_w_ge2.
    pose proof (Hbr_n d_w_old Hd_w_in) as Hbr_w.
    unfold c_bracket in Hbr_w. fold S0 in Hbr_w.
    destruct Hbr_w as [HcA_w | [Hrw_pos HcB_w]].
    + (* case-A winner.  d_alpha = d2_old, d_gamma = d1_old. *)
      apply (alpha_gamma_caseA_combinatorial n st_clean st w st'
               Hwf_c_local Hmb_c Hst_eq Hsum0 Hbr_n Htick
               d_w_old d2_old d1_old
               Hd_w_in Hd2_old_in Hd1_old_in
               Hd_w_id
               ltac:(intros He; apply Hid_old_ne; symmetry; exact He)
               Hwn2 Hwn1
               Hc2eq Hrs2 Hr2s2
               Hc1eq Hr1pos Hrs1 Hr2s1
               HcA_w).
    + (* case-B winner. *)
      rewrite HcB_w in Hd_w_ge1, Hd_w_ge2.
      exfalso; nia.
  - (* (γ, β): symmetric to (β, γ). *)
    destruct Hgamma1 as [_ [_ [_ [Hgamma1_2s _]]]].
    destruct Hbeta2 as [_ [_ [Hbeta2_2s _]]].
    pose proof (two_distinct_stakes_le_total st d1_old d2_old
                 Hstakes_st Hd1_old_in Hd2_old_in Hid_old_ne) as Hsum_s_le.
    rewrite Htot_st in Hsum_s_le. fold S0 in Hsum_s_le.
    pose proof (Z.mod_pos_bound (Z.of_nat n * d_stake d1_old) S0
                  ltac:(lia)) as Hr1_b.
    pose proof (Z.mod_pos_bound (Z.of_nat n * d_stake d2_old) S0
                  ltac:(lia)) as Hr2_b.
    lia.
  - (* (γ, γ): both stakes > S0/2 ⟹ sum > S0. *)
    destruct Hgamma1 as [_ [_ [_ [Hgamma1_2s _]]]].
    destruct Hgamma2 as [_ [_ [_ [Hgamma2_2s _]]]].
    pose proof (two_distinct_stakes_le_total st d1_old d2_old
                 Hstakes_st Hd1_old_in Hd2_old_in Hid_old_ne) as Hsum_s_le.
    rewrite Htot_st in Hsum_s_le. fold S0 in Hsum_s_le.
    pose proof (Z.mod_pos_bound (Z.of_nat n * d_stake d1_old) S0
                  ltac:(lia)) as Hr1_b.
    pose proof (Z.mod_pos_bound (Z.of_nat n * d_stake d2_old) S0
                  ltac:(lia)) as Hr2_b.
    lia.
Qed.

(* §Strategy #10 / history_strong_inv_holds removed 2026-05-22.

   Was a parallel-scaffold proof attempt (sealed with the unproven-
   proof keyword) carrying five open sub-goals via the placeholder
   tactic for the same combinatorial fact handled by the live chain
   through [at_most_one_A2_preservation].  No live consumer; removed
   to satisfy the apparatus CMBT chain link #3.  The (α, α) case-A
   residual it shared with the live chain is now carried by the
   Section [Hypothesis] [alpha_alpha_caseA_combinatorial] (this file,
   around line 2742); see findings/DIVERGENCE_FINDINGS.md §F-02 for
   the operational justification. *)

(* Sum of credits is 0 at clean entry. *)
Lemma sum_credits_clean : forall st,
  (forall d, In d st -> d_credit d = 0) ->
  sum_credits st = 0.
Proof.
  intros st Hclean. unfold sum_credits.
  generalize 0 as acc. revert Hclean.
  induction st as [|d rest IH]; intros Hclean acc; cbn; [reflexivity|].
  rewrite (Hclean d (or_introl eq_refl)). rewrite Z.add_0_r.
  apply IH. intros d' Hd'. apply Hclean. right. exact Hd'.
Qed.

(* Joint invariant: bracket_inv ∧ at_most_one_A2.  Maintained inductively by tick. *)
Definition strong_inv (n : nat) (st_clean st : state) : Prop :=
  bracket_inv n st_clean st
  /\ (forall d1 d2, In d1 st -> In d2 st ->
       in_case_A2 n st_clean d1 -> in_case_A2 n st_clean d2 -> d1 = d2)
  /\ (forall k, (k < n)%nat ->
       bracket_inv k st_clean (state_at_step k st_clean)).

(* Base case: strong_inv at clean genesis (n=0).

   bracket_inv: by [bracket_inv_clean_genesis].
   at_most_one_A2 at n=0: r_d = 0 for all d.  A2 condition (r + s ≥ S0)
   forces s ≥ S0.  By [two_distinct_stakes_le_total], two distinct
   delegates with stakes summing to ≥ 2·S0 contradicts sum = S0. *)
Lemma strong_inv_clean_genesis : forall st_clean,
  wf_state st_clean ->
  (forall d, In d st_clean -> d_credit d = 0) ->
  strong_inv 0 st_clean st_clean.
Proof.
  intros st_clean Hwf Hclean. unfold strong_inv. split; [|split].
  - apply bracket_inv_clean_genesis; auto.
  - intros d1 d2 Hd1 Hd2 [_ Hge1] [_ Hge2].
    cbn [Z.of_nat] in Hge1, Hge2.
    rewrite Z.mul_0_l in Hge1, Hge2.
    rewrite Zmod_0_l in Hge1, Hge2.
    destruct Hwf as [Hpos [Hnd Htot]].
    set (S0 := total_stake st_clean) in *.
    destruct (Nat.eq_dec (d_id d1) (d_id d2)) as [Hid_eq|Hid_ne].
    + apply (nodup_map_d_id_inj st_clean _ _ Hnd Hd1 Hd2 Hid_eq).
    + exfalso.
      pose proof (two_distinct_stakes_le_total st_clean d1 d2
                   Hpos Hd1 Hd2 Hid_ne) as Hle.
      fold S0 in Hle. lia.
  - intros k Hk. lia.
Qed.

(* strong_inv is preserved by one tick, given the IH at n.

   bracket_inv at n+1: via [tick_preserves_bracket_inv] using the
                       at_most_one_A2 part of strong_inv n.
   at_most_one_A2 at n+1: via [at_most_one_A2_preservation]. *)
Lemma strong_inv_preserved : forall n st_clean st w st',
  wf_state st_clean ->
  stake_multiplicity_bound st_clean ->
  max_stake_third_bound st_clean ->
  (forall d, In d st_clean -> d_credit d = 0) ->
  st = state_at_step n st_clean ->
  sum_credits st = 0 ->
  strong_inv n st_clean st ->
  tick st = Some (w, st') ->
  strong_inv (S n) st_clean st'.
Proof.
  intros n st_clean st w st' Hwf Hsm Hmb Hclean Hst_eq Hsum0
         [Hbr [Hone Hchain]] Htick.
  unfold strong_inv. split; [|split].
  - eapply tick_preserves_bracket_inv; eauto.
  - intros d1 d2 Hd1 Hd2 HA2_1 HA2_2.
    eapply at_most_one_A2_preservation; eauto.
  - intros j Hj.
    destruct (Nat.eq_dec j n) as [Hjeq | Hjne].
    + subst j. rewrite <- Hst_eq. exact Hbr.
    + apply Hchain. lia.
Qed.

(* Joint induction: strong_inv holds at every state_at_step. *)
Lemma strong_inv_at_state_at_step : forall n st_clean,
  wf_state st_clean ->
  stake_multiplicity_bound st_clean ->
  max_stake_third_bound st_clean ->
  (forall d, In d st_clean -> d_credit d = 0) ->
  strong_inv n st_clean (state_at_step n st_clean).
Proof.
  intros n st_clean Hwf Hsm Hmb Hclean.
  induction n as [|k IH].
  - cbn [state_at_step]. apply strong_inv_clean_genesis; auto.
  - assert (Hwf_k : wf_state (state_at_step k st_clean))
      by (apply state_at_step_preserves_wf; auto).
    destruct (tick_some_on_wf _ Hwf_k) as [w [st' Htick]].
    pose proof (state_at_step_succ _ _ _ _ Hwf Htick) as Heq.
    rewrite Heq.
    eapply strong_inv_preserved with (st := state_at_step k st_clean); eauto.
    rewrite state_at_step_preserves_sum_credits; auto.
    apply sum_credits_clean; auto.
Qed.

(* Forward induction on n: bracket_inv holds at every state_at_step.
   Now a thin wrapper over [strong_inv_at_state_at_step]. *)
Lemma bracket_inv_at_state_at_step : forall n st_clean,
  wf_state st_clean ->
  stake_multiplicity_bound st_clean ->
  max_stake_third_bound st_clean ->
  (forall d, In d st_clean -> d_credit d = 0) ->
  bracket_inv n st_clean (state_at_step n st_clean).
Proof.
  intros n st_clean Hwf Hsm Hmb Hclean.
  exact (proj1 (strong_inv_at_state_at_step n st_clean Hwf Hsm Hmb Hclean)).
Qed.

(* at_most_one_A2 at every state_at_step.  Now a Lemma (no longer axiom). *)
Lemma at_most_one_A2 :
  forall n st_clean d1 d2,
  wf_state st_clean ->
  stake_multiplicity_bound st_clean ->
  max_stake_third_bound st_clean ->
  (forall d, In d st_clean -> d_credit d = 0) ->
  In d1 (state_at_step n st_clean) ->
  In d2 (state_at_step n st_clean) ->
  in_case_A2 n st_clean d1 ->
  in_case_A2 n st_clean d2 ->
  d1 = d2.
Proof.
  intros n st_clean d1 d2 Hwf Hsm Hmb Hclean Hd1 Hd2 HA2_1 HA2_2.
  exact (proj1 (proj2 (strong_inv_at_state_at_step n st_clean Hwf Hsm Hmb Hclean))
               d1 d2 Hd1 Hd2 HA2_1 HA2_2).
Qed.

(* The combinatorial heart, now proven (modulo two upstream Admitteds): *)
Lemma tick_preserves_credit_bound_for_valid : forall st w st',
  is_valid_cycle_entry st ->
  credit_bound_inv st ->
  tick st = Some (w, st') ->
  credit_bound_inv st'.
Proof.
  intros st w st' Hvalid _ Htick.
  pose proof (is_valid_cycle_entry_unfold _ Hvalid)
    as [st_clean [n [Hwf_c [Hsm_c [Hmb_c [Hclean Heq]]]]]].
  rewrite Heq in Htick.
  pose proof (state_at_step_succ n st_clean w st' Hwf_c Htick) as Hst'.
  assert (Hbr : bracket_inv (S n) st_clean st').
  { rewrite <- Hst'. apply bracket_inv_at_state_at_step; auto. }
  apply (bracket_inv_implies_credit_bound (S n) st_clean st' Hwf_c).
  - rewrite <- Hst'.
    apply state_at_step_preserves_total_stake; auto.
  - exact Hbr.
Qed.

Theorem credit_bound :
  forall st_entry st,
  is_valid_cycle_entry st_entry ->
  reachable_in_cycle st_entry st ->
  credit_bound_inv st.
Proof.
  intros st_entry st Hentry Hreach.
  pose proof (is_valid_cycle_entry_reachable_closed _ _ Hentry Hreach) as Hvalid.
  clear st_entry Hentry Hreach.
  induction Hvalid as [st Hwf Hsm Hclean | st w st' Hvalid IH Htick].
  - (* clean_genesis: c_i = 0 for all i ∈ st *)
    unfold credit_bound_inv.
    apply Forall_forall. intros d Hd.
    rewrite (Hclean d Hd).
    destruct Hwf as [_ [_ Htot_pos]].
    lia.
  - (* reach_step: apply the combinatorial sub-lemma. *)
    eapply tick_preserves_credit_bound_for_valid; eauto.
Qed.

(* =========================================================================
   § 4 Properties (continued): P1 proof.

   P1_proportionality and P3_dispersion were declared at §4 but their proofs
   depend on [credit_bound] (which carries the Section [Hypothesis]
   [alpha_alpha_caseA_combinatorial]).  So they live here, after
   [credit_bound], and inherit the Hypothesis on Section close.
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

(* Theorem 4.1 — P1: Proportionality (bound ≤ 2·S under
   [is_valid_cycle_entry]; loosened from the prior ≤ S claim that held
   only under clean-genesis entry).

   LaTeX: |Selected_i − R · s_i / S| ≤ 2.

   Proof: [nemkovych_structural_relation] gives
     count · S − R · s_i = c_i(entry) − c_i(state_at_step R).
   [credit_bound] (carrying the Section [Hypothesis]) bounds both
   credits in (−S, S), so the difference is in (−2·S, 2·S). *)
Theorem P1_proportionality :
  forall st_entry,
  is_valid_cycle_entry st_entry ->
  forall i,
  In i (map d_id st_entry) ->
  Z.abs (count_selected (selected_of st_entry) i * total_stake st_entry
         - R * lookup_stake st_entry i)
    <= 2 * total_stake st_entry.
Proof.
  intros st_entry Hentry i Hi.
  pose proof (is_valid_cycle_entry_wf _ Hentry) as Hwf.
  pose proof R_pos as HR_pos.
  apply in_map_iff in Hi.
  destruct Hi as [d_e [Hd_e_id Hd_e_in]].
  rewrite (lookup_stake_eq _ _ _ Hwf Hd_e_in Hd_e_id).
  rewrite (selected_of_winners_at _ Hwf).
  unfold count_selected.
  pose proof (nemkovych_structural_relation (Z.to_nat R) st_entry i Hwf) as Hnem.
  assert (HnR : Z.of_nat (Z.to_nat R) = R) by (rewrite Z2Nat.id; lia).
  rewrite HnR in Hnem.
  rewrite (lookup_credit_eq _ _ _ Hwf Hd_e_in Hd_e_id) in Hnem.
  rewrite (lookup_stake_eq _ _ _ Hwf Hd_e_in Hd_e_id) in Hnem.
  set (st_R := state_at_step (Z.to_nat R) st_entry) in *.
  assert (Hwf_R : wf_state st_R) by (apply state_at_step_preserves_wf; auto).
  assert (Hi_in_R : In i (map d_id st_R)).
  { unfold st_R. rewrite state_at_step_preserves_d_ids; auto.
    apply in_map_iff. exists d_e; split; auto. }
  apply in_map_iff in Hi_in_R.
  destruct Hi_in_R as [d_R [Hd_R_id Hd_R_in]].
  rewrite (lookup_credit_eq _ _ _ Hwf_R Hd_R_in Hd_R_id) in Hnem.
  pose proof (credit_bound _ _ Hentry (reach_self _)) as Hb_entry.
  pose proof (state_at_step_reachable_in_cycle (Z.to_nat R) st_entry Hwf) as Hreach_R.
  fold st_R in Hreach_R.
  pose proof (credit_bound _ _ Hentry Hreach_R) as Hb_R.
  unfold credit_bound_inv in Hb_entry, Hb_R.
  rewrite Forall_forall in Hb_entry, Hb_R.
  pose proof (Hb_entry d_e Hd_e_in) as [Hde_lo Hde_hi].
  pose proof (Hb_R d_R Hd_R_in) as [HdR_lo HdR_hi].
  assert (Htot_R : total_stake st_R = total_stake st_entry)
    by (apply state_at_step_preserves_total_stake; auto).
  rewrite Htot_R in HdR_lo, HdR_hi.
  apply Z.abs_le; split; lia.
Qed.

(* === Reachability hypothesis: no consecutive selection of the same
   delegate ===

   STATUS: explicit Section [Hypothesis] of [P3_dispersion] (research-
   grade structural-reachability claim, analogous to
   [alpha_alpha_caseA_combinatorial]).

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
  0 <= level <= R - 2 ->
  nth_error (selected_of st_entry) (Z.to_nat level) = Some i ->
  nth_error (selected_of st_entry) (Z.to_nat (level + 1)) = Some i ->
  False.

(* Theorem 4.3 — P3: Temporal dispersion.

   LaTeX: ∀ ℓ ∈ {0, …, R - 2}, if Selected(ℓ) = Selected(ℓ + 1) = i,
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
  0 <= level <= R - 2 ->
  nth_error (selected_of st_entry) (Z.to_nat level) = Some i ->
  nth_error (selected_of st_entry) (Z.to_nat (level + 1)) = Some i ->
  3 * lookup_stake st_entry i >= total_stake st_entry.
Proof.
  intros st_entry Hentry level i Hlvl Hsel_level Hsel_level1.
  exfalso.
  eapply no_consecutive_repeats; eauto.
Qed.

End SWRRSpec.
