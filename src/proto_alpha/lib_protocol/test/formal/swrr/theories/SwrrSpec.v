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

(* Theorem 4.1 — P1: Exact proportionality.

   LaTeX:  |Selected_i - R · s_i / S| ≤ 1.

   Rocq form (over integers; multiply both sides by S, using S > 0):
     |Selected_i · S - R · s_i| ≤ S.   *)
Theorem P1_proportionality :
  forall st,
  wf_state st ->
  credit_bound_inv st ->
  forall i,
  In i (map d_id st) ->
  Z.abs (count_selected (selected_of st) i * total_stake st
         - R * lookup_stake st i)
    <= total_stake st.
Proof. Admitted.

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

(* Theorem 4.3 — P3: Temporal dispersion.

   LaTeX:  ∀ ℓ ∈ {0, …, R - 2},
           if Selected(ℓ) = Selected(ℓ + 1) = i, then s_i ≥ S/3.

   Rocq form (over integers; multiply by 3 to avoid division):
     3 · s_i ≥ S. *)
Theorem P3_dispersion :
  forall st,
  wf_state st ->
  credit_bound_inv st ->
  forall level i,
  0 <= level <= R - 2 ->
  nth_error (selected_of st) (Z.to_nat level) = Some i ->
  nth_error (selected_of st) (Z.to_nat (level + 1)) = Some i ->
  3 * lookup_stake st i >= total_stake st.
Proof. Admitted.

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

Lemma is_valid_cycle_entry_unfold :
  forall st,
  is_valid_cycle_entry st ->
  exists st_clean n,
    wf_state st_clean
    /\ (forall d, In d st_clean -> d_credit d = 0)
    /\ st = state_at_step n st_clean.
Proof.
  induction 1 as [st Hwf Hclean | st w st' Hvalid [st_clean [n [Hwf_c [Hclean Heq]]]] Htick].
  - exists st, 0%nat. cbn [state_at_step].
    split; [exact Hwf | split; [exact Hclean | reflexivity]].
  - exists st_clean, (S n). rewrite Heq in Htick.
    split; [exact Hwf_c |
            split; [exact Hclean |
                    symmetry; eapply state_at_step_succ; eauto]].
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
   [at_most_one_A2] below — currently Admitted. *)

(* Predicate: delegate d is in case A2 (c = r and r + s ≥ S). *)
Definition in_case_A2 (n : nat) (st_clean : state) (d : delegate_state) : Prop :=
  d_credit d = Z.modulo (Z.of_nat n * d_stake d) (total_stake st_clean)
  /\ Z.modulo (Z.of_nat n * d_stake d) (total_stake st_clean) + d_stake d
     >= total_stake st_clean.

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

   Status: Admitted.  This is the only remaining axiom in the
   credit_bound proof chain. *)
Lemma at_most_one_A2_preservation :
  forall n st_clean st w st',
  wf_state st_clean ->
  st = state_at_step n st_clean ->
  sum_credits st = 0 ->
  bracket_inv n st_clean st ->
  (forall d1 d2, In d1 st -> In d2 st ->
    in_case_A2 n st_clean d1 -> in_case_A2 n st_clean d2 -> d1 = d2) ->
  tick st = Some (w, st') ->
  forall d1 d2, In d1 st' -> In d2 st' ->
    in_case_A2 (S n) st_clean d1 -> in_case_A2 (S n) st_clean d2 ->
    d1 = d2.
Admitted.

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
       in_case_A2 n st_clean d1 -> in_case_A2 n st_clean d2 -> d1 = d2).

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
  intros st_clean Hwf Hclean. unfold strong_inv. split.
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
Qed.

(* strong_inv is preserved by one tick, given the IH at n.

   bracket_inv at n+1: via [tick_preserves_bracket_inv] using the
                       at_most_one_A2 part of strong_inv n.
   at_most_one_A2 at n+1: via [at_most_one_A2_preservation]. *)
Lemma strong_inv_preserved : forall n st_clean st w st',
  wf_state st_clean ->
  st = state_at_step n st_clean ->
  sum_credits st = 0 ->
  strong_inv n st_clean st ->
  tick st = Some (w, st') ->
  strong_inv (S n) st_clean st'.
Proof.
  intros n st_clean st w st' Hwf Hst_eq Hsum0 [Hbr Hone] Htick.
  unfold strong_inv. split.
  - eapply tick_preserves_bracket_inv; eauto.
  - intros d1 d2 Hd1 Hd2 HA2_1 HA2_2.
    eapply at_most_one_A2_preservation; eauto.
Qed.

(* Joint induction: strong_inv holds at every state_at_step. *)
Lemma strong_inv_at_state_at_step : forall n st_clean,
  wf_state st_clean ->
  (forall d, In d st_clean -> d_credit d = 0) ->
  strong_inv n st_clean (state_at_step n st_clean).
Proof.
  intros n st_clean Hwf Hclean.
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
  (forall d, In d st_clean -> d_credit d = 0) ->
  bracket_inv n st_clean (state_at_step n st_clean).
Proof.
  intros n st_clean Hwf Hclean.
  exact (proj1 (strong_inv_at_state_at_step n st_clean Hwf Hclean)).
Qed.

(* at_most_one_A2 at every state_at_step.  Now a Lemma (no longer axiom). *)
Lemma at_most_one_A2 :
  forall n st_clean d1 d2,
  wf_state st_clean ->
  (forall d, In d st_clean -> d_credit d = 0) ->
  In d1 (state_at_step n st_clean) ->
  In d2 (state_at_step n st_clean) ->
  in_case_A2 n st_clean d1 ->
  in_case_A2 n st_clean d2 ->
  d1 = d2.
Proof.
  intros n st_clean d1 d2 Hwf Hclean Hd1 Hd2 HA2_1 HA2_2.
  exact (proj2 (strong_inv_at_state_at_step n st_clean Hwf Hclean)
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
    as [st_clean [n [Hwf_c [Hclean Heq]]]].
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
  induction Hvalid as [st Hwf Hclean | st w st' Hvalid IH Htick].
  - (* clean_genesis: c_i = 0 for all i ∈ st *)
    unfold credit_bound_inv.
    apply Forall_forall. intros d Hd.
    rewrite (Hclean d Hd).
    destruct Hwf as [_ [_ Htot_pos]].
    lia.
  - (* reach_step: apply the combinatorial sub-lemma. *)
    eapply tick_preserves_credit_bound_for_valid; eauto.
Qed.

End SWRRSpec.
