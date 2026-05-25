(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** * DeltaInv — Deficit-based reformulation of the bracket invariant

    The [bracket_inv] of SwrrSpec.v can be rephrased via the win-count
    deficit relative to the proportional ideal:

        delta_d(n) := k_d(n) − ⌊n · s_d / S0⌋

    where k_d(n) is the per-delegate win count (Nemkovych structural
    relation, axiomfree via SwrrInfra.v's [lookup_credit_state_at_step_clean]).

    Under this reformulation, by Nemkovych
        c_d(n) = n · s_d − k_d(n) · S0 = r_d(n) − delta_d(n) · S0
    where [r_d(n) := (n · s_d) mod S0].  Therefore:

      * delta_d(n) = 0  ⟺  c_d(n) = r_d(n)         (case-A in SwrrSpec.v)
      * delta_d(n) = 1  ⟺  c_d(n) = r_d(n) − S0    (case-B; r_d > 0 forced
                                                     by sum_credits = 0)
      * delta_d(n) = -1 ⟺  c_d(n) = r_d(n) + S0    (case-T, the
                                                     "transient overflow"
                                                     bracket-breaking case)

    So bracket_inv ⟺ delta_d ∈ {0, 1}, and credit_bound's strict
    [|c_d| < S0] follows axiomfree from bracket_inv on reachable states.

    Motivation (cont. 33, 2026-05-24).  The current chain to credit_bound:
        credit_bound ← bracket_inv ← at_most_one_A2 ← F-02 narrow
                                                     (Section Hypothesis)
    carries F-02 narrow's 7 wire-up preconditions (W1-W7) and 3-witness
    quantification.  The pigeonhole reformulation drops F-02 narrow's
    surface dramatically:

      * delta_d ≤ 1 at every reachable state is AXIOMFREE
        (from argmax = argmin Δ' + conservation Σ Δ ∈ [0, D-1]).
      * delta_d ≥ -1 (the lower bound) is the SOLE research-grade
        residual, restate-able as a clean Hypothesis with 1 reachability
        precondition and 2-witness quantification.

    This file lands Phase 1 of the port:
      - definitions [floor_ideal], [r_residue], [delta_d];
      - [delta_d_clean_genesis] (base case at n = 0, axiomfree);
      - [stake_div_mod_decomp] (n·s = f·S0 + r identity, axiomfree);
      - [r_residue_bound] (0 ≤ r_d < S0, axiomfree);
      - [lookup_credit_via_delta] (the c_d = r_d − Δ·S0 identity,
        axiomfree modulo SwrrInfra's [lookup_credit_state_at_step_clean]).

    Subsequent phases (deferred to later sessions):
      Phase 2 — Δ ≤ 1 + conservation + corollary c_d ≥ -S0.
      Phase 3 — 2-tick self-correction at Δ = -1.
      Phase 4 — D=3 axiomfree closure + Section Hypothesis for D ≥ 4
                + rewire credit_bound + retire F-02 narrow.

    See [findings/DIVERGENCE_FINDINGS.md §F-02] and cont. 33 session log
    in [project_swrr_phia_session.md] for the design rationale. *)

From Stdlib Require Import Arith List ZArith Lia Bool.

Import ListNotations.

From SwrrSpec Require Import SwrrSpec SwrrInfra.

Local Open Scope Z_scope.

Section DeltaInv.

(* === Section variables (mirroring SwrrSpec.v / SwrrInfra.v) === *)

Variable R : Z.
Hypothesis R_pos : R > 0.

Variable order : delegate -> delegate -> bool.
Hypothesis order_total :
  forall a b : delegate, a <> b -> order a b = true \/ order b a = true.
Hypothesis order_antisym :
  forall a b : delegate, a <> b -> order a b = true -> order b a = false.
Hypothesis order_irrefl : forall d, order d d = false.
Hypothesis order_trans :
  forall a b c, order a b = true -> order b c = true -> order a c = true.

(* === Definitions =========================================================

   We parameterise [delta_d] over an "entry" state [st_entry] (the state
   at the cycle boundary, where all c = 0 by [clean_genesis]) and a step
   index [n].  The reachable state under inspection is
   [state_at_step order n st_entry].

   Since [lookup_stake (state_at_step order n st_entry) i = lookup_stake
   st_entry i] (SwrrInfra's [lookup_stake_state_at_step]), the [r_d] and
   [floor_ideal] computed against [st_entry]'s stake list match the
   values that would be computed against the reachable state. *)

(** Proportional ideal: the integer count of wins delegate [i] would
    have under perfect proportional scheduling at step [n]. *)
Definition floor_ideal (n : nat) (st_entry : state) (i : delegate) : Z :=
  (Z.of_nat n * lookup_stake st_entry i) / total_stake st_entry.

(** Modular residue of [i]'s proportional ideal at step [n].  Matches
    the [r_n := (n · s) mod S0] used throughout SwrrSpec.v's bracket
    machinery. *)
Definition r_residue (n : nat) (st_entry : state) (i : delegate) : Z :=
  (Z.of_nat n * lookup_stake st_entry i) mod total_stake st_entry.

(** Deficit of delegate [i] at step [n] from the proportional ideal.
    Positive = over-served (won more than its share); negative =
    under-served. *)
Definition delta_d (n : nat) (st_entry : state) (i : delegate) : Z :=
  win_count order n st_entry i - floor_ideal n st_entry i.

(* === Basic identities ===================================================

   These are pure-Z arithmetic facts; no SWRR dynamics involved. *)

(** Division-modulo decomposition: [n · s_d = floor_ideal · S0 + r_d]. *)
Lemma stake_div_mod_decomp :
  forall n st_entry i,
    total_stake st_entry > 0 ->
    Z.of_nat n * lookup_stake st_entry i
    = floor_ideal n st_entry i * total_stake st_entry
      + r_residue n st_entry i.
Proof.
  intros n st_entry i Hpos.
  unfold floor_ideal, r_residue.
  pose proof
    (Z.div_mod (Z.of_nat n * lookup_stake st_entry i)
       (total_stake st_entry) ltac:(lia)) as Hdm.
  lia.
Qed.

(** [r_residue] is in [0, S0). *)
Lemma r_residue_bound :
  forall n st_entry i,
    total_stake st_entry > 0 ->
    0 <= r_residue n st_entry i < total_stake st_entry.
Proof.
  intros n st_entry i Hpos.
  unfold r_residue. apply Z.mod_pos_bound. lia.
Qed.

(** Base case: at clean genesis (n = 0), every delegate has [delta_d = 0]. *)
Lemma delta_d_clean_genesis :
  forall st_entry i,
    delta_d 0 st_entry i = 0.
Proof.
  intros st_entry i.
  unfold delta_d, floor_ideal, win_count.
  cbn [winners_at count_occ].
  change (Z.of_nat 0) with 0.
  rewrite Z.mul_0_l, Zdiv_0_l. reflexivity.
Qed.

(* === Core identity: c_d = r_d − delta_d · S0 ============================

   This is the bridge between the bracket-style invariants of SwrrSpec.v
   (case-A [c = r], case-B [c = r − S0]) and the win-count formulation
   used here.

   Derived from SwrrInfra.v's [lookup_credit_state_at_step_clean]
   (per-delegate Nemkovych under clean genesis), restated in terms of
   [r_residue] and [delta_d].

   Reading: at every state [state_at_step order n st_entry] reachable
   from clean genesis, the credit of every delegate equals its proportional
   residue minus delta times S0.  Bracket_inv ⟺ delta_d ∈ {0, 1}; case-A
   ⟺ delta_d = 0; case-B ⟺ delta_d = 1 (with r > 0 forced by
   sum_credits = 0). *)

Lemma lookup_credit_via_delta :
  forall n st_entry d,
    wf_state st_entry ->
    In d st_entry ->
    (forall d', In d' st_entry -> d_credit d' = 0) ->
    lookup_credit (state_at_step order n st_entry) (d_id d)
    = r_residue n st_entry (d_id d)
      - delta_d n st_entry (d_id d) * total_stake st_entry.
Proof.
  intros n st_entry d Hwf Hd_in Hclean.
  pose proof
    (lookup_credit_state_at_step_clean order n st_entry d Hwf Hd_in Hclean)
    as Hlc.
  rewrite Hlc. clear Hlc.
  unfold delta_d, r_residue, floor_ideal.
  rewrite (lookup_stake_eq st_entry (d_id d) d Hwf Hd_in eq_refl).
  pose proof Hwf as Hwf'.
  destruct Hwf as [_ [_ Hpos]].
  pose proof
    (Z.div_mod (Z.of_nat n * d_stake d) (total_stake st_entry)
       ltac:(lia)) as Hdm.
  nia.
Qed.

(* =========================================================================
   PHASE 2 — conservation and the per-delegate upper bound Δ ≤ 1.

   The deficit Δ_d(n) := k_d(n) - floor(n·s_d / S0) satisfies, on
   reachable states from clean genesis:

     (A) conservation:  Σ_d Δ_d(n) ∈ [0, D-1], an arithmetic identity
                        from n·s_d = floor·S0 + r_d.
     (B) upper bound:   ∀ d, Δ_d(n) ≤ 1, by induction on n using the
                        argmax property of the tick.

   The proof of (B) does NOT depend on F-02 narrow nor F-05 residual.
   Instead it uses Σ c_d_post = S0 (clean genesis + Σs = S0) plus the
   integer max-≥-average fact to force δ_w = 1 whenever a putative
   Δ_w(n) = 1 winner exists, closing the inductive step in case Δ_w = 1.

   The corollary [credit_lower_bound] (c_d ≥ -S0 on reachable) follows
   from (B) via the identity c_d = r_d - Δ_d·S0 of Phase 1's
   [lookup_credit_via_delta]. *)

(* === § 2.A — head-reduction lemmas for winners_at / state_at_step === *)

(** Single-tick unfolding lemma for [winners_at].  [reflexivity] suffices
    because the Fixpoint reduces on the [S _] head; the inner recursive
    call stays opaque since [n] is a variable. *)
Lemma winners_at_S_unfold :
  forall n st,
    winners_at order (S n) st =
    match tick order st with
    | Some (w, st') => w :: winners_at order n st'
    | None => []
    end.
Proof. reflexivity. Qed.

Lemma state_at_step_S_unfold :
  forall n st,
    state_at_step order (S n) st =
    match tick order st with
    | Some (_, st') => state_at_step order n st'
    | None => st
    end.
Proof. reflexivity. Qed.

(** Snoc-form for [winners_at]: the (n+1)-prefix is the n-prefix snoc'd
    with the winner produced by ticking the state after n ticks.  Used
    by every Phase 2 conservation / inductive argument. *)
Lemma winners_at_succ_app :
  forall n st w st_next,
    wf_state st ->
    tick order (state_at_step order n st) = Some (w, st_next) ->
    winners_at order (S n) st = winners_at order n st ++ [w].
Proof.
  induction n as [|k IH]; intros st w st_next Hwf Htick_n.
  - cbn [state_at_step] in Htick_n.
    rewrite winners_at_S_unfold. rewrite Htick_n. reflexivity.
  - rewrite state_at_step_S_unfold in Htick_n.
    destruct (tick order st) as [[w0 st1]|] eqn:Htick.
    + assert (Hwf1 : wf_state st1) by (eapply tick_preserves_wf; eauto).
      pose proof (IH st1 w st_next Hwf1 Htick_n) as IH1.
      assert (LHS_eq :
                winners_at order (S (S k)) st = w0 :: winners_at order (S k) st1).
      { rewrite winners_at_S_unfold. rewrite Htick. reflexivity. }
      assert (RHS_eq :
                winners_at order (S k) st = w0 :: winners_at order k st1).
      { rewrite winners_at_S_unfold. rewrite Htick. reflexivity. }
      rewrite LHS_eq, RHS_eq, IH1. reflexivity.
    + exfalso. destruct (tick_some_on_wf order st Hwf) as [w' [st'' Hsome]].
      rewrite Htick in Hsome. discriminate.
Qed.

(** [length (winners_at n st) = n] under [wf_state]. *)
Lemma length_winners_at :
  forall n st,
    wf_state st ->
    length (winners_at order n st) = n.
Proof.
  induction n as [|k IH]; intros st Hwf; [reflexivity|].
  rewrite winners_at_S_unfold.
  destruct (tick order st) as [[w st']|] eqn:Htick.
  - cbn [length]. f_equal. apply IH. eapply tick_preserves_wf; eauto.
  - exfalso. destruct (tick_some_on_wf order st Hwf) as [w' [st'' Hsome]].
    rewrite Htick in Hsome. discriminate.
Qed.

(** Every element of [winners_at n st] is in [map d_id st]. *)
Lemma winners_at_in_d_ids :
  forall n st w,
    wf_state st ->
    In w (winners_at order n st) ->
    In w (map d_id st).
Proof.
  induction n as [|k IH]; intros st w Hwf Hin.
  - cbn in Hin. contradiction.
  - rewrite winners_at_S_unfold in Hin.
    destruct (tick order st) as [[w0 st']|] eqn:Htick.
    + destruct Hin as [<-|Hin].
      * eapply tick_winner_in_ids; eauto.
      * assert (Hwf' : wf_state st') by (eapply tick_preserves_wf; eauto).
        erewrite <- (tick_preserves_d_ids order st w0 st' Htick).
        apply IH; assumption.
    + cbn in Hin. contradiction.
Qed.

(* === § 2.B — generic fold-add primitives indexed by [d_id] ============

   We sum scalar quantities [f : delegate -> Z] over the delegates of a
   state by folding over [st] and projecting [d_id d].  This dual to the
   "fold over [map d_id st]" style of P4_conservation; using [st]
   directly lets us appeal to per-element facts about [d_stake d] /
   [lookup_stake_eq] without an explicit conversion. *)

Definition sum_over (st : state) (f : delegate -> Z) : Z :=
  fold_left (fun acc d => acc + f (d_id d)) st 0.

(** Generic extensionality for [fold_left]-add over a delegate_state list:
    if [f d = g d] for every [d ∈ l], the folds agree at every seed. *)
Lemma fold_left_add_ext :
  forall (f g : delegate_state -> Z) (l : list delegate_state) (z : Z),
    (forall d, In d l -> f d = g d) ->
    fold_left (fun acc d => acc + f d) l z
    = fold_left (fun acc d => acc + g d) l z.
Proof.
  intros f g l. induction l as [|d rest IH]; intros z Hext; cbn; [reflexivity|].
  rewrite Hext by (left; reflexivity).
  apply IH. intros d' Hd'. apply Hext. right; exact Hd'.
Qed.

(** Pull a constant out of the seed of a sum_over fold. *)
Lemma sum_over_seed_split :
  forall (f : delegate -> Z) (st : state) (z : Z),
    fold_left (fun acc d => acc + f (d_id d)) st z = z + sum_over st f.
Proof.
  intros f st. unfold sum_over.
  induction st as [|d rest IH]; intros z; cbn; [lia|].
  rewrite (IH (z + f (d_id d))). rewrite (IH (f (d_id d))). lia.
Qed.

(** Sum of a sum decomposes additively. *)
Lemma sum_over_add :
  forall st f g,
    sum_over st (fun i => f i + g i) = sum_over st f + sum_over st g.
Proof.
  intros st f g. unfold sum_over.
  induction st as [|d rest IH]; cbn; [reflexivity|].
  rewrite (fold_left_add_split
             (fun d => f (d_id d) + g (d_id d)) rest _).
  rewrite (fold_left_add_split (fun d => f (d_id d)) rest _).
  rewrite (fold_left_add_split (fun d => g (d_id d)) rest _).
  lia.
Qed.

(** Sum of a difference decomposes. *)
Lemma sum_over_sub :
  forall st f g,
    sum_over st (fun i => f i - g i) = sum_over st f - sum_over st g.
Proof.
  intros st f g. unfold sum_over.
  induction st as [|d rest IH]; cbn; [reflexivity|].
  rewrite (fold_left_add_split
             (fun d => f (d_id d) - g (d_id d)) rest _).
  rewrite (fold_left_add_split (fun d => f (d_id d)) rest _).
  rewrite (fold_left_add_split (fun d => g (d_id d)) rest _).
  lia.
Qed.

(** Sum of a constant is [c * length]. *)
Lemma sum_over_const :
  forall st c,
    sum_over st (fun _ => c) = c * Z.of_nat (length st).
Proof.
  intros st c. unfold sum_over.
  induction st as [|d rest IH]; cbn; [lia|].
  rewrite (fold_left_add_split (fun _ : delegate_state => c) rest _).
  lia.
Qed.

(** Pull a constant multiplier out of a [sum_over]. *)
Lemma sum_over_mul :
  forall st c f,
    sum_over st (fun i => c * f i) = c * sum_over st f.
Proof.
  intros st c f. unfold sum_over.
  induction st as [|d rest IH]; cbn; [lia|].
  rewrite (fold_left_add_split (fun d => c * f (d_id d)) rest _).
  rewrite (fold_left_add_split (fun d => f (d_id d)) rest _).
  lia.
Qed.

(** Right-side constant multiplier. *)
Lemma sum_over_mul_right :
  forall st f c,
    sum_over st (fun i => f i * c) = sum_over st f * c.
Proof.
  intros st f c. unfold sum_over.
  induction st as [|d rest IH]; cbn; [lia|].
  rewrite (fold_left_add_split (fun d => f (d_id d) * c) rest _).
  rewrite (fold_left_add_split (fun d => f (d_id d)) rest _).
  lia.
Qed.

(** Extensional rewriting under [sum_over] when [f] and [g] agree on every
    element of the underlying state. *)
Lemma sum_over_ext_in :
  forall st f g,
    (forall d, In d st -> f (d_id d) = g (d_id d)) ->
    sum_over st f = sum_over st g.
Proof.
  intros st f g Hext. unfold sum_over.
  apply fold_left_add_ext. intros d Hd. apply Hext, Hd.
Qed.

(** Pointwise ≤ implies sum ≤. *)
Lemma sum_over_le :
  forall st f g,
    Forall (fun d => f (d_id d) <= g (d_id d)) st ->
    sum_over st f <= sum_over st g.
Proof.
  intros st f g. unfold sum_over.
  induction st as [|d rest IH]; intros Hall; cbn; [lia|].
  inversion Hall as [|? ? Hd Hrest]. subst.
  rewrite (fold_left_add_split (fun d => f (d_id d)) rest _).
  rewrite (fold_left_add_split (fun d => g (d_id d)) rest _).
  specialize (IH Hrest). lia.
Qed.

(** Pointwise strict < on a non-empty list implies sum <. *)
Lemma sum_over_lt_strict :
  forall st f g,
    st <> [] ->
    Forall (fun d => f (d_id d) < g (d_id d)) st ->
    sum_over st f < sum_over st g.
Proof.
  intros st f g Hne Hall_lt. unfold sum_over.
  induction st as [|d rest IH]; [contradiction|]. clear Hne.
  cbn. inversion Hall_lt as [|? ? Hd Hrest]. subst.
  rewrite (fold_left_add_split (fun d => f (d_id d)) rest _).
  rewrite (fold_left_add_split (fun d => g (d_id d)) rest _).
  destruct rest as [|d' rest'].
  - cbn. lia.
  - assert (Hne' : d' :: rest' <> []) by discriminate.
    specialize (IH Hne' Hrest). lia.
Qed.

(* === § 2.C — bridge: sum_lookup_stake = total_stake ==================== *)

(** Sum of [lookup_stake st (d_id d)] over [d ∈ st] equals [total_stake st],
    using [lookup_stake_eq] pointwise. *)
Lemma sum_lookup_stake_eq_total :
  forall st,
    wf_state st ->
    sum_over st (lookup_stake st) = total_stake st.
Proof.
  intros st Hwf. unfold sum_over, total_stake.
  apply fold_left_add_ext. intros d Hd.
  apply (lookup_stake_eq st (d_id d) d Hwf Hd eq_refl).
Qed.

(* === § 2.D — conservation of winners (Σ k_d(n) = n) =================== *)

(** [Σ_{d ∈ st_entry} win_count n st_entry (d_id d) = n] under [wf_state]. *)
Lemma sum_win_count_eq_n :
  forall n st_entry,
    wf_state st_entry ->
    sum_over st_entry (win_count order n st_entry) = Z.of_nat n.
Proof.
  intros n st_entry Hwf. unfold sum_over, win_count.
  (* The body [Z.of_nat (count_occ ...)] is definitionally [count_selected].
     Rewrite via a defeq assertion so [fold_count_via_d_id] applies. *)
  assert (Heq :
    fold_left
      (fun acc d => acc + Z.of_nat
        (count_occ Nat.eq_dec (winners_at order n st_entry) (d_id d)))
      st_entry 0
    = fold_left
        (fun acc d => acc + count_selected (winners_at order n st_entry)
                                            (d_id d))
        st_entry 0).
  { unfold count_selected. reflexivity. }
  rewrite Heq. clear Heq.
  rewrite (fold_count_via_d_id (winners_at order n st_entry) st_entry).
  rewrite fold_count_eq_length.
  - rewrite (length_winners_at n st_entry Hwf). reflexivity.
  - destruct Hwf as [_ [Hnd _]]. exact Hnd.
  - intros i Hi. eapply winners_at_in_d_ids; eauto.
Qed.

(* === § 2.E — Σ floor·S0 + Σ r identity at the sum level =============== *)

(** Pointwise: [n·s_d = floor·S0 + r_d] over reachable [d ∈ st_entry]. *)
Lemma stake_div_mod_decomp_d :
  forall n st_entry d,
    wf_state st_entry ->
    In d st_entry ->
    Z.of_nat n * d_stake d
    = floor_ideal n st_entry (d_id d) * total_stake st_entry
      + r_residue n st_entry (d_id d).
Proof.
  intros n st_entry d Hwf Hin.
  rewrite <- (lookup_stake_eq st_entry (d_id d) d Hwf Hin eq_refl).
  apply stake_div_mod_decomp.
  destruct Hwf as [_ [_ Hpos]]. exact Hpos.
Qed.

(** Sum-level decomposition: [n · S0 = (Σ floor)·S0 + Σ r] over [st_entry].
    Pure consequence of the pointwise [stake_div_mod_decomp] identity
    plumbed through the [sum_over] toolkit; no induction on [st_entry] in
    the proof body (all the induction is hidden in [sum_over_*] helpers). *)
Lemma sum_stake_div_mod_decomp :
  forall n st_entry,
    wf_state st_entry ->
    Z.of_nat n * total_stake st_entry
    = sum_over st_entry (floor_ideal n st_entry) * total_stake st_entry
      + sum_over st_entry (r_residue n st_entry).
Proof.
  intros n st_entry Hwf.
  pose proof (sum_lookup_stake_eq_total st_entry Hwf) as Htot.
  destruct Hwf as [_ [_ Hpos]].
  (* Step 1: rewrite [n · S0] (LHS only) as [n · sum_over (lookup_stake)]. *)
  rewrite <- Htot at 1.
  rewrite <- (sum_over_mul st_entry (Z.of_nat n) (lookup_stake st_entry)).
  (* Step 2: pointwise n·s = floor·S0 + r. *)
  rewrite (sum_over_ext_in st_entry
             (fun i => Z.of_nat n * lookup_stake st_entry i)
             (fun i => floor_ideal n st_entry i * total_stake st_entry
                      + r_residue n st_entry i)).
  - (* Step 3: split sum, pull constant. *)
    rewrite sum_over_add.
    rewrite (sum_over_mul_right st_entry (floor_ideal n st_entry)
                                  (total_stake st_entry)).
    reflexivity.
  - intros d _. apply stake_div_mod_decomp. exact Hpos.
Qed.

(* === § 2.F — bounds on Σ r_d, Σ floor, and Σ Δ ======================== *)

(** Σ r_d is non-negative and strictly bounded by [D · S0], where [D] is
    the number of delegates. *)
Lemma sum_r_residue_bound :
  forall n st_entry,
    wf_state st_entry ->
    0 <= sum_over st_entry (r_residue n st_entry)
       < Z.of_nat (length st_entry) * total_stake st_entry.
Proof.
  intros n st_entry Hwf.
  destruct Hwf as [_ [_ Hpos]].
  assert (Hlen_pos : 0 < Z.of_nat (length st_entry)).
  { destruct st_entry as [|d0 rest_d]; cbn in Hpos; [lia|cbn; lia]. }
  split.
  - (* 0 ≤ Σ r_d : pointwise r_d ≥ 0. *)
    pose proof (sum_over_const st_entry 0) as Hconst.
    rewrite Z.mul_0_l in Hconst.
    rewrite <- Hconst.
    apply sum_over_le. apply Forall_forall. intros d _.
    apply Z.mod_pos_bound. lia.
  - (* Σ r_d ≤ (S0 - 1) · D < S0 · D = D · S0. *)
    apply Z.le_lt_trans with
      ((total_stake st_entry - 1) * Z.of_nat (length st_entry)).
    + rewrite <- (sum_over_const st_entry (total_stake st_entry - 1)).
      apply sum_over_le. apply Forall_forall. intros d _.
      pose proof (r_residue_bound n st_entry (d_id d) Hpos). lia.
    + nia.
Qed.

(** Σ Δ_d ∈ [0, D - 1]: pure algebraic corollary of the conservation
    identity [Σ k_d = n] combined with [Σ floor·S0 = n·S0 - Σ r] and the
    bracket [0 ≤ Σ r < D·S0]. *)
Lemma sum_delta_d_bound :
  forall n st_entry,
    wf_state st_entry ->
    0 <= sum_over st_entry (delta_d n st_entry)
       <= Z.of_nat (length st_entry) - 1.
Proof.
  intros n st_entry Hwf.
  (* Σ Δ = Σ k − Σ floor. *)
  assert (HsumDelta :
    sum_over st_entry (delta_d n st_entry)
    = sum_over st_entry (win_count order n st_entry)
      - sum_over st_entry (floor_ideal n st_entry)).
  { unfold delta_d.
    rewrite (sum_over_sub st_entry
              (win_count order n st_entry) (floor_ideal n st_entry)).
    reflexivity. }
  rewrite HsumDelta. clear HsumDelta.
  rewrite (sum_win_count_eq_n n st_entry Hwf).
  (* Σ floor · S0 = n·S0 - Σ r. *)
  pose proof (sum_stake_div_mod_decomp n st_entry Hwf) as Hdecomp.
  pose proof (sum_r_residue_bound n st_entry Hwf) as Hrb.
  pose proof Hwf as [_ [_ Hpos]].
  (* Multiply each side by S0 (positive) to convert the inequality. *)
  split.
  - (* 0 ≤ n - Σ floor *)
    apply (Z.mul_le_mono_pos_r _ _ (total_stake st_entry)); [lia|].
    rewrite Z.mul_0_l.
    (* (n - Σ floor) · S0 = Σ r ≥ 0. *)
    replace ((Z.of_nat n - sum_over st_entry (floor_ideal n st_entry))
              * total_stake st_entry)
       with (sum_over st_entry (r_residue n st_entry)) by lia.
    lia.
  - (* n - Σ floor ≤ D - 1 *)
    apply (Z.mul_le_mono_pos_r _ _ (total_stake st_entry)); [lia|].
    replace ((Z.of_nat n - sum_over st_entry (floor_ideal n st_entry))
              * total_stake st_entry)
       with (sum_over st_entry (r_residue n st_entry)) by lia.
    (* Σ r < D · S0 ⟹ Σ r ≤ D · S0 - 1 ≤ (D - 1) · S0 + (S0 - 1)?
       No — we want Σ r ≤ (D-1) · S0, which follows from Σ r < D · S0
       AND Σ r ≡ 0 (mod S0).
       Σ r = n · S0 - (Σ floor) · S0 = S0 · (n - Σ floor); so S0 | Σ r.
       Combined with 0 ≤ Σ r < D · S0, we get Σ r ∈ {0, S0, ..., (D-1)·S0}. *)
    assert (Hdvd : (total_stake st_entry | sum_over st_entry (r_residue n st_entry))).
    { exists (Z.of_nat n - sum_over st_entry (floor_ideal n st_entry)).
      lia. }
    destruct Hdvd as [q Hq].
    rewrite Hq.
    (* q · S0 ≤ (D - 1) · S0 ⟺ q ≤ D - 1 (since S0 > 0). *)
    apply Z.mul_le_mono_pos_r; [lia|].
    (* From 0 ≤ q · S0 < D · S0 and S0 > 0, derive 0 ≤ q < D, i.e., q ≤ D - 1. *)
    destruct Hrb as [Hrb_lo Hrb_hi].
    rewrite Hq in Hrb_lo, Hrb_hi.
    nia.
Qed.

(* === § 2.G — winner-step recurrence for win_count / delta_d ============ *)

(** Once-per-step floor jump.  Equals [(n s_d mod S0) + s_d ≥ S0 ? 1 : 0]
    when [s_d ≤ S0]; we keep the symbolic definition since the case
    analysis is the cleanest form. *)
Definition floor_jump (n : nat) (st_entry : state) (i : delegate) : Z :=
  floor_ideal (S n) st_entry i - floor_ideal n st_entry i.

(** [floor_jump] is bounded in [0, 1] when [lookup_stake ≤ S0], which
    holds for any [i ∈ map d_id st_entry] under [wf_state]. *)
Lemma floor_jump_bound :
  forall n st_entry i,
    total_stake st_entry > 0 ->
    0 <= lookup_stake st_entry i <= total_stake st_entry ->
    0 <= floor_jump n st_entry i <= 1.
Proof.
  intros n st_entry i Hpos [Hs0 HsS0].
  unfold floor_jump, floor_ideal.
  set (s := lookup_stake st_entry i).
  set (S0 := total_stake st_entry).
  pose proof (Z.div_mod (Z.of_nat n * s) S0 ltac:(lia)) as Hdm_n.
  pose proof (Z.div_mod (Z.of_nat (S n) * s) S0 ltac:(lia)) as Hdm_Sn.
  pose proof (Z.mod_pos_bound (Z.of_nat n * s) S0 ltac:(lia)) as Hmod_n.
  pose proof (Z.mod_pos_bound (Z.of_nat (S n) * s) S0 ltac:(lia)) as Hmod_Sn.
  rewrite Nat2Z.inj_succ in Hdm_Sn.
  (* (n+1)·s = n·s + s, so floor((n+1)s/S0) ∈ {floor(ns/S0), floor(ns/S0)+1}. *)
  set (qn := (Z.of_nat n * s) / S0) in *.
  set (rn := (Z.of_nat n * s) mod S0) in *.
  set (qSn := (Z.of_nat (S n) * s) / S0) in *.
  set (rSn := (Z.of_nat (S n) * s) mod S0) in *.
  (* qSn · S0 + rSn = (n+1)·s = n·s + s = (qn S0 + rn) + s.
     Hence (qSn - qn) · S0 = rn + s - rSn.
     With 0 ≤ rn < S0, 0 ≤ rSn < S0, 0 ≤ s ≤ S0 :
       (qSn - qn) · S0 ∈ (-S0, 2 S0) ; integer; so qSn - qn ∈ {0, 1}. *)
  nia.
Qed.

(** Snoc-form for [win_count]: after one tick, the winner's count goes up
    by 1, others' count is unchanged. *)
Lemma win_count_succ :
  forall n st_entry w st_next i,
    wf_state st_entry ->
    tick order (state_at_step order n st_entry) = Some (w, st_next) ->
    win_count order (S n) st_entry i
    = win_count order n st_entry i + (if Nat.eq_dec i w then 1 else 0).
Proof.
  intros n st_entry w st_next i Hwf Htick_n.
  unfold win_count.
  rewrite (winners_at_succ_app n st_entry w st_next Hwf Htick_n).
  rewrite count_occ_app.
  rewrite Nat2Z.inj_add. f_equal.
  cbn [count_occ].
  destruct (Nat.eq_dec i w) as [Heq|Hne];
    destruct (Nat.eq_dec w i) as [Heq'|Hne']; subst; cbn; try lia;
    try (exfalso; congruence).
Qed.

(** Recurrence for [delta_d] across one tick: increment by [winner_ind]
    and decrement by [floor_jump]. *)
Lemma delta_d_succ_recurrence :
  forall n st_entry w st_next i,
    wf_state st_entry ->
    tick order (state_at_step order n st_entry) = Some (w, st_next) ->
    delta_d (S n) st_entry i
    = delta_d n st_entry i
      + (if Nat.eq_dec i w then 1 else 0)
      - floor_jump n st_entry i.
Proof.
  intros n st_entry w st_next i Hwf Htick_n.
  unfold delta_d.
  rewrite (win_count_succ n st_entry w st_next i Hwf Htick_n).
  unfold floor_jump. lia.
Qed.

(* === § 2.H — the winner-at-Δ_w=1 forces floor_jump = 1 ================= *)

(** Pre-tick credit of the winner at clean genesis equals
    [r_residue n w - Δ_w(n) · S0].  This is the per-delegate Nemkovych
    identity from [lookup_credit_via_delta] (Phase 1) restated for the
    winner-specific delegate state returned by [winner_credit_plus_stake_pos]. *)

(** Clean-genesis pointwise zero implies sum_credits = 0. *)
Lemma sum_credits_clean : forall st,
  (forall d, In d st -> d_credit d = 0) ->
  sum_credits st = 0.
Proof.
  induction st as [|d rest IH]; [reflexivity|]; intros Hclean.
  rewrite sum_credits_cons.
  rewrite (Hclean d (or_introl eq_refl)).
  rewrite IH; [lia|]. intros x Hx. apply Hclean. right; exact Hx.
Qed.

(** Under clean genesis, [sum_credits (state_at_step order n st_entry) = 0]. *)
Lemma sum_credits_state_at_step_clean :
  forall n st_entry,
    wf_state st_entry ->
    (forall d, In d st_entry -> d_credit d = 0) ->
    sum_credits (state_at_step order n st_entry) = 0.
Proof.
  intros n st_entry Hwf Hclean.
  rewrite (state_at_step_preserves_sum_credits order n st_entry Hwf).
  apply sum_credits_clean. exact Hclean.
Qed.

(** δ_w = 1 when the winner's c_w + s_w ≥ 1 (which holds by argmax under
    sum_credits = 0).  Combined with [Δ_w(n) = 1] from the [lookup_credit_
    via_delta] identity, this gives the key "self-correction" step. *)

(** [floor_jump = 1] when [r_d(n) + s_d ≥ S0].  Pure arithmetic on
    [Z.div_mod]; [r_d < S0] and [s_d ≤ S0] together prevent a +2 jump. *)
Lemma floor_jump_eq_one_when_cross :
  forall n st_entry i,
    total_stake st_entry > 0 ->
    0 <= lookup_stake st_entry i <= total_stake st_entry ->
    r_residue n st_entry i + lookup_stake st_entry i >= total_stake st_entry ->
    floor_jump n st_entry i = 1.
Proof.
  intros n st_entry i Hpos [Hs0 HsS0] Hcross.
  unfold floor_jump, floor_ideal, r_residue in *.
  set (s := lookup_stake st_entry i) in *.
  set (S0 := total_stake st_entry) in *.
  pose proof (Z.div_mod (Z.of_nat n * s) S0 ltac:(lia)) as Hdm_n.
  pose proof (Z.div_mod (Z.of_nat (S n) * s) S0 ltac:(lia)) as Hdm_Sn.
  pose proof (Z.mod_pos_bound (Z.of_nat n * s) S0 ltac:(lia)) as Hmod_n.
  pose proof (Z.mod_pos_bound (Z.of_nat (S n) * s) S0 ltac:(lia)) as Hmod_Sn.
  rewrite Nat2Z.inj_succ in Hdm_Sn.
  nia.
Qed.

(** [d_stake] preservation across [state_at_step]: the same d_id retains
    the same d_stake.  Used to bridge [s_d in st_n] back to [s_d in st_entry]. *)
Lemma d_stake_of_winner_via_st_entry :
  forall n st_entry d_w d,
    wf_state st_entry ->
    In d st_entry ->
    In d_w (state_at_step order n st_entry) ->
    d_id d_w = d_id d ->
    d_stake d_w = d_stake d.
Proof.
  intros n st_entry d_w d Hwf Hd_in Hdw_in Hid_eq.
  pose proof (state_at_step_preserves_wf order n st_entry Hwf) as Hwf_n.
  pose proof (lookup_stake_eq (state_at_step order n st_entry)
                              (d_id d_w) d_w Hwf_n Hdw_in eq_refl) as Hlk1.
  rewrite Hid_eq in Hlk1.
  rewrite (lookup_stake_state_at_step order n st_entry (d_id d) Hwf) in Hlk1.
  rewrite (lookup_stake_eq st_entry (d_id d) d Hwf Hd_in eq_refl) in Hlk1.
  symmetry. exact Hlk1.
Qed.

(** Phase 2.5 — the upper-bound theorem.

    Induction on [n].  At the step [n+1]:
    - non-winner d: Δ_d(n+1) = Δ_d(n) − floor_jump ≤ Δ_d(n) ≤ 1 (IH).
    - winner d (d_id d = w):
        * Δ_d(n) ≤ 0 : Δ_d(n+1) = Δ_d(n) + 1 − floor_jump ≤ 1.
        * Δ_d(n) = 1 : by [winner_credit_plus_stake_pos] at
          state_at_step n (sum_credits = 0 by clean-genesis preservation),
          c_d_post = c_d(n) + s_d ≥ 1.  With Δ_d(n) = 1 plugged into
          [lookup_credit_via_delta], c_d(n) = r_d(n) − S0, so
          r_d(n) + s_d ≥ S0 + 1.  Therefore floor_jump = 1, and
          Δ_d(n+1) = 1 + 1 − 1 = 1. *)
Lemma delta_d_upper_bound :
  forall n st_entry,
    wf_state st_entry ->
    (forall d', In d' st_entry -> d_credit d' = 0) ->
    forall d, In d st_entry ->
    delta_d n st_entry (d_id d) <= 1.
Proof.
  intros n st_entry Hwf Hclean.
  induction n as [|k IH]; intros d Hd.
  - rewrite delta_d_clean_genesis. lia.
  - (* Step. *)
    assert (Hpos : total_stake st_entry > 0) by (destruct Hwf as [_ [_ ?]]; auto).
    assert (Hs_d_in : 0 <= d_stake d <= total_stake st_entry).
    { split.
      - destruct Hwf as [Hstk _]. rewrite Forall_forall in Hstk.
        apply Hstk; exact Hd.
      - apply d_stake_le_total; auto. }
    pose proof (lookup_stake_eq st_entry (d_id d) d Hwf Hd eq_refl) as Hlk_d.
    assert (Hs_d_in' : 0 <= lookup_stake st_entry (d_id d)
                         <= total_stake st_entry).
    { rewrite Hlk_d. exact Hs_d_in. }
    pose proof (floor_jump_bound k st_entry (d_id d) Hpos Hs_d_in') as Hjump.
    (* Extract the tick at state_at_step k st_entry. *)
    assert (Hwf_k : wf_state (state_at_step order k st_entry))
      by (apply state_at_step_preserves_wf; auto).
    destruct (tick_some_on_wf order (state_at_step order k st_entry) Hwf_k)
      as [w [st_next Htick_k]].
    rewrite (delta_d_succ_recurrence k st_entry w st_next (d_id d)
                                       Hwf Htick_k).
    specialize (IH d Hd).
    destruct (Nat.eq_dec (d_id d) w) as [Heq|Hne]; [|lia].
    (* Winner case: d_id d = w. *)
    subst w.
    destruct (Z_le_dec (delta_d k st_entry (d_id d)) 0) as [Hd_le_zero|Hd_gt_zero].
    + (* Δ_d(k) ≤ 0 *) lia.
    + (* Δ_d(k) > 0 ; combined with IH gives Δ_d(k) = 1. *)
      assert (Hdelta_eq : delta_d k st_entry (d_id d) = 1) by lia.
      (* Derive floor_jump = 1. *)
      assert (Hsum_k : sum_credits (state_at_step order k st_entry) = 0)
        by (apply sum_credits_state_at_step_clean; auto).
      destruct (winner_credit_plus_stake_pos order
                  (state_at_step order k st_entry) (d_id d) st_next
                  Hwf_k Hsum_k Htick_k)
        as [d_w [Hdw_in [Hdw_id Hdw_pos]]].
      (* d_credit d_w = lookup_credit (state_at_step k st_entry) w *)
      pose proof (lookup_credit_eq (state_at_step order k st_entry)
                                    (d_id d_w) d_w Hwf_k Hdw_in eq_refl)
        as Hlc_dw.
      (* Replace lookup_credit via the delta identity. *)
      rewrite Hdw_id in Hlc_dw.
      pose proof (lookup_credit_via_delta k st_entry d Hwf Hd Hclean)
        as Hlcvd.
      rewrite Hdelta_eq in Hlcvd.
      rewrite Hlc_dw in Hlcvd.
      (* d_stake d_w = d_stake d via state_at_step stake preservation. *)
      pose proof (d_stake_of_winner_via_st_entry k st_entry d_w d
                                                  Hwf Hd Hdw_in Hdw_id)
        as Hsk_eq.
      (* Now Hdw_pos : 0 < d_credit d_w + d_stake d_w
                     = (r_w(k) - 1 · S0) + d_stake d. *)
      rewrite Hsk_eq in Hdw_pos.
      assert (Hcross : r_residue k st_entry (d_id d) + d_stake d
                       >= total_stake st_entry) by lia.
      rewrite <- Hlk_d in Hcross.
      pose proof (floor_jump_eq_one_when_cross k st_entry (d_id d) Hpos
                                                 Hs_d_in' Hcross)
        as Hfj.
      lia.
Qed.

(* === § 2.I — corollary: lower bound on credit ========================== *)

(** [credit_lower_bound] : at every reachable state from clean genesis,
    every delegate's credit satisfies [c_d ≥ −S0].  Direct corollary of
    Phase 2.5 ([delta_d_upper_bound]) via the Phase 1 identity
    [lookup_credit_via_delta] ([c_d = r_d − Δ_d · S0] with [r_d ≥ 0] and
    [Δ_d ≤ 1]).

    This closes one half of [credit_bound]: the [c_d > −S0] direction.
    The matching upper bound [c_d < S0] requires the symmetric
    [delta_d ≥ 0] (or equivalently the absence of [Δ = −1], "case-T"),
    which is the SOLE research-grade residual surfaced by the DeltaInv
    reformulation. *)
Lemma credit_lower_bound :
  forall n st_entry,
    wf_state st_entry ->
    (forall d', In d' st_entry -> d_credit d' = 0) ->
    forall d, In d st_entry ->
    lookup_credit (state_at_step order n st_entry) (d_id d)
    >= - total_stake st_entry.
Proof.
  intros n st_entry Hwf Hclean d Hd.
  rewrite (lookup_credit_via_delta n st_entry d Hwf Hd Hclean).
  pose proof (delta_d_upper_bound n st_entry Hwf Hclean d Hd) as HΔ.
  pose proof (r_residue_bound n st_entry (d_id d)
                              ltac:(destruct Hwf as [_ [_ ?]]; auto))
    as Hr.
  nia.
Qed.

(* =========================================================================
   PHASE 3.A — definitions + tools for case-T (Δ_d = −1)

   Per the file header, [Δ_d = −1] is the "transient overflow" bracket-
   breaking case (case-T): [c_d = r_d + S0 ≥ S0].  The Phase 3 plan
   from the header is "2-tick self-correction at Δ = -1".  This section
   lands the underlying vocabulary and elementary arithmetic facts
   without committing to a specific main theorem; possible targets
   (strict-winner forced, weak self-correction within 2 ticks, Lyapunov
   on count_T) require an additional structural argument and remain
   open.

   What's landed here:
     - [case_T] predicate + decision procedure [case_T_b];
     - [count_T] — number of case-T delegates at step n;
     - [count_T_bound]: 2 · count_T ≤ D (axiomfree from [sum_delta_d_bound]
       + [delta_d_upper_bound]); follows from Σ Δ ≥ 0 and Δ_d ≤ 1
       pointwise;
     - [case_T_credit] / [case_T_credit_ge_S0]: c_d = r_d + S0 ≥ S0
       under case-T (axiomfree from [lookup_credit_via_delta]);
     - Δ transitions: [delta_d_succ_at_T_loser] (Δ_d → -1 - floor_jump
       ∈ {-1, -2}), [delta_d_succ_at_T_winner] (Δ_d → -floor_jump
       ∈ {-1, 0}); both immediate from [delta_d_succ_recurrence];
     - [lookup_stake_in_range]: 0 ≤ lookup_stake st (d_id d) ≤
       total_stake st, removing repeated inline boilerplate.

   Future phases will compose these into a structural argument about
   case-T propagation across ticks.  See file header §"Subsequent
   phases" for the full plan. *)

(* === § 3.A.0 — stake range helper ====================================== *)

Lemma lookup_stake_in_range :
  forall st d,
    wf_state st ->
    In d st ->
    0 <= lookup_stake st (d_id d) <= total_stake st.
Proof.
  intros st d Hwf Hd.
  rewrite (lookup_stake_eq st (d_id d) d Hwf Hd eq_refl).
  split.
  - destruct Hwf as [Hstk _]. rewrite Forall_forall in Hstk.
    apply Hstk; exact Hd.
  - apply d_stake_le_total; auto.
Qed.

(* === § 3.A.1 — case_T predicate + decision procedure =================== *)

(** The case-T predicate: [Δ_d(n) = -1].  Equivalent to [c_d = r_d + S0]
    on reachable states from clean genesis (see [case_T_credit] below). *)
Definition case_T (n : nat) (st_entry : state) (i : delegate) : Prop :=
  delta_d n st_entry i = -1.

(** Boolean decision form, suitable for indicator-style sums. *)
Definition case_T_b (n : nat) (st_entry : state) (i : delegate) : bool :=
  Z.eqb (delta_d n st_entry i) (-1).

Lemma case_T_b_iff :
  forall n st_entry i, case_T_b n st_entry i = true <-> case_T n st_entry i.
Proof.
  intros n st_entry i. unfold case_T_b, case_T.
  split; intros H.
  - apply Z.eqb_eq. exact H.
  - apply Z.eqb_eq. exact H.
Qed.

Lemma case_T_b_indicator :
  forall n st_entry i,
    (if case_T_b n st_entry i then 1 else 0) >= 0
    /\ (if case_T_b n st_entry i then 1 else 0) <= 1.
Proof. intros. destruct (case_T_b n st_entry i); cbn; lia. Qed.

(* === § 3.A.2 — count_T + 2 · count_T ≤ D ============================== *)

(** Number of case-T delegates at step n. *)
Definition count_T (n : nat) (st_entry : state) : Z :=
  sum_over st_entry
    (fun i => if case_T_b n st_entry i then 1 else 0).

Lemma count_T_nonneg :
  forall n st_entry, 0 <= count_T n st_entry.
Proof.
  intros n st_entry. unfold count_T.
  pose proof (sum_over_const st_entry 0) as Hconst.
  rewrite Z.mul_0_l in Hconst. rewrite <- Hconst.
  apply sum_over_le. apply Forall_forall. intros d _.
  destruct (case_T_b n st_entry (d_id d)); cbn; lia.
Qed.

(** Key bound: [2 · count_T ≤ D] axiomfree from [sum_delta_d_bound]
    and [delta_d_upper_bound].

    Argument.  Pointwise [delta_d i ≤ 1] (Phase 2.5).  Decompose:

      Σ delta_d = -count_T + (Σ over non-T delta_d)
                ≤ -count_T + 1 · (D - count_T)
                = D - 2 · count_T.

    With [Σ delta_d ≥ 0] (Phase 2.4), [D - 2 · count_T ≥ 0], i.e.,
    [2 · count_T ≤ D]. *)
Lemma count_T_bound :
  forall n st_entry,
    wf_state st_entry ->
    (forall d', In d' st_entry -> d_credit d' = 0) ->
    2 * count_T n st_entry <= Z.of_nat (length st_entry).
Proof.
  intros n st_entry Hwf Hclean.
  (* Build the auxiliary pointwise sum:
       Σ_{d ∈ st_entry} (1 - [case_T] - delta_d) ≥ 0 (pointwise),
     since delta_d ≤ 1 and [case_T] is 0 or 1.
     Combined with sum_delta_d_bound (Σ Δ ≥ 0) and a counting reshuffle,
     we get 2 · count_T ≤ D. *)
  pose proof (sum_delta_d_bound n st_entry Hwf) as [Hsum_lo _].
  (* Pointwise bound: delta_d (d_id d) + (if case_T_b then 1 else 0) ≤
     ... hmm not directly useful.
     Cleaner: pointwise [(1 if case_T else 0) ≤ ((1 - delta_d) / 2)] is
     awkward over Z.  Use a more direct algebraic accounting:
       delta_d + [Δ = -1 indicator] · 2 ≤ 1 pointwise. *)
  assert (Hpt :
    forall d, In d st_entry ->
      delta_d n st_entry (d_id d)
      + 2 * (if case_T_b n st_entry (d_id d) then 1 else 0)
      <= 1).
  { intros d Hd.
    pose proof (delta_d_upper_bound n st_entry Hwf Hclean d Hd) as HΔ.
    unfold case_T_b. destruct (Z.eqb_spec (delta_d n st_entry (d_id d)) (-1)).
    - rewrite e. lia.
    - lia. }
  (* Sum up Hpt over st_entry. *)
  assert (Hsum_pt :
    sum_over st_entry (delta_d n st_entry)
    + 2 * count_T n st_entry
    <= Z.of_nat (length st_entry)).
  { (* Σ (delta_d + 2 · indicator) ≤ Σ 1 = length st_entry. *)
    pose proof (sum_over_const st_entry 1) as Hconst.
    rewrite Z.mul_1_l in Hconst.
    rewrite <- Hconst.
    transitivity (sum_over st_entry
                    (fun i => delta_d n st_entry i
                            + 2 * (if case_T_b n st_entry i
                                   then 1 else 0))).
    - (* Algebraic: sum_over of sum equals sum of sum_over. *)
      rewrite sum_over_add.
      unfold count_T.
      rewrite (sum_over_mul st_entry 2
                 (fun i => if case_T_b n st_entry i then 1 else 0)).
      reflexivity.
    - apply sum_over_le. apply Forall_forall. exact Hpt. }
  lia.
Qed.

(* === § 3.A.3 — case-T credit identities ============================== *)

(** Under case-T at clean genesis, the pre-tick credit equals
    [r_d + S0]. *)
Lemma case_T_credit :
  forall n st_entry d,
    wf_state st_entry ->
    In d st_entry ->
    (forall d', In d' st_entry -> d_credit d' = 0) ->
    case_T n st_entry (d_id d) ->
    lookup_credit (state_at_step order n st_entry) (d_id d)
    = r_residue n st_entry (d_id d) + total_stake st_entry.
Proof.
  intros n st_entry d Hwf Hd Hclean HT.
  rewrite (lookup_credit_via_delta n st_entry d Hwf Hd Hclean).
  unfold case_T in HT. rewrite HT. lia.
Qed.

(** Corollary: case-T credit is at least [S0]. *)
Lemma case_T_credit_ge_S0 :
  forall n st_entry d,
    wf_state st_entry ->
    In d st_entry ->
    (forall d', In d' st_entry -> d_credit d' = 0) ->
    case_T n st_entry (d_id d) ->
    lookup_credit (state_at_step order n st_entry) (d_id d)
    >= total_stake st_entry.
Proof.
  intros n st_entry d Hwf Hd Hclean HT.
  rewrite (case_T_credit n st_entry d Hwf Hd Hclean HT).
  pose proof (r_residue_bound n st_entry (d_id d)
                ltac:(destruct Hwf as [_ [_ ?]]; auto)) as Hr.
  lia.
Qed.

(* === § 3.A.4 — Δ transitions across a single tick ====================== *)

(** Case-T loser: a non-winner d with Δ_d(n) = -1 has
    Δ_d(n+1) = -1 - floor_jump ∈ {-1, -2}. *)
Lemma delta_d_succ_at_T_loser :
  forall n st_entry w st_next i,
    wf_state st_entry ->
    tick order (state_at_step order n st_entry) = Some (w, st_next) ->
    case_T n st_entry i ->
    i <> w ->
    delta_d (S n) st_entry i = -1 - floor_jump n st_entry i.
Proof.
  intros n st_entry w st_next i Hwf Htick HT Hne.
  rewrite (delta_d_succ_recurrence n st_entry w st_next i Hwf Htick).
  unfold case_T in HT. rewrite HT.
  destruct (Nat.eq_dec i w) as [Heq|_]; [contradiction|lia].
Qed.

(** Case-T loser bound: [Δ_d(n+1) ∈ {-1, -2}]. *)
Lemma delta_d_succ_at_T_loser_range :
  forall n st_entry w st_next d,
    wf_state st_entry ->
    In d st_entry ->
    tick order (state_at_step order n st_entry) = Some (w, st_next) ->
    case_T n st_entry (d_id d) ->
    d_id d <> w ->
    -2 <= delta_d (S n) st_entry (d_id d) <= -1.
Proof.
  intros n st_entry w st_next d Hwf Hd Htick HT Hne.
  rewrite (delta_d_succ_at_T_loser n st_entry w st_next (d_id d)
                                     Hwf Htick HT Hne).
  pose proof (floor_jump_bound n st_entry (d_id d)
                ltac:(destruct Hwf as [_ [_ ?]]; auto)
                (lookup_stake_in_range st_entry d Hwf Hd)) as Hfj.
  lia.
Qed.

(** Case-T winner: a delegate d that wins step n+1 with Δ_d(n) = -1
    has Δ_d(n+1) = -floor_jump ∈ {-1, 0}. *)
Lemma delta_d_succ_at_T_winner :
  forall n st_entry w st_next,
    wf_state st_entry ->
    tick order (state_at_step order n st_entry) = Some (w, st_next) ->
    case_T n st_entry w ->
    delta_d (S n) st_entry w = - floor_jump n st_entry w.
Proof.
  intros n st_entry w st_next Hwf Htick HT.
  rewrite (delta_d_succ_recurrence n st_entry w st_next w Hwf Htick).
  unfold case_T in HT. rewrite HT.
  destruct (Nat.eq_dec w w) as [_|H]; [lia|contradiction].
Qed.

(** Case-T winner bound: [Δ_d(n+1) ∈ {-1, 0}]. *)
Lemma delta_d_succ_at_T_winner_range :
  forall n st_entry w st_next d,
    wf_state st_entry ->
    In d st_entry ->
    d_id d = w ->
    tick order (state_at_step order n st_entry) = Some (w, st_next) ->
    case_T n st_entry w ->
    -1 <= delta_d (S n) st_entry w <= 0.
Proof.
  intros n st_entry w st_next d Hwf Hd Hid Htick HT. subst w.
  rewrite (delta_d_succ_at_T_winner n st_entry (d_id d) st_next Hwf Htick HT).
  pose proof (floor_jump_bound n st_entry (d_id d)
                ltac:(destruct Hwf as [_ [_ ?]]; auto)
                (lookup_stake_in_range st_entry d Hwf Hd)) as Hfj.
  lia.
Qed.

(* =========================================================================
   PHASE 3.B — pointwise characterizations + post-credit identity + winner
                bound when count_T ≥ 1
   ========================================================================= *)

(* === § 3.B.1 — floor_jump pointwise characterization =================== *)

(** [floor_jump = 0] iff there is no proportional-quotient crossing
    between step [n] and [n+1], i.e., [r_d(n) + s_d < S0]. *)
Lemma floor_jump_zero_iff :
  forall n st_entry i,
    total_stake st_entry > 0 ->
    0 <= lookup_stake st_entry i <= total_stake st_entry ->
    floor_jump n st_entry i = 0
    <-> r_residue n st_entry i + lookup_stake st_entry i
        < total_stake st_entry.
Proof.
  intros n st_entry i Hpos [Hs0 HsS0].
  unfold floor_jump, floor_ideal, r_residue.
  set (s := lookup_stake st_entry i) in *.
  set (S0 := total_stake st_entry) in *.
  pose proof (Z.div_mod (Z.of_nat n * s) S0 ltac:(lia)) as Hdm_n.
  pose proof (Z.div_mod (Z.of_nat (S n) * s) S0 ltac:(lia)) as Hdm_Sn.
  pose proof (Z.mod_pos_bound (Z.of_nat n * s) S0 ltac:(lia)) as Hmod_n.
  pose proof (Z.mod_pos_bound (Z.of_nat (S n) * s) S0 ltac:(lia)) as Hmod_Sn.
  rewrite Nat2Z.inj_succ in Hdm_Sn.
  split; intros H; nia.
Qed.

(** [floor_jump = 1] iff the crossing happens, i.e., [r_d(n) + s_d ≥ S0]. *)
Lemma floor_jump_one_iff :
  forall n st_entry i,
    total_stake st_entry > 0 ->
    0 <= lookup_stake st_entry i <= total_stake st_entry ->
    floor_jump n st_entry i = 1
    <-> r_residue n st_entry i + lookup_stake st_entry i
        >= total_stake st_entry.
Proof.
  intros n st_entry i Hpos Hs_range.
  pose proof (floor_jump_bound n st_entry i Hpos Hs_range) as Hbnd.
  split; intros H.
  - (* floor_jump = 1 → r + s ≥ S0.  Contradict floor_jump_zero_iff. *)
    destruct (Z_lt_le_dec
                (r_residue n st_entry i + lookup_stake st_entry i)
                (total_stake st_entry)) as [Hlt|Hge].
    + exfalso. apply (floor_jump_zero_iff n st_entry i Hpos Hs_range) in Hlt.
      lia.
    + lia.
  - (* r + s ≥ S0 → floor_jump = 1.  Use the existing closure lemma. *)
    apply (floor_jump_eq_one_when_cross n st_entry i Hpos Hs_range). lia.
Qed.

(* === § 3.B.2 — Σ c_d_post = S0 under clean genesis ===================== *)

(** Post-credit-increment sum equals [S0] (the total stake) at every
    state reachable from clean genesis. *)
Lemma sum_credits_post_credit_increment_clean :
  forall n st_entry,
    wf_state st_entry ->
    (forall d, In d st_entry -> d_credit d = 0) ->
    sum_credits (credit_increment (state_at_step order n st_entry))
    = total_stake st_entry.
Proof.
  intros n st_entry Hwf Hclean.
  rewrite (credit_increment_sum_credits (state_at_step order n st_entry)).
  rewrite (sum_credits_state_at_step_clean n st_entry Hwf Hclean).
  rewrite (state_at_step_preserves_total_stake order n st_entry Hwf).
  lia.
Qed.

(* === § 3.B.3 — case-T post-credit identity ============================ *)

(** Under case-T, the post-credit-increment credit of [d_id d] equals
    [r_d + S0 + s_d]. *)
Lemma case_T_credit_post :
  forall n st_entry d,
    wf_state st_entry ->
    In d st_entry ->
    (forall d', In d' st_entry -> d_credit d' = 0) ->
    case_T n st_entry (d_id d) ->
    lookup_credit (credit_increment (state_at_step order n st_entry)) (d_id d)
    = r_residue n st_entry (d_id d) + total_stake st_entry + d_stake d.
Proof.
  intros n st_entry d Hwf Hd Hclean HT.
  rewrite (lookup_credit_credit_increment
             (state_at_step order n st_entry) (d_id d)).
  rewrite (case_T_credit n st_entry d Hwf Hd Hclean HT).
  rewrite (lookup_stake_state_at_step order n st_entry (d_id d) Hwf).
  rewrite (lookup_stake_eq st_entry (d_id d) d Hwf Hd eq_refl). reflexivity.
Qed.

(** Corollary: case-T post-credit is at least [S0]. *)
Lemma case_T_credit_post_ge_S0 :
  forall n st_entry d,
    wf_state st_entry ->
    In d st_entry ->
    (forall d', In d' st_entry -> d_credit d' = 0) ->
    case_T n st_entry (d_id d) ->
    lookup_credit (credit_increment (state_at_step order n st_entry)) (d_id d)
    >= total_stake st_entry.
Proof.
  intros n st_entry d Hwf Hd Hclean HT.
  rewrite (case_T_credit_post n st_entry d Hwf Hd Hclean HT).
  destruct Hwf as [Hstk [_ Hpos]].
  pose proof (r_residue_bound n st_entry (d_id d) Hpos) as Hr.
  rewrite Forall_forall in Hstk.
  pose proof (Hstk d Hd) as Hs_d. lia.
Qed.

(* === § 3.B.4 — case-T stays-or-corrects iff no-cross ================== *)

(** Case-T loser: stays at [Δ = -1] iff there is no proportional
    crossing.  Equivalent: drops to [-2] iff there is a crossing. *)
Lemma case_T_loser_stays_iff :
  forall n st_entry w st_next d,
    wf_state st_entry ->
    In d st_entry ->
    tick order (state_at_step order n st_entry) = Some (w, st_next) ->
    case_T n st_entry (d_id d) ->
    d_id d <> w ->
    case_T (S n) st_entry (d_id d)
    <-> r_residue n st_entry (d_id d) + lookup_stake st_entry (d_id d)
        < total_stake st_entry.
Proof.
  intros n st_entry w st_next d Hwf Hd Htick HT Hne.
  unfold case_T.
  rewrite (delta_d_succ_at_T_loser n st_entry w st_next (d_id d)
                                     Hwf Htick HT Hne).
  pose proof (floor_jump_bound n st_entry (d_id d)
                ltac:(destruct Hwf as [_ [_ ?]]; auto)
                (lookup_stake_in_range st_entry d Hwf Hd)) as Hfj.
  pose proof (floor_jump_zero_iff n st_entry (d_id d)
                ltac:(destruct Hwf as [_ [_ ?]]; auto)
                (lookup_stake_in_range st_entry d Hwf Hd)) as Hiff0.
  split.
  - intros Heq.
    assert (floor_jump n st_entry (d_id d) = 0) by lia.
    apply Hiff0; assumption.
  - intros Hcross.
    apply Hiff0 in Hcross. lia.
Qed.

(** Case-T winner: corrects to [Δ = 0] iff there is no proportional
    crossing.  Equivalent: stays at [-1] iff there is a crossing. *)
Lemma case_T_winner_corrects_iff :
  forall n st_entry w st_next d,
    wf_state st_entry ->
    In d st_entry ->
    d_id d = w ->
    tick order (state_at_step order n st_entry) = Some (w, st_next) ->
    case_T n st_entry w ->
    delta_d (S n) st_entry w = 0
    <-> r_residue n st_entry (d_id d) + lookup_stake st_entry (d_id d)
        < total_stake st_entry.
Proof.
  intros n st_entry w st_next d Hwf Hd Hid Htick HT. subst w.
  rewrite (delta_d_succ_at_T_winner n st_entry (d_id d) st_next Hwf Htick HT).
  pose proof (floor_jump_zero_iff n st_entry (d_id d)
                ltac:(destruct Hwf as [_ [_ ?]]; auto)
                (lookup_stake_in_range st_entry d Hwf Hd)) as Hiff0.
  pose proof (floor_jump_bound n st_entry (d_id d)
                ltac:(destruct Hwf as [_ [_ ?]]; auto)
                (lookup_stake_in_range st_entry d Hwf Hd)) as Hfj.
  split.
  - intros Heq.
    assert (floor_jump n st_entry (d_id d) = 0) by lia.
    apply Hiff0; assumption.
  - intros Hcross.
    apply Hiff0 in Hcross. lia.
Qed.

(* === § 3.B.5 — winner credit lower bound when count_T ≥ 1 ============= *)

(** When there exists a case-T delegate at step [n], the tick winner's
    post-credit-increment value is at least [S0].  Proof: case-T's
    [c_d_post ≥ S0] (Phase 3.B.3); winner is argmax of c_post; therefore
    winner ≥ case-T's value ≥ S0. *)
Lemma winner_credit_post_ge_S0_when_case_T :
  forall n st_entry w st_next d_T,
    wf_state st_entry ->
    In d_T st_entry ->
    (forall d', In d' st_entry -> d_credit d' = 0) ->
    case_T n st_entry (d_id d_T) ->
    tick order (state_at_step order n st_entry) = Some (w, st_next) ->
    exists d_w,
      In d_w (state_at_step order n st_entry)
      /\ d_id d_w = w
      /\ d_credit d_w + d_stake d_w >= total_stake st_entry.
Proof.
  intros n st_entry w st_next d_T Hwf Hd_T Hclean HT Htick.
  pose proof (state_at_step_preserves_wf order n st_entry Hwf) as Hwf_n.
  pose proof (state_at_step_preserves_d_ids order n st_entry Hwf) as Hids.
  (* Get d_T-image in state_at_step n st_entry via id preservation. *)
  assert (Hd_T_in_step : In (d_id d_T) (map d_id (state_at_step order n st_entry))).
  { rewrite Hids. apply in_map_iff. exists d_T. split; [reflexivity|exact Hd_T]. }
  apply in_map_iff in Hd_T_in_step.
  destruct Hd_T_in_step as [d_T' [Hd_T'_id Hd_T'_in]].
  (* Case-T post-credit on the image. *)
  assert (Hpost_T : d_credit d_T' + d_stake d_T' >= total_stake st_entry).
  { (* d_credit d_T' = lookup_credit (state_at_step) (d_id d_T') *)
    pose proof (lookup_credit_eq (state_at_step order n st_entry)
                                  (d_id d_T') d_T' Hwf_n Hd_T'_in eq_refl)
      as Hlc_eq.
    rewrite Hd_T'_id in Hlc_eq.
    pose proof (case_T_credit_ge_S0 n st_entry d_T Hwf Hd_T Hclean HT) as HcT.
    (* d_stake d_T' = lookup_stake (state_at_step) (d_id d_T) = d_stake d_T *)
    pose proof (lookup_stake_eq (state_at_step order n st_entry)
                                 (d_id d_T') d_T' Hwf_n Hd_T'_in eq_refl)
      as Hlk_eq.
    rewrite Hd_T'_id in Hlk_eq.
    rewrite (lookup_stake_state_at_step order n st_entry (d_id d_T) Hwf) in Hlk_eq.
    rewrite (lookup_stake_eq st_entry (d_id d_T) d_T Hwf Hd_T eq_refl) in Hlk_eq.
    (* d_stake d_T' ≥ 0 from wf_state on state_at_step. *)
    destruct Hwf_n as [Hstk_n _].
    rewrite Forall_forall in Hstk_n.
    pose proof (Hstk_n d_T' Hd_T'_in) as Hs_T'_pos. lia. }
  (* Apply pick_winner_max to the credit_increment state. *)
  unfold tick in Htick.
  destruct (pick_winner order (credit_increment (state_at_step order n st_entry)))
    as [winner|] eqn:Hpw; [|discriminate].
  injection Htick as <- <-.
  (* Map d_T' through credit_increment. *)
  pose (d_T_ci := mkDelegateState (d_id d_T') (d_stake d_T')
                                    (d_credit d_T' + d_stake d_T')).
  assert (Hd_T_ci_in : In d_T_ci (credit_increment (state_at_step order n st_entry))).
  { unfold credit_increment, d_T_ci.
    apply in_map_iff. exists d_T'. split; [reflexivity|exact Hd_T'_in]. }
  destruct (pick_winner_max order
              (credit_increment (state_at_step order n st_entry))
              winner Hpw d_T_ci Hd_T_ci_in)
    as [d_w_ci [Hd_w_ci_in [Hd_w_ci_id Hle]]].
  (* d_w_ci lives in credit_increment; lift back to state_at_step. *)
  unfold credit_increment in Hd_w_ci_in.
  apply in_map_iff in Hd_w_ci_in.
  destruct Hd_w_ci_in as [d_w_orig [Hd_eq Hd_w_orig_in]].
  exists d_w_orig. split; [exact Hd_w_orig_in|].
  rewrite <- Hd_eq in Hd_w_ci_id, Hle. cbn in Hd_w_ci_id, Hle.
  split; [exact Hd_w_ci_id|].
  unfold d_T_ci in Hle. cbn in Hle. lia.
Qed.

(* =========================================================================
   PHASE 3.C — algebraic engine for the Phase 4 D ≤ 3 closure.

   The induction "Δ_d(n) ≥ -1 → Δ_d(n+1) ≥ -1" breaks only at the
   case-T loser case with proportional crossing (r_d + s_d ≥ S0), which
   would drop Δ_d to -2.  Phase 3.C shows that whenever this case
   triggers, the tick winner ALSO has Δ_w(n) ≤ -1 — propagating the
   "case-T-or-worse" pattern.

   Combined with [count_T_bound] (2·count_T ≤ D), this gives at D ≤ 3
   that at most one delegate is case-T at any step, so a case-T loser
   cross would force the winner to be a second case-T delegate —
   contradicting count_T ≤ 1.

   Phase 3.C lands the algebraic engine without committing to the
   inductive lift (which is Phase 4's job): we don't yet conclude
   "Δ_d(n) ≥ -1 globally".  We provide the conditional building blocks
   (3.C.1 – 3.C.4) so Phase 4 can compose them into the D ≤ 3 closure
   and the D ≥ 4 Section Hypothesis. *)

(* === § 3.C.1 — case-T loser with cross has c_post ≥ 2·S0 =============== *)

(** When case-T fires AND there is a proportional crossing
    ([r_d + s_d ≥ S0]), the post-credit-increment value is at least
    [2·S0]. *)
Lemma case_T_credit_post_ge_2S0_when_cross :
  forall n st_entry d,
    wf_state st_entry ->
    In d st_entry ->
    (forall d', In d' st_entry -> d_credit d' = 0) ->
    case_T n st_entry (d_id d) ->
    r_residue n st_entry (d_id d) + lookup_stake st_entry (d_id d)
    >= total_stake st_entry ->
    lookup_credit (credit_increment (state_at_step order n st_entry)) (d_id d)
    >= 2 * total_stake st_entry.
Proof.
  intros n st_entry d Hwf Hd Hclean HT Hcross.
  rewrite (case_T_credit_post n st_entry d Hwf Hd Hclean HT).
  rewrite (lookup_stake_eq st_entry (d_id d) d Hwf Hd eq_refl) in Hcross. lia.
Qed.

(* === § 3.C.2 — c_post ≥ 2·S0 ⟹ Δ ≤ -1 (algebraic) ==================== *)

(** Algebraic implication: if a delegate's post-credit-increment value
    at [state_at_step n] is at least [2·S0], its [Δ_d(n)] is at most
    [-1].  Pure consequence of [lookup_credit_via_delta] and the bounds
    [r_d < S0], [s_d ≤ S0]. *)
Lemma delta_le_minus_one_when_post_credit_ge_2S0 :
  forall n st_entry d,
    wf_state st_entry ->
    In d st_entry ->
    (forall d', In d' st_entry -> d_credit d' = 0) ->
    lookup_credit (credit_increment (state_at_step order n st_entry)) (d_id d)
    >= 2 * total_stake st_entry ->
    delta_d n st_entry (d_id d) <= -1.
Proof.
  intros n st_entry d Hwf Hd Hclean Hpost_ge.
  pose proof Hwf as Hwf'.
  destruct Hwf' as [Hstk [Hnd Hpos]].
  rewrite Forall_forall in Hstk.
  pose proof (Hstk d Hd) as Hs_d_pos.
  pose proof (d_stake_le_total st_entry d Hwf Hd) as Hs_d_S0.
  pose proof (r_residue_bound n st_entry (d_id d) Hpos) as Hr.
  rewrite (lookup_credit_credit_increment
             (state_at_step order n st_entry) (d_id d)) in Hpost_ge.
  rewrite (lookup_credit_via_delta n st_entry d Hwf Hd Hclean) in Hpost_ge.
  rewrite (lookup_stake_state_at_step order n st_entry (d_id d) Hwf) in Hpost_ge.
  rewrite (lookup_stake_eq st_entry (d_id d) d Hwf Hd eq_refl) in Hpost_ge.
  nia.
Qed.

(* === § 3.C.3 — winner Δ ≤ -1 when ∃ case-T loser with cross ============ *)

(** Engine lemma: if there exists a case-T delegate [d_T] with cross at
    step [n] that is NOT the winner [w] (i.e., the cross loses), then
    the winner has [Δ_w(n) ≤ -1] ("case-T or worse").

    Argument.
      * case-T loser with cross has [c_d_post ≥ 2·S0] (Phase 3.C.1).
      * Therefore [max c_post ≥ 2·S0]; the winner is argmax, so
        [c_w_post ≥ 2·S0].
      * By Phase 3.C.2, [Δ_w(n) ≤ -1]. *)
Lemma winner_delta_le_minus_one_when_case_T_loser_cross :
  forall n st_entry w st_next d_T,
    wf_state st_entry ->
    In d_T st_entry ->
    (forall d', In d' st_entry -> d_credit d' = 0) ->
    case_T n st_entry (d_id d_T) ->
    r_residue n st_entry (d_id d_T) + lookup_stake st_entry (d_id d_T)
    >= total_stake st_entry ->
    d_id d_T <> w ->
    tick order (state_at_step order n st_entry) = Some (w, st_next) ->
    exists d_w,
      In d_w st_entry
      /\ d_id d_w = w
      /\ delta_d n st_entry w <= -1.
Proof.
  intros n st_entry w st_next d_T Hwf Hd_T Hclean HT Hcross Hne Htick.
  pose proof (state_at_step_preserves_wf order n st_entry Hwf) as Hwf_n.
  pose proof (state_at_step_preserves_d_ids order n st_entry Hwf) as Hids.
  (* Step 1: build case-T loser image d_T' in state_at_step. *)
  assert (Hd_T_in_step : In (d_id d_T) (map d_id (state_at_step order n st_entry))).
  { rewrite Hids. apply in_map_iff. exists d_T; split; [reflexivity|exact Hd_T]. }
  apply in_map_iff in Hd_T_in_step.
  destruct Hd_T_in_step as [d_T' [Hd_T'_id Hd_T'_in]].
  (* Step 2: bound on d_T's credit_increment value (≥ 2·S0). *)
  pose proof (case_T_credit_post_ge_2S0_when_cross n st_entry d_T
                                                    Hwf Hd_T Hclean HT Hcross)
    as Hpost_T_2S0.
  (* Bridge to d_T's representative in credit_increment(state_at_step). *)
  set (st_n := state_at_step order n st_entry) in *.
  remember (mkDelegateState (d_id d_T') (d_stake d_T')
                              (d_credit d_T' + d_stake d_T'))
    as d_T_ci eqn:Hd_T_ci_def.
  assert (Hd_T_ci_in : In d_T_ci (credit_increment st_n)).
  { rewrite Hd_T_ci_def.
    unfold credit_increment.
    apply in_map_iff. exists d_T'; split; [reflexivity|exact Hd_T'_in]. }
  assert (Hd_T_ci_credit : d_credit d_T_ci >= 2 * total_stake st_entry).
  { rewrite Hd_T_ci_def. cbn [d_credit].
    pose proof (lookup_credit_eq st_n (d_id d_T') d_T' Hwf_n Hd_T'_in eq_refl)
      as Hlc_eq.
    pose proof (lookup_stake_eq st_n (d_id d_T') d_T' Hwf_n Hd_T'_in eq_refl)
      as Hlk_eq.
    rewrite Hd_T'_id in Hlc_eq, Hlk_eq.
    rewrite (lookup_credit_credit_increment st_n (d_id d_T)) in Hpost_T_2S0.
    rewrite Hlc_eq, Hlk_eq in Hpost_T_2S0. lia. }
  (* Step 3: argmax via pick_winner_max. *)
  unfold tick in Htick.
  destruct (pick_winner order (credit_increment st_n))
    as [winner|] eqn:Hpw; [|discriminate].
  injection Htick as <- <-.
  destruct (pick_winner_max order (credit_increment st_n) winner Hpw
              d_T_ci Hd_T_ci_in)
    as [d_w_ci [Hd_w_ci_in [Hd_w_ci_id Hle]]].
  (* d_w_ci ∈ credit_increment, lift to d_w_orig ∈ state_at_step. *)
  unfold credit_increment in Hd_w_ci_in.
  apply in_map_iff in Hd_w_ci_in.
  destruct Hd_w_ci_in as [d_w_orig [Hd_eq Hd_w_orig_in]].
  rewrite <- Hd_eq in Hd_w_ci_id, Hle. cbn in Hd_w_ci_id, Hle.
  (* Lift d_w_orig to d_w ∈ st_entry via id preservation. *)
  assert (Hd_w_orig_id_in : In (d_id d_w_orig) (map d_id st_entry)).
  { rewrite <- Hids. apply in_map_iff. exists d_w_orig; split; [reflexivity|auto]. }
  apply in_map_iff in Hd_w_orig_id_in.
  destruct Hd_w_orig_id_in as [d_w [Hd_w_id_eq Hd_w_in]].
  exists d_w. split; [exact Hd_w_in|]. split; [rewrite <- Hd_w_ci_id; exact Hd_w_id_eq|].
  (* d_credit d_w_orig ≥ 2 · S0 from d_T_ci bound and argmax. *)
  assert (Hd_w_orig_credit : d_credit d_w_orig + d_stake d_w_orig
                              >= 2 * total_stake st_entry).
  { rewrite Hd_T_ci_def in Hle, Hd_T_ci_credit.
    cbn [d_credit] in Hle, Hd_T_ci_credit. lia. }
  (* Translate to lookup_credit at credit_increment. *)
  set (post := lookup_credit (credit_increment st_n) (d_id d_w_orig)).
  assert (Hpost_eq : post = d_credit d_w_orig + d_stake d_w_orig).
  { unfold post.
    pose proof (lookup_credit_eq st_n (d_id d_w_orig) d_w_orig Hwf_n Hd_w_orig_in
                                  eq_refl) as Hlc.
    pose proof (lookup_stake_eq st_n (d_id d_w_orig) d_w_orig Hwf_n Hd_w_orig_in
                                  eq_refl) as Hlk.
    rewrite (lookup_credit_credit_increment st_n (d_id d_w_orig)).
    rewrite Hlc, Hlk. reflexivity. }
  assert (Hpost_ge_2S0 : post >= 2 * total_stake st_entry).
  { rewrite Hpost_eq. exact Hd_w_orig_credit. }
  (* Now plug into delta_le_minus_one_when_post_credit_ge_2S0. *)
  (* We need a d ∈ st_entry with d_id d = d_id d_w_orig.  d_w fits. *)
  pose proof (delta_le_minus_one_when_post_credit_ge_2S0 n st_entry d_w
                Hwf Hd_w_in Hclean) as HΔ_w.
  rewrite Hd_w_id_eq in HΔ_w.
  rewrite <- Hd_w_ci_id. apply HΔ_w.
  unfold post in Hpost_ge_2S0. exact Hpost_ge_2S0.
Qed.

(* === § 3.C.4 — Δ ≥ -1 global predicate + conditional corollary ========== *)

(** [delta_d_ge_minus_one_at n st_entry] : symmetric lower bound on
    [Δ] at step [n] (the SOLE research-grade residual of the DeltaInv
    chain, per the file header).  Used as an inductive hypothesis. *)
Definition delta_d_ge_minus_one_at (n : nat) (st_entry : state) : Prop :=
  forall d, In d st_entry -> delta_d n st_entry (d_id d) >= -1.

(** Conditional Phase-4 stepping stone: under [delta_d_ge_minus_one_at]
    at step [n], a case-T loser with cross forces the winner to be
    case-T (Δ_w = -1 exactly). *)
Lemma winner_is_case_T_when_loser_cross_under_delta_ge_minus_one :
  forall n st_entry w st_next d_T,
    wf_state st_entry ->
    In d_T st_entry ->
    (forall d', In d' st_entry -> d_credit d' = 0) ->
    delta_d_ge_minus_one_at n st_entry ->
    case_T n st_entry (d_id d_T) ->
    r_residue n st_entry (d_id d_T) + lookup_stake st_entry (d_id d_T)
    >= total_stake st_entry ->
    d_id d_T <> w ->
    tick order (state_at_step order n st_entry) = Some (w, st_next) ->
    exists d_w,
      In d_w st_entry /\ d_id d_w = w /\ case_T n st_entry w.
Proof.
  intros n st_entry w st_next d_T Hwf Hd_T Hclean Hge HT Hcross Hne Htick.
  destruct (winner_delta_le_minus_one_when_case_T_loser_cross
              n st_entry w st_next d_T Hwf Hd_T Hclean HT Hcross Hne Htick)
    as [d_w [Hd_w_in [Hd_w_id HΔ_w]]].
  exists d_w. split; [exact Hd_w_in|]. split; [exact Hd_w_id|].
  unfold case_T.
  pose proof (Hge d_w Hd_w_in) as Hge_w.
  rewrite Hd_w_id in Hge_w. lia.
Qed.

(* =========================================================================
   PHASE 4 — D ≤ 3 axiomfree closure of [delta_d_ge_minus_one_at]

   Compose the Phase 3 toolkit into a per-step induction that closes
   [delta_d_ge_minus_one_at] at every reachable state from clean genesis
   under [length st_entry ≤ 3].  The argument is:

     - IH at step n : [delta_d_ge_minus_one_at order n st_entry].
     - At step n+1, for each d ∈ st_entry:
         (a) d is winner             : Δ_d(n+1) ≥ Δ_d(n) ≥ -1.
         (b) Δ_d(n) ≥ 0 non-winner   : Δ_d(n+1) ≥ 0 - 1 = -1.
         (c) Δ_d(n) = -1 non-winner  : floor_jump = 0 (no cross) → -1;
                                       floor_jump = 1 (cross) → contradicts
                                       count_T ≤ ⌊D/2⌋ = 1 at D ≤ 3,
                                       since Phase 3.C's engine forces the
                                       winner to also be case-T, giving
                                       count_T ≥ 2.

   For D ≥ 4, step (c)-cross is not contradictable algebraically and is
   relegated to a [Section Hypothesis at_most_one_delta_minus_one_
   reachable] — strictly cleaner than F-02 narrow (1 reachability
   precondition + 2-witness quantification vs F-02's 7 wire-up + 3-witness).
   This Section Hypothesis is NOT introduced here; this section commits
   only the unconditional D ≤ 3 closure plus the credit-lower-bound
   corollary. *)

(* === § 4.A.0 — sum_over list-decomposition helpers ===================== *)

Lemma sum_over_cons :
  forall d rest f,
    sum_over (d :: rest) f = f (d_id d) + sum_over rest f.
Proof.
  intros d rest f. unfold sum_over. cbn.
  rewrite (sum_over_seed_split f rest). reflexivity.
Qed.

Lemma sum_over_nil : forall f, sum_over [] f = 0.
Proof. intros. reflexivity. Qed.

Lemma sum_over_app :
  forall l1 l2 f,
    sum_over (l1 ++ l2) f = sum_over l1 f + sum_over l2 f.
Proof.
  intros l1 l2 f. induction l1 as [|d rest IH].
  - cbn [app]. change (sum_over [] f) with 0%Z. lia.
  - cbn [app]. rewrite !sum_over_cons. rewrite IH. lia.
Qed.

(* === § 4.A.1 — indicator sum bounds and count_T ≥ 2 =================== *)

(** Generic non-negativity of an indicator sum. *)
Lemma sum_over_indicator_nonneg :
  forall (st : state) (f : delegate -> bool),
    sum_over st (fun i => if f i then 1 else 0) >= 0.
Proof.
  intros st f. induction st as [|d rest IH].
  - unfold sum_over. cbn. lia.
  - rewrite sum_over_cons. destruct (f (d_id d)); lia.
Qed.

(** Generic indicator ≥ 1 when some element witnesses the predicate. *)
Lemma sum_over_indicator_ge_1 :
  forall (st : state) (f : delegate -> bool) (d : delegate_state),
    In d st ->
    f (d_id d) = true ->
    sum_over st (fun i => if f i then 1 else 0) >= 1.
Proof.
  intros st f d Hd Hf.
  destruct (in_split d st Hd) as [l1 [l2 Heq_st]].
  rewrite Heq_st. rewrite sum_over_app, sum_over_cons.
  rewrite Hf.
  pose proof (sum_over_indicator_nonneg l1 f) as Hl1.
  pose proof (sum_over_indicator_nonneg l2 f) as Hl2.
  lia.
Qed.

(** Two distinct case-T delegates force [count_T ≥ 2]. *)
Lemma count_T_ge_2_when_two_case_T :
  forall n st_entry d1 d2,
    wf_state st_entry ->
    In d1 st_entry ->
    In d2 st_entry ->
    d_id d1 <> d_id d2 ->
    case_T n st_entry (d_id d1) ->
    case_T n st_entry (d_id d2) ->
    count_T n st_entry >= 2.
Proof.
  intros n st_entry d1 d2 Hwf Hd1 Hd2 Hid_ne HT1 HT2.
  unfold count_T.
  destruct (in_split d1 st_entry Hd1) as [l1 [l2 Heq_st]].
  assert (Hcase_T_b_d1 : case_T_b n st_entry (d_id d1) = true)
    by (apply case_T_b_iff; exact HT1).
  assert (Hcase_T_b_d2 : case_T_b n st_entry (d_id d2) = true)
    by (apply case_T_b_iff; exact HT2).
  (* Decompose the outer sum_over via Heq_st only (keep the inner case_T_b's
     [st_entry] reference intact). *)
  assert (Hsum_eq :
    sum_over st_entry (fun i => if case_T_b n st_entry i then 1 else 0)
    = sum_over l1 (fun i => if case_T_b n st_entry i then 1 else 0)
    + (if case_T_b n st_entry (d_id d1) then 1 else 0)
    + sum_over l2 (fun i => if case_T_b n st_entry i then 1 else 0)).
  { rewrite Heq_st at 1. rewrite sum_over_app, sum_over_cons. lia. }
  rewrite Hsum_eq.
  rewrite Hcase_T_b_d1.
  (* d2 ∈ l1 ∪ l2 (since d_id d2 ≠ d_id d1). *)
  rewrite Heq_st in Hd2.
  apply in_app_or in Hd2.
  destruct Hd2 as [Hd2_l1 | [Heq_d12 | Hd2_l2]].
  - (* d2 ∈ l1 : indicator sum over l1 ≥ 1. *)
    pose proof (sum_over_indicator_ge_1 l1
                  (fun i => case_T_b n st_entry i) d2 Hd2_l1
                  Hcase_T_b_d2) as Hl1.
    pose proof (sum_over_indicator_nonneg l2
                  (fun i => case_T_b n st_entry i)) as Hl2.
    lia.
  - (* d2 = d1, contradicts d_id_ne. *)
    exfalso. apply Hid_ne. rewrite Heq_d12. reflexivity.
  - (* d2 ∈ l2 : indicator sum over l2 ≥ 1. *)
    pose proof (sum_over_indicator_nonneg l1
                  (fun i => case_T_b n st_entry i)) as Hl1.
    pose proof (sum_over_indicator_ge_1 l2
                  (fun i => case_T_b n st_entry i) d2 Hd2_l2
                  Hcase_T_b_d2) as Hl2.
    lia.
Qed.

(* === § 4.A.2 — per-step preservation of [delta_d_ge_minus_one_at] at D≤3 *)

Lemma delta_d_ge_minus_one_succ_at_D3 :
  forall n st_entry,
    wf_state st_entry ->
    Z.of_nat (length st_entry) <= 3 ->
    (forall d', In d' st_entry -> d_credit d' = 0) ->
    delta_d_ge_minus_one_at n st_entry ->
    delta_d_ge_minus_one_at (S n) st_entry.
Proof.
  intros n st_entry Hwf Hlen Hclean Hge.
  unfold delta_d_ge_minus_one_at.
  intros d Hd.
  (* Extract the n-th tick. *)
  assert (Hwf_n : wf_state (state_at_step order n st_entry))
    by (apply state_at_step_preserves_wf; auto).
  destruct (tick_some_on_wf order (state_at_step order n st_entry) Hwf_n)
    as [w [st_next Htick]].
  rewrite (delta_d_succ_recurrence n st_entry w st_next (d_id d) Hwf Htick).
  pose proof (floor_jump_bound n st_entry (d_id d)
                ltac:(destruct Hwf as [_ [_ ?]]; auto)
                (lookup_stake_in_range st_entry d Hwf Hd)) as Hfj.
  pose proof (Hge d Hd) as HΔd.
  (* Case-split on d = w vs d ≠ w. *)
  destruct (Nat.eq_dec (d_id d) w) as [Heq|Hne].
  - (* Winner: ind_winner = 1.  Δ_d(n+1) = Δ_d(n) + 1 - floor_jump ≥ -1. *)
    subst w.
    destruct (Nat.eq_dec (d_id d) (d_id d)) as [_|Hnoteq]; [|contradiction].
    lia.
  - (* Non-winner: ind_winner = 0.  Δ_d(n+1) = Δ_d(n) - floor_jump. *)
    destruct (Nat.eq_dec (d_id d) w) as [Heq|_]; [contradiction|].
    (* Case-split on Δ_d(n). *)
    destruct (Z_le_dec 0 (delta_d n st_entry (d_id d))) as [Hge0|Hneg].
    + (* Δ_d(n) ≥ 0 : Δ_d(n+1) = Δ_d(n) - floor_jump ≥ 0 - 1 = -1. *)
      lia.
    + (* Δ_d(n) < 0 : combined with Hge (≥ -1), Δ_d(n) = -1, so d is case-T. *)
      assert (HΔd_eq : delta_d n st_entry (d_id d) = -1) by lia.
      assert (HT_d : case_T n st_entry (d_id d))
        by (unfold case_T; exact HΔd_eq).
      (* Case-split on cross. *)
      destruct (Z_lt_le_dec (r_residue n st_entry (d_id d)
                              + lookup_stake st_entry (d_id d))
                            (total_stake st_entry)) as [Hno_cross|Hcross].
      * (* No cross : floor_jump = 0, Δ_d(n+1) = -1. *)
        pose proof Hwf as Hwf'.
        destruct Hwf' as [_ [_ Hpos]].
        apply (floor_jump_zero_iff n st_entry (d_id d) Hpos
                (lookup_stake_in_range st_entry d Hwf Hd)) in Hno_cross.
        lia.
      * (* Cross : derive contradiction via count_T ≥ 2 at D ≤ 3. *)
        exfalso.
        assert (Hcross_ge : r_residue n st_entry (d_id d)
                             + lookup_stake st_entry (d_id d)
                             >= total_stake st_entry) by lia.
        (* Phase 3.C engine: winner has Δ_w ≤ -1. *)
        destruct (winner_delta_le_minus_one_when_case_T_loser_cross
                    n st_entry w st_next d Hwf Hd Hclean HT_d Hcross_ge Hne Htick)
          as [d_w [Hd_w_in [Hd_w_id HΔ_w_le]]].
        (* Under IH (Hge), Δ_w(d_id d_w) ≥ -1.  So Δ_w = -1 exactly. *)
        pose proof (Hge d_w Hd_w_in) as Hge_w.
        rewrite Hd_w_id in Hge_w.
        assert (HΔ_w_eq : delta_d n st_entry w = -1) by lia.
        assert (HT_w : case_T n st_entry w)
          by (unfold case_T; exact HΔ_w_eq).
        (* d ≠ d_w in d_id : d_id d ≠ w = d_id d_w. *)
        assert (Hd_ne_dw : d_id d <> d_id d_w) by (rewrite Hd_w_id; exact Hne).
        (* count_T ≥ 2 from two distinct case-T (d and d_w). *)
        pose proof (count_T_ge_2_when_two_case_T n st_entry d d_w Hwf Hd Hd_w_in
                                                  Hd_ne_dw HT_d) as Hge2.
        rewrite Hd_w_id in Hge2.
        specialize (Hge2 HT_w).
        (* count_T_bound : 2 * count_T ≤ D ≤ 3. *)
        pose proof (count_T_bound n st_entry Hwf Hclean) as Hbnd.
        lia.
Qed.

(* === § 4.B — induction closure ========================================= *)

(** Base case: at n = 0, every delegate has Δ_d = 0 ≥ -1. *)
Lemma delta_d_ge_minus_one_at_clean :
  forall st_entry,
    delta_d_ge_minus_one_at 0 st_entry.
Proof.
  intros st_entry d _. rewrite delta_d_clean_genesis. lia.
Qed.

(** Main result: at D ≤ 3, [delta_d_ge_minus_one_at] holds at every
    step [n] reachable from clean genesis.  AXIOMFREE. *)
Theorem delta_d_ge_minus_one_at_reachable_D3 :
  forall n st_entry,
    wf_state st_entry ->
    Z.of_nat (length st_entry) <= 3 ->
    (forall d', In d' st_entry -> d_credit d' = 0) ->
    delta_d_ge_minus_one_at n st_entry.
Proof.
  intros n st_entry Hwf Hlen Hclean.
  induction n as [|k IH].
  - apply delta_d_ge_minus_one_at_clean.
  - apply (delta_d_ge_minus_one_succ_at_D3 k st_entry Hwf Hlen Hclean IH).
Qed.

(* === § 4.C — credit upper-bound corollary (weakened, transient-tolerant) *)

(** Under [delta_d_ge_minus_one_at] (axiomfree at D ≤ 3), every
    delegate's credit at any reachable [state_at_step] is in
    [- total_stake, 2 · total_stake) — equivalent to the "transient
    overflow tolerance" form: bracket-breaking case-T at [c = r + S0]
    permitted but no worse.

    The strict [|c_d| < S0] of the original [credit_bound] additionally
    requires ruling out case-T entirely (i.e., Δ_d ≥ 0), which is NOT
    closed by Phase 4 and lives in a separate research-grade direction
    not pursued here. *)
Lemma credit_upper_bound_transient_at_D3 :
  forall n st_entry,
    wf_state st_entry ->
    Z.of_nat (length st_entry) <= 3 ->
    (forall d', In d' st_entry -> d_credit d' = 0) ->
    forall d, In d st_entry ->
    lookup_credit (state_at_step order n st_entry) (d_id d)
    < 2 * total_stake st_entry.
Proof.
  intros n st_entry Hwf Hlen Hclean d Hd.
  rewrite (lookup_credit_via_delta n st_entry d Hwf Hd Hclean).
  pose proof (delta_d_ge_minus_one_at_reachable_D3 n st_entry Hwf Hlen Hclean
                d Hd) as HΔ_ge.
  pose proof Hwf as Hwf'. destruct Hwf' as [_ [_ Hpos]].
  pose proof (r_residue_bound n st_entry (d_id d) Hpos) as Hr.
  nia.
Qed.

(* =========================================================================
   PHASE 5 — conditional closure of [delta_d_ge_minus_one_at] for general D
              under the [at_most_one_case_T_globally] research-grade
              predicate.

   At D ≤ 3 the predicate is automatic (Phase 5.2, axiomfree corollary of
   [count_T_bound]).  At D ≥ 4 the predicate is research-grade and must be
   supplied by the caller; it is the SOLE research-grade content surfaced
   by the DeltaInv chain.

   The predicate is expressed as a regular [Prop] precondition rather than
   a Section [Hypothesis] to keep the discharge transparent (callers see
   the conjecture explicitly in the type signature; no implicit Section
   discharge per [[feedback-print-assumptions-section-pitfall]]).

   Hypothesis-surface comparison vs F-02 narrow:
     - F-02 narrow : 7 wire-up preconditions + 3-witness quantification.
     - This predicate : clean_genesis + wf_state + 2-witness quantification.
   Strictly cleaner — the bracket-integrality content is the same but
   the surface contains no SWRR-step-specific wire-up. *)

(* === § 5.1 — definition =============================================== *)

(** The research-grade conjecture: at every reachable state from clean
    genesis, at most one delegate is case-T (equivalently, any two
    case-T witnesses have the same [d_id]). *)
Definition at_most_one_case_T_globally (st_entry : state) : Prop :=
  forall n d1 d2,
    In d1 st_entry ->
    In d2 st_entry ->
    case_T n st_entry (d_id d1) ->
    case_T n st_entry (d_id d2) ->
    d_id d1 = d_id d2.

(* === § 5.2 — implied at D ≤ 3 (axiomfree corollary) =================== *)

Lemma at_most_one_case_T_globally_at_D3 :
  forall st_entry,
    wf_state st_entry ->
    Z.of_nat (length st_entry) <= 3 ->
    (forall d', In d' st_entry -> d_credit d' = 0) ->
    at_most_one_case_T_globally st_entry.
Proof.
  intros st_entry Hwf Hlen Hclean.
  unfold at_most_one_case_T_globally.
  intros n d1 d2 Hd1 Hd2 HT1 HT2.
  destruct (Nat.eq_dec (d_id d1) (d_id d2)) as [Heq|Hne]; [exact Heq|].
  exfalso.
  pose proof (count_T_ge_2_when_two_case_T n st_entry d1 d2 Hwf Hd1 Hd2 Hne
                                            HT1 HT2) as Hge2.
  pose proof (count_T_bound n st_entry Hwf Hclean) as Hbnd. lia.
Qed.

(* === § 5.3 — per-step preservation under the predicate ================ *)

Lemma delta_d_ge_minus_one_succ_under_at_most_one :
  forall n st_entry,
    wf_state st_entry ->
    (forall d', In d' st_entry -> d_credit d' = 0) ->
    at_most_one_case_T_globally st_entry ->
    delta_d_ge_minus_one_at n st_entry ->
    delta_d_ge_minus_one_at (S n) st_entry.
Proof.
  intros n st_entry Hwf Hclean Hpred Hge.
  unfold delta_d_ge_minus_one_at.
  intros d Hd.
  assert (Hwf_n : wf_state (state_at_step order n st_entry))
    by (apply state_at_step_preserves_wf; auto).
  destruct (tick_some_on_wf order (state_at_step order n st_entry) Hwf_n)
    as [w [st_next Htick]].
  rewrite (delta_d_succ_recurrence n st_entry w st_next (d_id d) Hwf Htick).
  pose proof (floor_jump_bound n st_entry (d_id d)
                ltac:(destruct Hwf as [_ [_ ?]]; auto)
                (lookup_stake_in_range st_entry d Hwf Hd)) as Hfj.
  pose proof (Hge d Hd) as HΔd.
  destruct (Nat.eq_dec (d_id d) w) as [Heq|Hne].
  - subst w.
    destruct (Nat.eq_dec (d_id d) (d_id d)) as [_|H]; [|contradiction]. lia.
  - destruct (Nat.eq_dec (d_id d) w) as [Heq|_]; [contradiction|].
    destruct (Z_le_dec 0 (delta_d n st_entry (d_id d))) as [Hge0|Hneg]; [lia|].
    assert (HΔd_eq : delta_d n st_entry (d_id d) = -1) by lia.
    assert (HT_d : case_T n st_entry (d_id d))
      by (unfold case_T; exact HΔd_eq).
    destruct (Z_lt_le_dec (r_residue n st_entry (d_id d)
                            + lookup_stake st_entry (d_id d))
                          (total_stake st_entry)) as [Hno_cross|Hcross].
    + pose proof Hwf as Hwf'. destruct Hwf' as [_ [_ Hpos]].
      apply (floor_jump_zero_iff n st_entry (d_id d) Hpos
              (lookup_stake_in_range st_entry d Hwf Hd)) in Hno_cross. lia.
    + exfalso.
      assert (Hcross_ge : r_residue n st_entry (d_id d)
                           + lookup_stake st_entry (d_id d)
                           >= total_stake st_entry) by lia.
      (* Phase 3.C engine: winner has Δ_w ≤ -1. *)
      destruct (winner_delta_le_minus_one_when_case_T_loser_cross
                  n st_entry w st_next d Hwf Hd Hclean HT_d Hcross_ge Hne Htick)
        as [d_w [Hd_w_in [Hd_w_id HΔ_w_le]]].
      (* Under IH, Δ_w ≥ -1, so Δ_w = -1, so d_w is case-T. *)
      pose proof (Hge d_w Hd_w_in) as Hge_w.
      rewrite Hd_w_id in Hge_w.
      assert (HΔ_w_eq : delta_d n st_entry w = -1) by lia.
      assert (HT_w_at_w : case_T n st_entry w)
        by (unfold case_T; exact HΔ_w_eq).
      assert (HT_w_at_dw : case_T n st_entry (d_id d_w))
        by (rewrite Hd_w_id; exact HT_w_at_w).
      (* Predicate: case-T d and case-T d_w have same d_id. *)
      pose proof (Hpred n d d_w Hd Hd_w_in HT_d HT_w_at_dw) as Hid_eq.
      apply Hne. rewrite Hid_eq. exact Hd_w_id.
Qed.

(* === § 5.4 — reachable theorem + credit corollary under the predicate == *)

Theorem delta_d_ge_minus_one_at_reachable_under_at_most_one :
  forall n st_entry,
    wf_state st_entry ->
    (forall d', In d' st_entry -> d_credit d' = 0) ->
    at_most_one_case_T_globally st_entry ->
    delta_d_ge_minus_one_at n st_entry.
Proof.
  intros n st_entry Hwf Hclean Hpred.
  induction n as [|k IH].
  - apply delta_d_ge_minus_one_at_clean.
  - apply (delta_d_ge_minus_one_succ_under_at_most_one k st_entry
             Hwf Hclean Hpred IH).
Qed.

Theorem credit_upper_bound_transient_under_at_most_one :
  forall n st_entry,
    wf_state st_entry ->
    (forall d', In d' st_entry -> d_credit d' = 0) ->
    at_most_one_case_T_globally st_entry ->
    forall d, In d st_entry ->
    lookup_credit (state_at_step order n st_entry) (d_id d)
    < 2 * total_stake st_entry.
Proof.
  intros n st_entry Hwf Hclean Hpred d Hd.
  rewrite (lookup_credit_via_delta n st_entry d Hwf Hd Hclean).
  pose proof (delta_d_ge_minus_one_at_reachable_under_at_most_one n st_entry
                Hwf Hclean Hpred d Hd) as HΔ_ge.
  pose proof Hwf as Hwf'. destruct Hwf' as [_ [_ Hpos]].
  pose proof (r_residue_bound n st_entry (d_id d) Hpos) as Hr.
  nia.
Qed.

(** Compatibility corollary: Phase 4.B is a special case of Phase 5.4
    via [at_most_one_case_T_globally_at_D3]. *)
Corollary delta_d_ge_minus_one_at_reachable_D3_via_pred :
  forall n st_entry,
    wf_state st_entry ->
    Z.of_nat (length st_entry) <= 3 ->
    (forall d', In d' st_entry -> d_credit d' = 0) ->
    delta_d_ge_minus_one_at n st_entry.
Proof.
  intros n st_entry Hwf Hlen Hclean.
  apply (delta_d_ge_minus_one_at_reachable_under_at_most_one n st_entry
           Hwf Hclean
           (at_most_one_case_T_globally_at_D3 st_entry Hwf Hlen Hclean)).
Qed.

(* =========================================================================
   PHASE 6 — preparatory bridge from DeltaInv to SwrrSpec.v's [c_bracket]
              and [bracket_inv].

   No changes to SwrrSpec.v in this phase.  We define the DeltaInv-shape
   bracket predicate [bracket_inv_delta_at] and prove the unconditional
   bridge lemmas connecting it to SwrrSpec.v's [c_bracket] form.

   The closure of [bracket_inv_delta_at] itself is research-grade (it
   requires Δ ≥ 0 + the [Δ = 1 ⟹ r > 0] forcing, neither of which is
   provided by the current DeltaInv chain; both ride on additional
   reachability content beyond [Δ ≥ -1] of Phase 4/5).  Phase 6
   therefore lands the bridge ONLY, leaving the closure as a future
   Phase 7 target.

   With the bridge in place, any future axiomfree (or Hypothesis-keyed)
   closure of [bracket_inv_delta_at] composes immediately with Phase 6
   to give SwrrSpec.v's existing [credit_bound_inv]-shape output —
   without modifying [SwrrSpec.v]. *)

(* === § 6.1 — bracket_inv_delta_at definition ========================== *)

(** Bracket invariant in DeltaInv terms: at step [n], every delegate has
    [Δ_d ∈ {0, 1}], with the boundary case [Δ_d = 1] requiring
    [r_residue > 0] (which excludes the [c_d = -S0] boundary point). *)
Definition bracket_inv_delta_at (n : nat) (st_entry : state) : Prop :=
  forall d, In d st_entry ->
    (delta_d n st_entry (d_id d) = 0
     \/ (delta_d n st_entry (d_id d) = 1
         /\ r_residue n st_entry (d_id d) > 0)).

(* === § 6.2 — r_residue ↔ (n · d_stake) mod S0 bridge =================== *)

(** For [d ∈ st_entry] under [wf_state], the DeltaInv [r_residue] equals
    SwrrSpec.v's [(n · d_stake d) mod total_stake st_entry] form. *)
Lemma r_residue_eq_mod_d_stake :
  forall n st_entry d,
    wf_state st_entry ->
    In d st_entry ->
    r_residue n st_entry (d_id d)
    = (Z.of_nat n * d_stake d) mod total_stake st_entry.
Proof.
  intros n st_entry d Hwf Hd. unfold r_residue.
  rewrite (lookup_stake_eq st_entry (d_id d) d Hwf Hd eq_refl). reflexivity.
Qed.

(* === § 6.3 — bracket_inv_delta_at → c_bracket (per-delegate) ========== *)

(** Pointwise bridge: under [bracket_inv_delta_at] + clean genesis,
    the credit at [state_at_step n st_entry] satisfies SwrrSpec.v's
    [c_bracket] form. *)
Lemma bracket_inv_delta_at_implies_c_bracket :
  forall n st_entry d,
    wf_state st_entry ->
    In d st_entry ->
    (forall d', In d' st_entry -> d_credit d' = 0) ->
    bracket_inv_delta_at n st_entry ->
    c_bracket n (d_stake d) (total_stake st_entry)
      (lookup_credit (state_at_step order n st_entry) (d_id d)).
Proof.
  intros n st_entry d Hwf Hd Hclean Hbr.
  unfold c_bracket.
  pose proof (lookup_credit_via_delta n st_entry d Hwf Hd Hclean) as Hlc.
  pose proof (r_residue_eq_mod_d_stake n st_entry d Hwf Hd) as Hr_eq.
  rewrite Hlc. rewrite Hr_eq.
  destruct (Hbr d Hd) as [HΔ0 | [HΔ1 Hr_pos]].
  - (* Δ = 0 : c = r, the case-A branch. *)
    left. rewrite HΔ0. lia.
  - (* Δ = 1 ∧ r > 0 : c = r - S0, the case-B branch. *)
    right. rewrite HΔ1. rewrite Hr_eq in Hr_pos.
    split; [exact Hr_pos|]. lia.
Qed.

(* === § 6.4 — lift to state-level bracket on state_at_step ============== *)

(** State-level lift: under [bracket_inv_delta_at] + clean genesis, the
    [state_at_step n st_entry] satisfies SwrrSpec.v's [bracket_inv]
    form (with [st_entry] in the role of [st_clean]). *)
Lemma bracket_inv_delta_at_implies_bracket_inv :
  forall n st_entry,
    wf_state st_entry ->
    (forall d', In d' st_entry -> d_credit d' = 0) ->
    bracket_inv_delta_at n st_entry ->
    bracket_inv n st_entry (state_at_step order n st_entry).
Proof.
  intros n st_entry Hwf Hclean Hbr.
  unfold bracket_inv.
  intros d_step Hd_step.
  pose proof (state_at_step_preserves_wf order n st_entry Hwf) as Hwf_n.
  pose proof (state_at_step_preserves_d_ids order n st_entry Hwf) as Hids.
  (* Bridge d_step ∈ state_at_step to d_orig ∈ st_entry via id preservation. *)
  assert (Hd_step_id_in : In (d_id d_step) (map d_id st_entry)).
  { rewrite <- Hids. apply in_map_iff.
    exists d_step; split; [reflexivity|exact Hd_step]. }
  apply in_map_iff in Hd_step_id_in.
  destruct Hd_step_id_in as [d_orig [Hd_orig_id Hd_orig_in]].
  (* Derive c_bracket at d_orig. *)
  pose proof (bracket_inv_delta_at_implies_c_bracket n st_entry d_orig
                Hwf Hd_orig_in Hclean Hbr) as Hcb.
  (* Transfer to d_step: d_stake and d_credit bridge via lookup_*_eq +
     state_at_step stake preservation + d_id d_orig = d_id d_step. *)
  assert (Hsk : d_stake d_orig = d_stake d_step).
  { pose proof (lookup_stake_eq st_entry (d_id d_orig) d_orig Hwf Hd_orig_in
                                 eq_refl) as H1.
    pose proof (lookup_stake_eq (state_at_step order n st_entry)
                                 (d_id d_step) d_step Hwf_n Hd_step eq_refl)
      as H2.
    rewrite (lookup_stake_state_at_step order n st_entry (d_id d_step) Hwf)
      in H2.
    rewrite <- Hd_orig_id in H2. rewrite H1 in H2. exact H2. }
  assert (Hcr : lookup_credit (state_at_step order n st_entry) (d_id d_orig)
              = d_credit d_step).
  { rewrite Hd_orig_id.
    apply (lookup_credit_eq (state_at_step order n st_entry)
            (d_id d_step) d_step Hwf_n Hd_step eq_refl). }
  rewrite <- Hsk. rewrite <- Hcr. exact Hcb.
Qed.

(* =========================================================================
   PHASE 7 — conditional [credit_bound_inv] via the DeltaInv chain

   Per user choice "conditional bracket_inv_delta_at_globally prédicat
   à D arbitraire": introduce the research-grade predicate covering all
   reachable steps, and compose it through Phase 6 to deliver
   SwrrSpec.v's [bracket_inv] AND [credit_bound_inv] at every reachable
   [state_at_step], at arbitrary D.

   This is the FINAL API surface of the DeltaInv chain: callers supply
   the predicate (research-grade conjecture, strictly cleaner than
   F-02 narrow per Phase 5/6 commentary) and receive [credit_bound_inv]
   on every reachable state, ready for SwrrSpec.v consumption.

   No axiomfree closure attempted in this phase; the predicate IS the
   research-grade content.  Future axiomfree closures (e.g. at D ≤ 2
   exhaustively, or at D ≤ 3 under [no_zero_stakes]) would supply the
   predicate's proof and compose cleanly with Phase 7. *)

(* === § 7.1 — bracket_inv_delta_globally definition ====================== *)

(** The research-grade conjecture: [bracket_inv_delta_at] holds at every
    step from clean genesis.  Equivalent in content to "every reachable
    state satisfies the bracket form [Δ ∈ {0, 1} ∧ (Δ=1 ⟹ r > 0)]". *)
Definition bracket_inv_delta_globally (st_entry : state) : Prop :=
  forall n, bracket_inv_delta_at n st_entry.

(* === § 7.2 — SwrrSpec.v's bracket_inv under predicate ==================== *)

Theorem bracket_inv_at_state_at_step_under_pred :
  forall n st_entry,
    wf_state st_entry ->
    (forall d', In d' st_entry -> d_credit d' = 0) ->
    bracket_inv_delta_globally st_entry ->
    bracket_inv n st_entry (state_at_step order n st_entry).
Proof.
  intros n st_entry Hwf Hclean Hpred.
  apply (bracket_inv_delta_at_implies_bracket_inv n st_entry Hwf Hclean).
  apply Hpred.
Qed.

(* === § 7.3 — SwrrSpec.v's credit_bound_inv under predicate ================ *)

(** Final result: SwrrSpec.v's [credit_bound_inv] holds at every
    reachable state under the predicate.  Composes Phase 7.2 with
    SwrrSpec.v's [bracket_inv_implies_credit_bound] + the
    [state_at_step_preserves_total_stake] lemma. *)
Theorem credit_bound_inv_at_state_at_step_under_pred :
  forall n st_entry,
    wf_state st_entry ->
    (forall d', In d' st_entry -> d_credit d' = 0) ->
    bracket_inv_delta_globally st_entry ->
    credit_bound_inv (state_at_step order n st_entry).
Proof.
  intros n st_entry Hwf Hclean Hpred.
  apply (bracket_inv_implies_credit_bound n st_entry
                                            (state_at_step order n st_entry)
                                            Hwf).
  - apply (state_at_step_preserves_total_stake order n st_entry Hwf).
  - apply (bracket_inv_at_state_at_step_under_pred n st_entry Hwf Hclean Hpred).
Qed.

(* =========================================================================
   PHASE 8 — axiomfree D ≤ 3 closure of [Δ ≥ 0] under [no_zero_stakes]

   Closes the lower-bound side of the bracket invariant at D ≤ 3 under
   the additional precondition [no_zero_stakes_at].  Combined with
   Phase 2.5 ([Δ ≤ 1]), gives [Δ ∈ {0, 1}] at D ≤ 3 reachable from clean
   genesis under no_zero_stakes axiomfree.

   This is the SYMMETRIC complement to Phase 4 ([Δ ≥ -1] at D ≤ 3
   axiomfree).  The third piece of [bracket_inv_delta_at] —
   [Δ = 1 ⟹ r > 0] — has algebraic counterexamples at D ≥ 3 and is
   NOT closed by Phase 8. *)

(* === § 8.1 — definitions ============================================== *)

Definition no_zero_stakes_at (st_entry : state) : Prop :=
  forall d, In d st_entry -> d_stake d > 0.

Definition delta_d_ge_0_at (n : nat) (st_entry : state) : Prop :=
  forall d, In d st_entry -> delta_d n st_entry (d_id d) >= 0.

(* === § 8.2 — sum_over indicator ≥ 2 (generalizes Phase 4.A.1) ========= *)

Lemma sum_over_indicator_ge_2 :
  forall (st : state) (f : delegate -> bool) d1 d2,
    NoDup (map d_id st) ->
    In d1 st ->
    In d2 st ->
    d_id d1 <> d_id d2 ->
    f (d_id d1) = true ->
    f (d_id d2) = true ->
    sum_over st (fun i => if f i then 1 else 0) >= 2.
Proof.
  intros st f d1 d2 Hnd Hd1 Hd2 Hid_ne Hf1 Hf2.
  destruct (in_split d1 st Hd1) as [l1 [l2 Heq_st]].
  assert (Hsum_eq :
    sum_over st (fun i => if f i then 1 else 0)
    = sum_over l1 (fun i => if f i then 1 else 0)
    + (if f (d_id d1) then 1 else 0)
    + sum_over l2 (fun i => if f i then 1 else 0)).
  { rewrite Heq_st at 1. rewrite sum_over_app, sum_over_cons. lia. }
  rewrite Hsum_eq, Hf1.
  rewrite Heq_st in Hd2.
  apply in_app_or in Hd2.
  destruct Hd2 as [Hd2_l1 | [Heq | Hd2_l2]].
  - pose proof (sum_over_indicator_ge_1 l1 f d2 Hd2_l1 Hf2) as Hl1.
    pose proof (sum_over_indicator_nonneg l2 f) as Hl2. lia.
  - exfalso. apply Hid_ne. rewrite Heq. reflexivity.
  - pose proof (sum_over_indicator_nonneg l1 f) as Hl1.
    pose proof (sum_over_indicator_ge_1 l2 f d2 Hd2_l2 Hf2) as Hl2. lia.
Qed.

(* === § 8.3 — generic c_post formula =================================== *)

Lemma lookup_credit_post_via_delta :
  forall n st_entry d,
    wf_state st_entry ->
    In d st_entry ->
    (forall d', In d' st_entry -> d_credit d' = 0) ->
    lookup_credit (credit_increment (state_at_step order n st_entry)) (d_id d)
    = r_residue n st_entry (d_id d)
    - delta_d n st_entry (d_id d) * total_stake st_entry
    + d_stake d.
Proof.
  intros n st_entry d Hwf Hd Hclean.
  rewrite (lookup_credit_credit_increment
             (state_at_step order n st_entry) (d_id d)).
  rewrite (lookup_credit_via_delta n st_entry d Hwf Hd Hclean).
  rewrite (lookup_stake_state_at_step order n st_entry (d_id d) Hwf).
  rewrite (lookup_stake_eq st_entry (d_id d) d Hwf Hd eq_refl). reflexivity.
Qed.

(* === § 8.4 — winner forced to Δ=0 + cross when non-winner Δ=0+cross == *)

Lemma winner_delta_eq_0_when_non_winner_delta_0_cross :
  forall n st_entry w st_next d,
    wf_state st_entry ->
    In d st_entry ->
    (forall d', In d' st_entry -> d_credit d' = 0) ->
    delta_d_ge_0_at n st_entry ->
    delta_d n st_entry (d_id d) = 0 ->
    r_residue n st_entry (d_id d) + lookup_stake st_entry (d_id d)
    >= total_stake st_entry ->
    d_id d <> w ->
    tick order (state_at_step order n st_entry) = Some (w, st_next) ->
    exists d_w,
      In d_w st_entry
      /\ d_id d_w = w
      /\ delta_d n st_entry w = 0
      /\ r_residue n st_entry w + lookup_stake st_entry w
         >= total_stake st_entry.
Proof.
  intros n st_entry w st_next d Hwf Hd Hclean Hge HΔ0 Hcross Hne Htick.
  pose proof (state_at_step_preserves_wf order n st_entry Hwf) as Hwf_n.
  pose proof (state_at_step_preserves_d_ids order n st_entry Hwf) as Hids.
  pose proof Hwf as Hwf'. destruct Hwf' as [Hstk_all [Hnd_all Hpos]].
  rewrite Forall_forall in Hstk_all.
  assert (Hd_post : lookup_credit (credit_increment (state_at_step order n st_entry)) (d_id d) >= total_stake st_entry).
  { rewrite (lookup_credit_post_via_delta n st_entry d Hwf Hd Hclean).
    rewrite HΔ0.
    rewrite (lookup_stake_eq st_entry (d_id d) d Hwf Hd eq_refl) in Hcross.
    lia. }
  unfold tick in Htick.
  destruct (pick_winner order (credit_increment (state_at_step order n st_entry)))
    as [winner|] eqn:Hpw; [|discriminate].
  injection Htick as <- <-.
  assert (Hd_in_step : In (d_id d) (map d_id (state_at_step order n st_entry))).
  { rewrite Hids. apply in_map_iff. exists d; split; [reflexivity|exact Hd]. }
  apply in_map_iff in Hd_in_step.
  destruct Hd_in_step as [d_step [Hd_step_id Hd_step_in]].
  remember (mkDelegateState (d_id d_step) (d_stake d_step)
                              (d_credit d_step + d_stake d_step))
    as d_ci eqn:Hd_ci_def.
  assert (Hd_ci_in : In d_ci (credit_increment (state_at_step order n st_entry))).
  { rewrite Hd_ci_def.
    unfold credit_increment.
    apply in_map_iff. exists d_step; split; [reflexivity|exact Hd_step_in]. }
  destruct (pick_winner_max order
              (credit_increment (state_at_step order n st_entry)) winner Hpw
              d_ci Hd_ci_in)
    as [d_w_ci [Hd_w_ci_in [Hd_w_ci_id Hle]]].
  unfold credit_increment in Hd_w_ci_in.
  apply in_map_iff in Hd_w_ci_in.
  destruct Hd_w_ci_in as [d_w_orig [Hd_eq Hd_w_orig_in]].
  rewrite <- Hd_eq in Hd_w_ci_id, Hle. cbn in Hd_w_ci_id, Hle.
  assert (Hd_w_orig_id_in : In (d_id d_w_orig) (map d_id st_entry)).
  { rewrite <- Hids. apply in_map_iff. exists d_w_orig; split; [reflexivity|auto]. }
  apply in_map_iff in Hd_w_orig_id_in.
  destruct Hd_w_orig_id_in as [d_w [Hd_w_id_eq Hd_w_in]].
  exists d_w. split; [exact Hd_w_in|]. split; [rewrite <- Hd_w_ci_id; exact Hd_w_id_eq|].
  assert (Hd_step_credit_eq : d_credit d_step =
                              r_residue n st_entry (d_id d_step)
                              - delta_d n st_entry (d_id d_step) * total_stake st_entry).
  { pose proof (lookup_credit_eq (state_at_step order n st_entry)
                                  (d_id d_step) d_step Hwf_n Hd_step_in eq_refl)
      as H1.
    rewrite <- H1. rewrite Hd_step_id.
    apply (lookup_credit_via_delta n st_entry d Hwf Hd Hclean). }
  assert (Hd_step_stake : d_stake d_step = d_stake d).
  { pose proof (lookup_stake_eq (state_at_step order n st_entry) (d_id d_step)
                                 d_step Hwf_n Hd_step_in eq_refl) as H1.
    rewrite Hd_step_id in H1.
    rewrite (lookup_stake_state_at_step order n st_entry (d_id d) Hwf) in H1.
    rewrite (lookup_stake_eq st_entry (d_id d) d Hwf Hd eq_refl) in H1.
    symmetry. exact H1. }
  rewrite Hd_ci_def in Hle. cbn [d_credit] in Hle.
  rewrite Hd_step_credit_eq in Hle.
  rewrite Hd_step_id in Hle.
  rewrite HΔ0 in Hle.
  rewrite Hd_step_stake in Hle. cbn in Hle.
  rewrite (lookup_stake_eq st_entry (d_id d) d Hwf Hd eq_refl) in Hcross.
  assert (Hwo_post_ge_S0 : d_credit d_w_orig + d_stake d_w_orig
                          >= total_stake st_entry) by lia.
  (* Express everything in terms of [d_id d_w] (then convert to [winner] for
     the conclusion at the end via Hd_w_id_eq + Hd_w_ci_id). *)
  assert (Hwinner_eq : winner = d_id d_w).
  { rewrite <- Hd_w_ci_id. symmetry; exact Hd_w_id_eq. }
  rewrite Hwinner_eq.
  (* d_credit d_w_orig = lookup_credit (state_at_step) (d_id d_w_orig). *)
  pose proof (lookup_credit_eq (state_at_step order n st_entry) (d_id d_w_orig)
                                d_w_orig Hwf_n Hd_w_orig_in eq_refl) as Hlc_eq.
  rewrite <- Hd_w_id_eq in Hlc_eq.
  rewrite (lookup_credit_via_delta n st_entry d_w Hwf Hd_w_in Hclean) in Hlc_eq.
  (* d_stake d_w_orig = d_stake d_w. *)
  assert (Hsw : d_stake d_w_orig = d_stake d_w).
  { pose proof (lookup_stake_eq (state_at_step order n st_entry) (d_id d_w_orig)
                                 d_w_orig Hwf_n Hd_w_orig_in eq_refl) as H1.
    rewrite <- Hd_w_id_eq in H1.
    rewrite (lookup_stake_state_at_step order n st_entry (d_id d_w) Hwf) in H1.
    rewrite (lookup_stake_eq st_entry (d_id d_w) d_w Hwf Hd_w_in eq_refl) in H1.
    symmetry. exact H1. }
  rewrite <- Hlc_eq in Hwo_post_ge_S0.
  rewrite Hsw in Hwo_post_ge_S0.
  rewrite (lookup_stake_eq st_entry (d_id d_w) d_w Hwf Hd_w_in eq_refl).
  pose proof (Hge d_w Hd_w_in) as HΔ_w_ge.
  pose proof (delta_d_upper_bound n st_entry Hwf Hclean d_w Hd_w_in) as HΔ_w_le.
  pose proof (r_residue_bound n st_entry (d_id d_w) Hpos) as Hr_w.
  pose proof (Hstk_all d_w Hd_w_in) as Hs_w_pos.
  pose proof (d_stake_le_total st_entry d_w Hwf Hd_w_in) as Hs_w_le.
  assert (HΔ_w_eq_0 : delta_d n st_entry (d_id d_w) = 0) by nia.
  split; [exact HΔ_w_eq_0|].
  rewrite HΔ_w_eq_0 in Hwo_post_ge_S0. lia.
Qed.

(* === § 8.5 — sum_credits bridge to sum_over ========================== *)

Lemma sum_credits_eq_sum_over_lookup :
  forall l,
    wf_state l ->
    sum_credits l = sum_over l (lookup_credit l).
Proof.
  intros l Hwf. unfold sum_credits, sum_over.
  apply fold_left_add_ext. intros d Hd.
  symmetry. apply (lookup_credit_eq l (d_id d) d Hwf Hd eq_refl).
Qed.

Lemma sum_over_via_map_d_id :
  forall (X : state) (f : delegate -> Z),
    sum_over X f = fold_left (fun acc i => acc + f i) (map d_id X) 0.
Proof.
  intros X f. unfold sum_over.
  generalize 0%Z. induction X as [|d rest IH]; intros z; cbn; [reflexivity|].
  apply IH.
Qed.

Lemma sum_over_d_ids_eq :
  forall X Y f,
    map d_id X = map d_id Y ->
    sum_over X f = sum_over Y f.
Proof.
  intros X Y f Heq. rewrite !sum_over_via_map_d_id. rewrite Heq. reflexivity.
Qed.

(** [credit_increment] preserves [wf_state]: stakes/ids/total all unchanged. *)
Lemma credit_increment_preserves_wf : forall st,
  wf_state st -> wf_state (credit_increment st).
Proof.
  intros st [Hstk [Hnd Hpos]]. split; [|split].
  - unfold credit_increment. apply Forall_map.
    apply Forall_impl with (P := fun d => 0 <= d_stake d); [|exact Hstk].
    intros d Hd_s. cbn. exact Hd_s.
  - rewrite credit_increment_d_ids. exact Hnd.
  - rewrite credit_increment_total_stake. exact Hpos.
Qed.

Lemma sum_credits_post_via_sum_over :
  forall n st_entry,
    wf_state st_entry ->
    sum_credits (credit_increment (state_at_step order n st_entry))
    = sum_over st_entry
        (lookup_credit (credit_increment (state_at_step order n st_entry))).
Proof.
  intros n st_entry Hwf.
  pose proof (state_at_step_preserves_wf order n st_entry Hwf) as Hwf_n.
  pose proof (credit_increment_preserves_wf
                (state_at_step order n st_entry) Hwf_n) as Hwf_ci.
  rewrite (sum_credits_eq_sum_over_lookup _ Hwf_ci).
  apply sum_over_d_ids_eq.
  rewrite (credit_increment_d_ids (state_at_step order n st_entry)).
  apply (state_at_step_preserves_d_ids order n st_entry Hwf).
Qed.

(* === § 8.6 — per-step preservation of [delta_d_ge_0_at] at D ≤ 3 ====== *)

(** Per-step preservation, symmetric to Phase 4.A.2.  Closes the bad
    case [Δ_d(n) = 0, d ≠ w, cross at d] via the sum_credits-based
    contradiction at D ≤ 3 under [no_zero_stakes_at]: §8.4 yields a
    second delegate [d_w] also at [Δ = 0 + cross], and the pointwise
    lower bound [lb(i) = (1 - S0) + (2 S0 - 1) · ind_{d, d_w}(i)]
    combined with [Σ c_post = S0] (§8.5 bridge) forces a contradiction
    at [length st_entry ∈ {2, 3}]. *)
Lemma delta_d_ge_0_succ_at_D3 :
  forall n st_entry,
    wf_state st_entry ->
    Z.of_nat (length st_entry) <= 3 ->
    no_zero_stakes_at st_entry ->
    (forall d', In d' st_entry -> d_credit d' = 0) ->
    delta_d_ge_0_at n st_entry ->
    delta_d_ge_0_at (S n) st_entry.
Proof.
  intros n st_entry Hwf Hlen Hnzs Hclean Hge.
  unfold delta_d_ge_0_at. intros d Hd.
  pose proof Hwf as Hwf'. destruct Hwf' as [Hstk_all [Hnd_all Hpos]].
  rewrite Forall_forall in Hstk_all.
  assert (Hwf_n : wf_state (state_at_step order n st_entry))
    by (apply state_at_step_preserves_wf; auto).
  destruct (tick_some_on_wf order (state_at_step order n st_entry) Hwf_n)
    as [w [st_next Htick]].
  rewrite (delta_d_succ_recurrence n st_entry w st_next (d_id d) Hwf Htick).
  pose proof (floor_jump_bound n st_entry (d_id d) Hpos
                (lookup_stake_in_range st_entry d Hwf Hd)) as Hfj.
  pose proof (Hge d Hd) as HΔd.
  destruct (Nat.eq_dec (d_id d) w) as [Heq|Hne].
  - (* Winner: Δ_d(n) + 1 - floor_jump ≥ 0 since Δ_d(n) ≥ 0 (IH). *)
    subst w.
    destruct (Nat.eq_dec (d_id d) (d_id d)) as [_|Hnoteq]; [|contradiction].
    lia.
  - (* Non-winner: Δ_d(n) - floor_jump. *)
    destruct (Nat.eq_dec (d_id d) w) as [Heq|_]; [contradiction|].
    destruct (Z_le_dec 1 (delta_d n st_entry (d_id d))) as [Hge1|Hlt1].
    + (* Δ_d(n) ≥ 1 : Δ_d(n) - floor_jump ≥ 0. *) lia.
    + (* Δ_d(n) = 0 (from IH ≥ 0 and < 1). *)
      assert (HΔd_eq : delta_d n st_entry (d_id d) = 0) by lia.
      destruct (Z_lt_le_dec (r_residue n st_entry (d_id d)
                              + lookup_stake st_entry (d_id d))
                            (total_stake st_entry)) as [Hno_cross|Hcross].
      * (* No cross : floor_jump = 0, Δ_d(n+1) = 0. *)
        apply (floor_jump_zero_iff n st_entry (d_id d) Hpos
                 (lookup_stake_in_range st_entry d Hwf Hd)) in Hno_cross.
        lia.
      * (* Cross : derive contradiction via sum_credits bound at D ≤ 3 +
           no_zero_stakes. *)
        exfalso.
        assert (Hcross_ge : r_residue n st_entry (d_id d)
                             + lookup_stake st_entry (d_id d)
                             >= total_stake st_entry) by lia.
        (* §8.4 : there exists a second delegate d_w (also at Δ=0+cross). *)
        destruct (winner_delta_eq_0_when_non_winner_delta_0_cross
                    n st_entry w st_next d Hwf Hd Hclean Hge HΔd_eq Hcross_ge
                    Hne Htick)
          as [d_w [Hd_w_in [Hd_w_id [HΔ_w_eq_0_w Hcross_w_w]]]].
        (* Convert [w] to [d_id d_w] in the two hypotheses about d_w. *)
        rewrite <- Hd_w_id in HΔ_w_eq_0_w, Hcross_w_w.
        rewrite (lookup_stake_eq st_entry (d_id d_w) d_w Hwf Hd_w_in eq_refl)
          in Hcross_w_w.
        rewrite (lookup_stake_eq st_entry (d_id d) d Hwf Hd eq_refl)
          in Hcross_ge.
        assert (Hd_ne_dw : d_id d <> d_id d_w)
          by (rewrite Hd_w_id; exact Hne).
        (* Indicator: ind i = orb (Nat.eqb i (d_id d)) (Nat.eqb i (d_id d_w)). *)
        pose (ind := fun i : nat =>
                       orb (Nat.eqb i (d_id d)) (Nat.eqb i (d_id d_w))).
        (* Σ ind ≥ 2 via §8.2. *)
        assert (Hind_at_d : ind (d_id d) = true).
        { unfold ind. rewrite Nat.eqb_refl. reflexivity. }
        assert (Hind_at_dw : ind (d_id d_w) = true).
        { unfold ind. apply orb_true_iff. right. apply Nat.eqb_refl. }
        pose proof (sum_over_indicator_ge_2 st_entry ind d d_w Hnd_all Hd
                      Hd_w_in Hd_ne_dw Hind_at_d Hind_at_dw) as Hind_ge2.
        (* Σ ind ≤ D (each indicator ≤ 1). *)
        assert (Hind_le_D :
          sum_over st_entry (fun i => if ind i then 1 else 0)
          <= Z.of_nat (length st_entry)).
        { apply (Z.le_trans _ (sum_over st_entry (fun _ : nat => 1))).
          - apply sum_over_le. rewrite Forall_forall. intros d' _.
            destruct (ind (d_id d')); lia.
          - rewrite sum_over_const. lia. }
        (* Pointwise lower bound [lb(i) = (1 - S0) + (2 S0 - 1) · ind i]
           is ≤ c_post(i) for every d' ∈ st_entry. *)
        assert (Hpt :
          Forall (fun d' =>
            (1 - total_stake st_entry)
            + (2 * total_stake st_entry - 1)
              * (if ind (d_id d') then 1 else 0)
            <= lookup_credit
                 (credit_increment (state_at_step order n st_entry))
                 (d_id d'))
                 st_entry).
        { rewrite Forall_forall. intros d' Hd'.
          rewrite (lookup_credit_post_via_delta n st_entry d' Hwf Hd' Hclean).
          pose proof (r_residue_bound n st_entry (d_id d') Hpos) as Hr.
          pose proof (delta_d_upper_bound n st_entry Hwf Hclean d' Hd')
            as HΔ_le.
          pose proof (Hge d' Hd') as HΔ_ge.
          pose proof (Hnzs d' Hd') as Hs_pos.
          assert (Hs_ge1 : d_stake d' >= 1) by lia.
          destruct (Nat.eq_dec (d_id d') (d_id d)) as [E1|E1].
          - (* d' = d (NoDup on d_ids). *)
            assert (Hd'_eq : d' = d)
              by (apply (nodup_map_d_id_inj st_entry d' d Hnd_all Hd' Hd);
                  exact E1).
            subst d'.
            rewrite HΔd_eq.
            assert (Hind_d_true : ind (d_id d) = true).
            { unfold ind. rewrite Nat.eqb_refl. reflexivity. }
            rewrite Hind_d_true.
            (* Goal: (1 - S0) + (2 S0 - 1) * 1 ≤ r + (- 0 * S0) + d_stake d. *)
            lia.
          - destruct (Nat.eq_dec (d_id d') (d_id d_w)) as [E2|E2].
            + (* d' = d_w. *)
              assert (Hd'_eq : d' = d_w)
                by (apply (nodup_map_d_id_inj st_entry d' d_w Hnd_all Hd'
                             Hd_w_in); exact E2).
              subst d'.
              rewrite HΔ_w_eq_0_w.
              assert (Hind_dw_true : ind (d_id d_w) = true).
              { unfold ind. apply orb_true_iff. right.
                apply Nat.eqb_refl. }
              rewrite Hind_dw_true.
              lia.
            + (* d' ≠ d ∧ d' ≠ d_w : ind d' = false, so lb = 1 - S0. *)
              assert (Hind_other_false : ind (d_id d') = false).
              { unfold ind. apply orb_false_iff. split;
                  apply Nat.eqb_neq; auto. }
              rewrite Hind_other_false.
              (* Goal: (1 - S0) + (2 S0 - 1) * 0 ≤ r + (- Δ_d' * S0) + d_stake d'.
                 i.e., 1 - S0 ≤ r + d_stake d' - Δ_d' * S0,
                 worst Δ_d' = 1: RHS ≥ 0 + 1 - S0. ✓ *)
              nia. }
        (* Σ c_post = S0 (§8.5 + §3.B.2). *)
        assert (Hsum_cpost_eq :
          sum_over st_entry
            (lookup_credit (credit_increment (state_at_step order n st_entry)))
          = total_stake st_entry).
        { rewrite <- (sum_credits_post_via_sum_over n st_entry Hwf).
          apply (sum_credits_post_credit_increment_clean n st_entry
                   Hwf Hclean). }
        (* Σ lb ≤ Σ c_post via sum_over_le; then rewrite RHS via Hsum_cpost_eq. *)
        assert (Hsum_lb_le_cpost :
          sum_over st_entry (fun i =>
            (1 - total_stake st_entry)
            + (2 * total_stake st_entry - 1)
              * (if ind i then 1 else 0))
          <= sum_over st_entry
               (lookup_credit
                  (credit_increment (state_at_step order n st_entry))))
          by (apply sum_over_le; exact Hpt).
        rewrite Hsum_cpost_eq in Hsum_lb_le_cpost.
        (* Hsum_lb_le_cpost : sum_over st_entry lb ≤ total_stake st_entry. *)
        pose proof Hsum_lb_le_cpost as Hsum_lb_le. clear Hsum_lb_le_cpost.
        (* Σ lb = D · (1 - S0) + (2 S0 - 1) · Σ ind. *)
        assert (Hsum_lb_split :
          sum_over st_entry (fun i =>
            (1 - total_stake st_entry)
            + (2 * total_stake st_entry - 1)
              * (if ind i then 1 else 0))
          = (1 - total_stake st_entry) * Z.of_nat (length st_entry)
            + (2 * total_stake st_entry - 1)
              * sum_over st_entry (fun i => if ind i then 1 else 0)).
        { rewrite sum_over_add.
          rewrite (sum_over_mul st_entry (2 * total_stake st_entry - 1)
                                (fun i => if ind i then 1 else 0)).
          rewrite (sum_over_const st_entry (1 - total_stake st_entry)).
          reflexivity. }
        rewrite Hsum_lb_split in Hsum_lb_le.
        (* Now: D · (1 - S0) + (2 S0 - 1) · Σ ind ≤ S0
                with Σ ind ≥ 2, Σ ind ≤ D, D ≤ 3, S0 > 0. *)
        nia.
Qed.

(* === § 8.7 — induction closure ========================================= *)

(** Base case: at n = 0, every delegate has Δ_d = 0 ≥ 0. *)
Lemma delta_d_ge_0_at_clean :
  forall st_entry,
    delta_d_ge_0_at 0 st_entry.
Proof.
  intros st_entry d _. rewrite delta_d_clean_genesis. lia.
Qed.

(** Main result: at D ≤ 3 under [no_zero_stakes_at], [delta_d_ge_0_at]
    holds at every step [n] reachable from clean genesis.  AXIOMFREE. *)
Theorem delta_d_ge_0_at_reachable_D3 :
  forall n st_entry,
    wf_state st_entry ->
    Z.of_nat (length st_entry) <= 3 ->
    no_zero_stakes_at st_entry ->
    (forall d', In d' st_entry -> d_credit d' = 0) ->
    delta_d_ge_0_at n st_entry.
Proof.
  intros n st_entry Hwf Hlen Hnzs Hclean.
  induction n as [|k IH].
  - apply delta_d_ge_0_at_clean.
  - apply (delta_d_ge_0_succ_at_D3 k st_entry Hwf Hlen Hnzs Hclean IH).
Qed.

(* === § 8.8 — bracket corollary: Δ ∈ {0, 1} at D ≤ 3 under no_zero_stakes *)

(** Combining Phase 2.5 ([delta_d_upper_bound], [Δ ≤ 1]) with Phase 8.7
    ([Δ ≥ 0] under [no_zero_stakes_at]), every delegate's [delta_d] at
    every reachable state from clean genesis with [D ≤ 3] lies in
    [{0, 1}].  AXIOMFREE. *)
Theorem delta_d_in_0_1_at_reachable_D3_no_zero :
  forall n st_entry,
    wf_state st_entry ->
    Z.of_nat (length st_entry) <= 3 ->
    no_zero_stakes_at st_entry ->
    (forall d', In d' st_entry -> d_credit d' = 0) ->
    forall d, In d st_entry ->
    0 <= delta_d n st_entry (d_id d) <= 1.
Proof.
  intros n st_entry Hwf Hlen Hnzs Hclean d Hd.
  split.
  - pose proof (delta_d_ge_0_at_reachable_D3 n st_entry Hwf Hlen Hnzs Hclean
                  d Hd) as H. lia.
  - apply (delta_d_upper_bound n st_entry Hwf Hclean d Hd).
Qed.

(* === § 8.9 — strict upper credit bound corollary ====================== *)

(** Under Phase 8.8 ([Δ ∈ {0, 1}] at D ≤ 3 under [no_zero_stakes_at]),
    every delegate's credit at any reachable [state_at_step] is
    STRICTLY less than [total_stake] : [c_d < S0].

    Direct corollary of Phase 8.8 via the Phase 1 identity
    [lookup_credit_via_delta] ([c_d = r_d − Δ_d · S0]) combined with
    [r_residue_bound] (0 ≤ r_d < S0) and [Δ_d ≥ 0] :
    c_d = r_d − Δ_d · S0 ≤ r_d < S0.

    This is the symmetric complement to §2.I [credit_lower_bound]
    ([c_d ≥ −S0], axiomfree from Phase 2.5).  Combined, they give the
    partial bilateral credit bound [c_d ∈ [−S0, S0)] at D ≤ 3 under
    [no_zero_stakes_at] (§8.10).

    The matching STRICT lower bound [c_d > −S0] of [credit_bound_inv]
    requires the [Δ = 1 ⟹ r > 0] forcing of the third clause of
    [bracket_inv_delta_at], which has algebraic counterexamples at D ≥ 3
    and is NOT closed by Phase 8.  See the Phase 8 header. *)
Theorem credit_upper_bound_at_D3_no_zero :
  forall n st_entry,
    wf_state st_entry ->
    Z.of_nat (length st_entry) <= 3 ->
    no_zero_stakes_at st_entry ->
    (forall d', In d' st_entry -> d_credit d' = 0) ->
    forall d, In d st_entry ->
    lookup_credit (state_at_step order n st_entry) (d_id d)
    < total_stake st_entry.
Proof.
  intros n st_entry Hwf Hlen Hnzs Hclean d Hd.
  rewrite (lookup_credit_via_delta n st_entry d Hwf Hd Hclean).
  pose proof (delta_d_ge_0_at_reachable_D3 n st_entry Hwf Hlen Hnzs Hclean
                d Hd) as HΔ_ge.
  pose proof Hwf as Hwf'. destruct Hwf' as [_ [_ Hpos]].
  pose proof (r_residue_bound n st_entry (d_id d) Hpos) as Hr.
  nia.
Qed.

(* === § 8.10 — partial bilateral credit bound c ∈ [−S0, S0) =========== *)

(** Composes §8.9 [credit_upper_bound_at_D3_no_zero] (strict upper) with
    §2.I [credit_lower_bound] (non-strict lower, axiomfree from Phase 2.5
    alone) into the partial bilateral form [c_d ∈ [−S0, S0)] at D ≤ 3
    under [no_zero_stakes_at].

    This is strictly stronger than Phase 4.C [credit_upper_bound_transient_at_D3]
    (which only gives [c < 2·S0] at D ≤ 3 unconditionally on
    [no_zero_stakes_at]) but strictly WEAKER than SwrrSpec.v's
    [credit_bound_inv] ([c ∈ (−S0, S0)] strict bilateral) — the missing
    strict lower bound rides on the unclosed third clause of
    [bracket_inv_delta_at]. *)
Theorem credit_bound_partial_at_D3_no_zero :
  forall n st_entry,
    wf_state st_entry ->
    Z.of_nat (length st_entry) <= 3 ->
    no_zero_stakes_at st_entry ->
    (forall d', In d' st_entry -> d_credit d' = 0) ->
    forall d, In d st_entry ->
    - total_stake st_entry
    <= lookup_credit (state_at_step order n st_entry) (d_id d)
    < total_stake st_entry.
Proof.
  intros n st_entry Hwf Hlen Hnzs Hclean d Hd.
  split.
  - pose proof (credit_lower_bound n st_entry Hwf Hclean d Hd) as H. lia.
  - apply (credit_upper_bound_at_D3_no_zero n st_entry Hwf Hlen Hnzs Hclean
             d Hd).
Qed.

(* =========================================================================
   PHASE 9 — refined predicate split + D = 2 axiomfree closure of clause 3
                                                              [cont. 43]

   Phase 7's [bracket_inv_delta_globally] folds the three clauses of
   [bracket_inv_delta_at] (Δ ≤ 1, Δ ≥ 0, Δ = 1 ⟹ r > 0) into a single
   research-grade predicate.  Phase 9 SPLITS this into two cleaner
   [Prop]s that map onto the actual structural-reachability content:

   - [at_most_zero_case_T_globally]   — "every reachable state has Δ ≥ 0
                                        for every delegate" (closes the
                                        lower-bound side Δ ≥ 0 of
                                        [bracket_inv_delta_at] clause 2)
   - [at_most_zero_boundary_globally] — "no delegate is ever at the
                                        boundary Δ = 1 ∧ r = 0"
                                        (closes clause 3 — the strict
                                        lower [c_d > −S0] boundary)

   Combined with Phase 2.5's axiomfree Δ ≤ 1 (clause 1), they give a
   strictly cleaner alternative to [bracket_inv_delta_globally] as the
   discharge surface for SwrrSpec.v's [credit_bound].

   Architecture parallel to Phase 5: both Props are regular [Prop]
   premises (NOT Section Hypotheses), so callers can compose them
   freely and discharge them axiomfree at small D without re-opening
   the Section.

   Phase 9 contains:
     - § 9.1 — [Prop] definitions
     - § 9.2 — Joint theorem [bracket_inv_delta_globally_under_two_preds]
     - § 9.3 — Phase 8 lift [at_most_zero_case_T_globally_at_D3_no_zero]
     - § 9.4 — credit recurrence helper [lookup_credit_succ]
     - § 9.5 — D = 2 closure [at_most_zero_boundary_globally_at_D2]
                 (axiomfree, no [no_zero_stakes_at] needed)

   Future Phase 9 work (next session):
     - D ≤ 3 closure of [at_most_zero_boundary_globally] under
       [no_zero_stakes_at] via indicator-pair reuse of Phase 8.2-8.8.
     - SwrrSpec.v refactor: [Hypothesis credit_bound] → [Theorem]
       taking the two Props.
*)

(* === § 9.1 — Prop definitions ========================================= *)

(** "Every reachable state from clean genesis has Δ ≥ 0 for every
    delegate."  Equivalent to "no delegate is ever in case_T (Δ = -1)"
    combined with the unconditional Δ ≥ -1 of Phase 4 (axiomfree at
    D ≤ 3, research at D ≥ 4).  Stated directly as the positive form
    for downstream composition. *)
Definition at_most_zero_case_T_globally (st_entry : state) : Prop :=
  forall n d, In d st_entry -> delta_d n st_entry (d_id d) >= 0.

(** Boundary event at step [n] for delegate [d]: [Δ_d = 1 ∧ r_d = 0],
    equivalently [c_d (state_at_step n st_entry) = −S0].  The forbidden
    configuration for the strict-lower side of [credit_bound_inv]. *)
Definition at_most_zero_boundary_at (n : nat) (st_entry : state) : Prop :=
  forall d, In d st_entry ->
    ~ (delta_d n st_entry (d_id d) = 1
       /\ r_residue n st_entry (d_id d) = 0).

(** "No delegate is ever at the boundary on any reachable state from
    clean genesis."  This is the structural-reachability content of
    [bracket_inv_delta_at]'s clause 3.  Empirically validated across
    11.6 M scenarios at D ∈ {2, 3, 4} (driver
    [experiments/a2_sweep/credit_neg_s0_screen.ml]). *)
Definition at_most_zero_boundary_globally (st_entry : state) : Prop :=
  forall n, at_most_zero_boundary_at n st_entry.

(* === § 9.2 — joint theorem ============================================ *)

(** Phase 9's headline.  Under the two Props (plus the standard
    clean-genesis / wf preconditions), every reachable state from clean
    genesis satisfies [bracket_inv_delta_at].

    The proof is direct case analysis on Δ_d(n):
      - Δ_d > 1   : impossible by Phase 2.5 [delta_d_upper_bound].
      - Δ_d < 0   : forbidden by Prop 1.
      - Δ_d = 0   : left branch of [bracket_inv_delta_at].
      - Δ_d = 1   : right branch; r > 0 forced by Prop 2 (since
                    r ∈ [0, S0) and r = 0 is forbidden). *)
Theorem bracket_inv_delta_globally_under_two_preds :
  forall st_entry,
    wf_state st_entry ->
    (forall d', In d' st_entry -> d_credit d' = 0) ->
    at_most_zero_case_T_globally st_entry ->
    at_most_zero_boundary_globally st_entry ->
    bracket_inv_delta_globally st_entry.
Proof.
  intros st_entry Hwf Hclean Hno_T Hno_B n d Hd.
  pose proof (delta_d_upper_bound n st_entry Hwf Hclean d Hd) as HΔup.
  pose proof (Hno_T n d Hd) as HΔge0.
  pose proof (Hno_B n d Hd) as Hbnd.
  unfold bracket_inv_delta_at.
  destruct (Z.eq_dec (delta_d n st_entry (d_id d)) 0) as [HΔ0|HΔnz].
  - left. exact HΔ0.
  - right. assert (HΔ1 : delta_d n st_entry (d_id d) = 1) by lia.
    split; [exact HΔ1|].
    destruct (Z.eq_dec (r_residue n st_entry (d_id d)) 0) as [Hr0|Hrnz].
    + exfalso. apply Hbnd. split; [exact HΔ1 | exact Hr0].
    + pose proof Hwf as Hwf'. destruct Hwf' as [_ [_ Hpos]].
      pose proof (r_residue_bound n st_entry (d_id d) Hpos) as [Hrge _].
      lia.
Qed.

(* === § 9.3 — Phase 8 lift to at_most_zero_case_T_globally ============= *)

(** At D ≤ 3 under [no_zero_stakes_at], Phase 8.8
    [delta_d_ge_0_at_reachable_D3] discharges
    [at_most_zero_case_T_globally] axiomfree by simply unfolding the
    quantification on [n]. *)
Lemma at_most_zero_case_T_globally_at_D3_no_zero :
  forall st_entry,
    wf_state st_entry ->
    Z.of_nat (length st_entry) <= 3 ->
    no_zero_stakes_at st_entry ->
    (forall d', In d' st_entry -> d_credit d' = 0) ->
    at_most_zero_case_T_globally st_entry.
Proof.
  intros st_entry Hwf Hlen Hnzs Hclean n d Hd.
  exact (delta_d_ge_0_at_reachable_D3 n st_entry Hwf Hlen Hnzs Hclean d Hd).
Qed.

(* === § 9.4 — credit recurrence helper ================================= *)

(** Tail-form unfold of [state_at_step]: at step [S n], the state is
    the result of [tick] applied to [state_at_step n].

    [state_at_step_S_unfold] (Phase 2.A) gives the HEAD-form (tick
    from initial, then n more); this lemma derives the TAIL-form
    (n ticks then one more) by induction on n. *)
Lemma state_at_step_tail_unfold :
  forall n st w st_next,
    wf_state st ->
    tick order (state_at_step order n st) = Some (w, st_next) ->
    state_at_step order (S n) st = st_next.
Proof.
  induction n as [|k IH]; intros st w st_next Hwf Htick.
  - cbn [state_at_step] in Htick.
    rewrite state_at_step_S_unfold. rewrite Htick.
    cbn [state_at_step]. reflexivity.
  - rewrite state_at_step_S_unfold in Htick.
    destruct (tick order st) as [[w0 st0]|] eqn:Htick0.
    + assert (Hwf0 : wf_state st0) by (eapply tick_preserves_wf; eauto).
      pose proof (IH st0 w st_next Hwf0 Htick) as IH'.
      rewrite (state_at_step_S_unfold (S k) st).
      rewrite Htick0. exact IH'.
    + exfalso. destruct (tick_some_on_wf order st Hwf) as [w' [st'' Hsome]].
      rewrite Htick0 in Hsome. discriminate.
Qed.

(** Per-tick credit recurrence at the [lookup_credit] level: at step
    [S n], the credit of delegate [d] (by id) equals its step-[n]
    credit plus its stake, minus [S0] if [d] is the tick winner.

    Derived from [tick_state_correspondence] applied at [state_at_step
    n] + [lookup_credit_eq] / [state_at_step_preserves_d_ids] bridges
    on both sides.  Used in Phase 9.5 to look back from a boundary
    state at step [S k] to the pre-state at step [k]. *)
Lemma lookup_credit_succ :
  forall n st_entry w st_next d,
    wf_state st_entry ->
    In d st_entry ->
    tick order (state_at_step order n st_entry) = Some (w, st_next) ->
    lookup_credit (state_at_step order (S n) st_entry) (d_id d)
    = lookup_credit (state_at_step order n st_entry) (d_id d)
      + d_stake d
      - (if Nat.eqb (d_id d) w then total_stake st_entry else 0).
Proof.
  intros n st_entry w st_next d Hwf Hd Htick.
  pose proof (state_at_step_tail_unfold n st_entry w st_next Hwf Htick) as Hstn.
  rewrite Hstn.
  pose proof (state_at_step_preserves_wf order n st_entry Hwf) as Hwf_n.
  assert (Hwf_next : wf_state st_next) by (eapply tick_preserves_wf; eauto).
  pose proof (state_at_step_preserves_d_ids order n st_entry Hwf) as Hids_n.
  pose proof (tick_preserves_d_ids order _ _ _ Htick) as Hids_t.
  (* Find d_step ∈ st_next with d_id d_step = d_id d *)
  assert (Hd_in_next : In (d_id d) (map d_id st_next)).
  { rewrite Hids_t, Hids_n. apply in_map_iff.
    exists d; split; [reflexivity|exact Hd]. }
  apply in_map_iff in Hd_in_next.
  destruct Hd_in_next as [d_step [Hid_step Hd_step_in]].
  (* Apply tick_state_correspondence *)
  destruct (tick_state_correspondence order _ w st_next d_step
              Htick Hd_step_in) as
    [d_old [Hd_old_in [Hid_old [Hsk_old Hcr_eq]]]].
  (* d_id d_old = d_id d (via d_id d_step on both sides) *)
  assert (Hid_old_eq : d_id d_old = d_id d).
  { rewrite <- Hid_step. symmetry. exact Hid_old. }
  (* Bridge lookups *)
  pose proof (lookup_credit_eq st_next (d_id d) d_step Hwf_next Hd_step_in Hid_step) as Hlc_next.
  pose proof (lookup_credit_eq (state_at_step order n st_entry) (d_id d) d_old Hwf_n Hd_old_in Hid_old_eq) as Hlc_n.
  (* d_stake d_old = d_stake d via lookup_stake bridges *)
  pose proof (lookup_stake_eq st_entry (d_id d) d Hwf Hd eq_refl) as Hlk_st_d.
  pose proof (lookup_stake_state_at_step order n st_entry (d_id d) Hwf) as Hlk_pres.
  pose proof (lookup_stake_eq (state_at_step order n st_entry) (d_id d) d_old Hwf_n Hd_old_in Hid_old_eq) as Hlk_n.
  assert (Hsk_eq : d_stake d_old = d_stake d).
  { rewrite <- Hlk_n. rewrite Hlk_pres. exact Hlk_st_d. }
  (* S0 = total_stake (state_at_step n st_entry) = total_stake st_entry *)
  assert (Hts_eq : total_stake (state_at_step order n st_entry) = total_stake st_entry).
  { apply state_at_step_preserves_total_stake; auto. }
  rewrite Hlc_next, Hlc_n, Hcr_eq, Hsk_eq, Hts_eq, Hid_old_eq.
  reflexivity.
Qed.

(* === § 9.5 — D = 2 axiomfree closure of at_most_zero_boundary ========= *)

(** Strengthened induction target: under length ≤ 2 + clean genesis,
    every reachable state has STRICT [c_d > −S0] for every delegate.
    The induction step uses [lookup_credit_succ] (credit recurrence)
    + [winner_credit_plus_stake_pos] (the winner's [c+s > 0] property)
    + IH on [c_d(k) > −S0].

    Note: this lemma's content is exactly the boundary forbidden by
    [at_most_zero_boundary_at] (since [c_d = −S0 ⟺ Δ_d = 1 ∧ r_d = 0]),
    plus the unconditional [c_d ≥ −S0] from [credit_lower_bound].  The
    corollary [at_most_zero_boundary_globally_at_D2] follows by
    composing [lookup_credit_via_delta] with this strict bound. *)
Lemma credit_strict_lower_at_D2 :
  forall n st_entry,
    wf_state st_entry ->
    Z.of_nat (length st_entry) <= 2 ->
    (forall d', In d' st_entry -> d_credit d' = 0) ->
    forall d, In d st_entry ->
    lookup_credit (state_at_step order n st_entry) (d_id d)
    > - total_stake st_entry.
Proof.
  intros n st_entry Hwf Hlen Hclean.
  induction n as [|k IH]; intros d Hd.
  - (* Base n = 0: state_at_step 0 = st_entry, lookup = 0 (clean), S0 > 0. *)
    assert (Hpos : total_stake st_entry > 0) by (destruct Hwf as [_ [_ ?]]; auto).
    cbn [state_at_step].
    rewrite (lookup_credit_eq st_entry (d_id d) d Hwf Hd eq_refl).
    rewrite (Hclean d Hd). lia.
  - (* Step n = S k. *)
    assert (Hpos : total_stake st_entry > 0) by (destruct Hwf as [_ [_ ?]]; auto).
    assert (Hs_d_nonneg : 0 <= d_stake d).
    { destruct Hwf as [Hstk _]. rewrite Forall_forall in Hstk.
      exact (Hstk d Hd). }
    pose proof (state_at_step_preserves_wf order k st_entry Hwf) as Hwf_k.
    destruct (tick_some_on_wf order (state_at_step order k st_entry) Hwf_k)
      as [w [st_next Htick]].
    pose proof (lookup_credit_succ k st_entry w st_next d Hwf Hd Htick) as Hlc_succ.
    pose proof (IH d Hd) as Hc_k_strict.
    rewrite Hlc_succ.
    destruct (Nat.eqb (d_id d) w) eqn:Hdw.
    + (* d wins.  Use winner_credit_plus_stake_pos to get c_d(k) + s_d > 0. *)
      cbn iota.
      pose proof (sum_credits_state_at_step_clean k st_entry Hwf Hclean) as Hsum.
      destruct (winner_credit_plus_stake_pos order
                  (state_at_step order k st_entry) w st_next Hwf_k Hsum Htick)
        as [d_w_orig [Hdw_orig_in [Hdw_orig_id Hdw_pos]]].
      apply Nat.eqb_eq in Hdw.
      assert (Hid_eq : d_id d_w_orig = d_id d).
      { rewrite Hdw_orig_id. symmetry. exact Hdw. }
      pose proof (lookup_credit_eq (state_at_step order k st_entry) (d_id d) d_w_orig
                    Hwf_k Hdw_orig_in Hid_eq) as Hlc_eq.
      pose proof (lookup_stake_eq (state_at_step order k st_entry) (d_id d) d_w_orig
                    Hwf_k Hdw_orig_in Hid_eq) as Hls_at_k.
      pose proof (lookup_stake_state_at_step order k st_entry (d_id d) Hwf) as Hls_pres.
      pose proof (lookup_stake_eq st_entry (d_id d) d Hwf Hd eq_refl) as Hls_d.
      assert (Hsk_eq : d_stake d_w_orig = d_stake d).
      { rewrite <- Hls_at_k. rewrite Hls_pres. exact Hls_d. }
      rewrite <- Hlc_eq, Hsk_eq in Hdw_pos.
      lia.
    + (* d loses: subtract 0.  By IH c_d(k) > −S0, plus s_d ≥ 0. *)
      cbn iota. lia.
Qed.

(** Phase 9.5 main result: D = 2 closure of [at_most_zero_boundary_
    globally], axiomfree (no [no_zero_stakes_at] needed).  Corollary of
    [credit_strict_lower_at_D2] via the [c = r − Δ·S0] identity. *)
Lemma at_most_zero_boundary_globally_at_D2 :
  forall st_entry,
    wf_state st_entry ->
    Z.of_nat (length st_entry) <= 2 ->
    (forall d', In d' st_entry -> d_credit d' = 0) ->
    at_most_zero_boundary_globally st_entry.
Proof.
  intros st_entry Hwf Hlen Hclean n d Hd [HΔ1 Hr0].
  pose proof (lookup_credit_via_delta n st_entry d Hwf Hd Hclean) as Hlc.
  rewrite HΔ1, Hr0 in Hlc.
  pose proof (credit_strict_lower_at_D2 n st_entry Hwf Hlen Hclean d Hd) as Hstrict.
  rewrite Hlc in Hstrict. lia.
Qed.

(* =========================================================================
   PHASE 9 — § 9.6 — uniform-D axiomfree closure of clause 3
                                                              [cont. 43-B]

   Re-examination of § 9.5 reveals that the [Hlen : length ≤ 2] hypothesis
   is introduced but NEVER USED in the proof body of
   [credit_strict_lower_at_D2].  The inductive argument is genuinely
   D-uniform:

     - Loser branch: c_d(S k) = c_d(k) + s_d.  IH gives c_d(k) > −S0
       (strict); [wf_state] gives s_d ≥ 0 → c_d(S k) > −S0 by [lia].
     - Winner branch: c_d(S k) = c_d(k) + s_d − S0.
       [winner_credit_plus_stake_pos] (SwrrInfra.v, axiomfree, all-D)
       gives c_d(k) + s_d > 0 under [sum_credits = 0], which Phase 2.H's
       [sum_credits_state_at_step_clean] provides axiomfree from clean
       genesis → c_d(S k) > −S0 by [lia].

   Both branches are uniform on D.  § 9.6 promotes the result to its
   natural unconditional form: [c_d > −S0] STRICTLY at every reachable
   state, axiomfree, no [no_zero_stakes_at] needed, no D bound.  Direct
   consequence: clause 3 of [bracket_inv_delta_at] ([Δ = 1 ⟹ r > 0],
   equivalently the boundary [c_d = −S0] is unreachable) is AXIOMFREE
   AT ALL D from clean genesis.

   This reconciles with the empirical sweep
   [experiments/a2_sweep/credit_neg_s0_screen.ml] (11.6 M scenarios,
   D ∈ {2, 3, 4}, 0 CEs on [c_d = −S0]) and with the methodology lesson
   [feedback_invariant_reachability_vs_local]: the LOCAL single-tick
   form of clause 3 has algebraic counterexamples at D ≥ 3, but the
   GLOBAL reachability form from clean genesis does not.

   Architecture:
     - § 9.6.1 [credit_strict_lower] — strict c_d > −S0 at all D, axiomfree.
     - § 9.6.2 [at_most_zero_boundary_globally_axiomfree] — boundary Prop
                discharged unconditionally.
     - § 9.6.3 [at_most_zero_boundary_globally_at_D3_no_zero] — trivial
                weakening matching the cont. 43 partie B header signature.

   The two pre-existing D = 2 forms in § 9.5 ([credit_strict_lower_at_D2]
   and [at_most_zero_boundary_globally_at_D2]) are now strictly subsumed
   by § 9.6 but kept in place to preserve cont. 43 partie A's commit
   surface — they become one-line corollaries of the § 9.6 forms. *)

(* === § 9.6.1 — uniform-D strict lower bound on credit ================== *)

(** Generalization of § 9.5 [credit_strict_lower_at_D2]: at every
    reachable state from clean genesis, every delegate's credit is
    STRICTLY greater than [−S0].  AXIOMFREE.  Proof is identical to
    § 9.5 minus the unused [Hlen] hypothesis. *)
Lemma credit_strict_lower :
  forall n st_entry,
    wf_state st_entry ->
    (forall d', In d' st_entry -> d_credit d' = 0) ->
    forall d, In d st_entry ->
    lookup_credit (state_at_step order n st_entry) (d_id d)
    > - total_stake st_entry.
Proof.
  intros n st_entry Hwf Hclean.
  induction n as [|k IH]; intros d Hd.
  - (* Base n = 0: state_at_step 0 = st_entry, lookup = 0 (clean), S0 > 0. *)
    assert (Hpos : total_stake st_entry > 0) by (destruct Hwf as [_ [_ ?]]; auto).
    cbn [state_at_step].
    rewrite (lookup_credit_eq st_entry (d_id d) d Hwf Hd eq_refl).
    rewrite (Hclean d Hd). lia.
  - (* Step n = S k. *)
    assert (Hpos : total_stake st_entry > 0) by (destruct Hwf as [_ [_ ?]]; auto).
    assert (Hs_d_nonneg : 0 <= d_stake d).
    { destruct Hwf as [Hstk _]. rewrite Forall_forall in Hstk.
      exact (Hstk d Hd). }
    pose proof (state_at_step_preserves_wf order k st_entry Hwf) as Hwf_k.
    destruct (tick_some_on_wf order (state_at_step order k st_entry) Hwf_k)
      as [w [st_next Htick]].
    pose proof (lookup_credit_succ k st_entry w st_next d Hwf Hd Htick) as Hlc_succ.
    pose proof (IH d Hd) as Hc_k_strict.
    rewrite Hlc_succ.
    destruct (Nat.eqb (d_id d) w) eqn:Hdw.
    + (* d wins.  Use winner_credit_plus_stake_pos to get c_d(k) + s_d > 0. *)
      cbn iota.
      pose proof (sum_credits_state_at_step_clean k st_entry Hwf Hclean) as Hsum.
      destruct (winner_credit_plus_stake_pos order
                  (state_at_step order k st_entry) w st_next Hwf_k Hsum Htick)
        as [d_w_orig [Hdw_orig_in [Hdw_orig_id Hdw_pos]]].
      apply Nat.eqb_eq in Hdw.
      assert (Hid_eq : d_id d_w_orig = d_id d).
      { rewrite Hdw_orig_id. symmetry. exact Hdw. }
      pose proof (lookup_credit_eq (state_at_step order k st_entry) (d_id d) d_w_orig
                    Hwf_k Hdw_orig_in Hid_eq) as Hlc_eq.
      pose proof (lookup_stake_eq (state_at_step order k st_entry) (d_id d) d_w_orig
                    Hwf_k Hdw_orig_in Hid_eq) as Hls_at_k.
      pose proof (lookup_stake_state_at_step order k st_entry (d_id d) Hwf) as Hls_pres.
      pose proof (lookup_stake_eq st_entry (d_id d) d Hwf Hd eq_refl) as Hls_d.
      assert (Hsk_eq : d_stake d_w_orig = d_stake d).
      { rewrite <- Hls_at_k. rewrite Hls_pres. exact Hls_d. }
      rewrite <- Hlc_eq, Hsk_eq in Hdw_pos.
      lia.
    + (* d loses: subtract 0.  By IH c_d(k) > −S0, plus s_d ≥ 0. *)
      cbn iota. lia.
Qed.

(* === § 9.6.2 — unconditional discharge of boundary Prop =============== *)

(** Phase 9.6's headline: [at_most_zero_boundary_globally] holds at every
    [st_entry] with [wf_state] + clean genesis, AXIOMFREE.  No
    [no_zero_stakes_at] needed.  No D restriction.  Direct corollary of
    [credit_strict_lower] via the Phase 1 identity [lookup_credit_via_delta]
    ([c_d = r_d − Δ_d · S0]): at the boundary [Δ = 1 ∧ r = 0], the
    identity forces [c_d = −S0], contradicting [c_d > −S0]. *)
Lemma at_most_zero_boundary_globally_axiomfree :
  forall st_entry,
    wf_state st_entry ->
    (forall d', In d' st_entry -> d_credit d' = 0) ->
    at_most_zero_boundary_globally st_entry.
Proof.
  intros st_entry Hwf Hclean n d Hd [HΔ1 Hr0].
  pose proof (lookup_credit_via_delta n st_entry d Hwf Hd Hclean) as Hlc.
  rewrite HΔ1, Hr0 in Hlc.
  pose proof (credit_strict_lower n st_entry Hwf Hclean d Hd) as Hstrict.
  rewrite Hlc in Hstrict. lia.
Qed.

(* === § 9.6.3 — D ≤ 3 + no_zero_stakes weakening corollary =============== *)

(** Matches the cont. 43 partie B header naming convention.  Strictly
    weaker than [at_most_zero_boundary_globally_axiomfree] (drops two
    spurious preconditions); kept as a named lemma to provide the
    symmetric companion to [at_most_zero_case_T_globally_at_D3_no_zero]
    (§ 9.3) for the SwrrSpec.v refactor (item 5).  Useful when callers
    are already passing the no_zero_stakes / length premises for
    independent reasons. *)
Lemma at_most_zero_boundary_globally_at_D3_no_zero :
  forall st_entry,
    wf_state st_entry ->
    Z.of_nat (length st_entry) <= 3 ->
    no_zero_stakes_at st_entry ->
    (forall d', In d' st_entry -> d_credit d' = 0) ->
    at_most_zero_boundary_globally st_entry.
Proof.
  intros st_entry Hwf _ _ Hclean.
  exact (at_most_zero_boundary_globally_axiomfree st_entry Hwf Hclean).
Qed.

(* =========================================================================
   PHASE 10 — closed-form discharge of SwrrSpec.v's [credit_bound]
                                                              [cont. 43-B]

   Per cont. 43 partie B item (5), [credit_bound] becomes a closed-form
   THEOREM (no longer the cont. 41 [Hypothesis]), taking
   [at_most_zero_case_T_globally st_entry] as the SOLE explicit Prop
   precondition.  The companion Prop [at_most_zero_boundary_globally
   st_entry] is auto-discharged via § 9.6.2
   [at_most_zero_boundary_globally_axiomfree] (which holds at all D,
   axiomfree, from clean genesis).

   The Hypothesis declared inside [Section SWRRSpec] in SwrrSpec.v
   cannot be syntactically replaced in-place: the import direction is
   [SwrrSpec ← SwrrInfra ← DeltaInv], so SwrrSpec.v cannot reference
   DeltaInv content.  This Theorem lives here in DeltaInv.v and
   provides the EXTERNAL DISCHARGE: callers of [P1_proportionality]
   (and any future consumer that inherits the Section [Hypothesis
   credit_bound]) instantiate the Hypothesis with [credit_bound_
   discharged].  Net effect for the user: [credit_bound] is no longer
   axiomatic — its closure cost is exactly one explicit Prop precondition
   ([at_most_zero_case_T_globally]) which is itself axiomfree at D ≤ 3
   under [no_zero_stakes_at] via § 9.3.

   Architecture:
     - § 10.1 [reachable_in_cycle_implies_state_at_step] — bridge any
                reachable state to a [state_at_step n].
     - § 10.2 [credit_bound_discharged] — closed-form discharge with
                signature matching SwrrSpec.v's Section Hypothesis
                modulo the two new explicit preconditions (clean genesis
                + [at_most_zero_case_T_globally]).

   See findings/DIVERGENCE_FINDINGS.md §F-02 for the audit trail. *)

(* === § 10.1 — reachable_in_cycle ↔ state_at_step bridge =============== *)

(** Any state reachable from [st_entry] via [reachable_in_cycle] is
    [state_at_step n st_entry] for some [n].  Inducting on the reachable
    derivation; the step case uses § 9.4
    [state_at_step_tail_unfold] (which converts the head-form
    [state_at_step] definition into a tail-form unfold). *)
Lemma reachable_in_cycle_implies_state_at_step :
  forall st_entry st,
    wf_state st_entry ->
    reachable_in_cycle order st_entry st ->
    exists n, st = state_at_step order n st_entry.
Proof.
  intros st_entry st Hwf Hr.
  induction Hr as [|st0 w st0' Hreach IH Htick].
  - exists 0%nat. cbn [state_at_step]. reflexivity.
  - destruct IH as [n Heq]. subst st0.
    exists (S n).
    symmetry. apply (state_at_step_tail_unfold n st_entry w st0' Hwf Htick).
Qed.

(* === § 10.2 — closed-form discharge ==================================== *)

(** Closed-form Theorem matching SwrrSpec.v's Section [Hypothesis
    credit_bound] signature modulo the two new explicit preconditions:
    [clean genesis at st_entry] (currently implicit in callers that take
    a fresh cycle entry) and [at_most_zero_case_T_globally st_entry]
    (the sole remaining research-grade Prop after § 9.6 closes the
    boundary side).

    The boundary Prop [at_most_zero_boundary_globally] is auto-discharged
    inside the proof body via § 9.6.2
    [at_most_zero_boundary_globally_axiomfree], so callers never need to
    supply it.

    This is the FINAL API for credit_bound.  At D ≤ 3 under
    [no_zero_stakes_at], the lone Prop precondition is itself axiomfree
    via § 9.3 [at_most_zero_case_T_globally_at_D3_no_zero] — composing
    the two yields a fully axiomfree credit_bound at small D. *)
Theorem credit_bound_discharged :
  forall st_entry,
    is_valid_cycle_entry order st_entry ->
    (forall d, In d st_entry -> d_credit d = 0) ->
    at_most_zero_case_T_globally st_entry ->
    forall st,
      reachable_in_cycle order st_entry st ->
      credit_bound_inv st.
Proof.
  intros st_entry Hentry Hclean Hno_T st Hreach.
  assert (Hwf : wf_state st_entry)
    by (eapply is_valid_cycle_entry_wf; eassumption).
  destruct (reachable_in_cycle_implies_state_at_step st_entry st Hwf Hreach)
    as [n Heq].
  subst st.
  apply (credit_bound_inv_at_state_at_step_under_pred n st_entry Hwf Hclean).
  apply (bracket_inv_delta_globally_under_two_preds st_entry Hwf Hclean Hno_T).
  apply (at_most_zero_boundary_globally_axiomfree st_entry Hwf Hclean).
Qed.

(* =========================================================================
   PHASE 11 — alternative single-state Hypothesis surface via
              [at_most_one_above_threshold]                       [cont. 44]

   Architecture.  Phase 10's [credit_bound_discharged] takes
   [at_most_zero_case_T_globally] as the sole research-grade Prop
   precondition — a predicate that quantifies over BOTH [n] (every step
   in the cycle) AND every delegate.  This Phase introduces a strictly
   more local alternative that quantifies only over delegates within a
   single state, and proves that the local form composed over all
   reachable states implies the original [at_most_zero_case_T_globally].

   Structural content.  At any state, define [above threshold] for
   delegate [d] iff [c_d + s_d >= S0].  The crucial fact (empirically
   corroborated across all observed reachable trajectories from clean
   genesis, not yet axiomfree) is: at every reachable state, AT MOST
   ONE delegate is above threshold — and by [pick_winner_max] that
   unique delegate (if any) is necessarily the [pick_winner] target.

   The equivalence chain to [at_most_zero_case_T_globally].  Phase 8.4
   ([winner_delta_eq_0_when_non_winner_delta_0_cross]): if a non-winner
   is in [Δ=0+cross], the winner is also in [Δ=0+cross].  Both
   contribute [c + s = r + s >= S0] in the underlying state (with
   [Δ=0] ⟹ [c = r]).  So if [at_most_one_above_threshold] holds at
   that state, no non-winner can be in [Δ=0+cross], which is exactly
   the inductive step needed to preserve [Δ >= 0] forward across tick.

   Audit gain.  The new Hypothesis is:
     - quantified over a SINGLE n-step state (not over all n);
     - empirically testable PER-STATE (not per-trajectory);
     - directly readable as "at most one delegate breaches the
       single-tick credit ceiling at any reachable moment" — a
       semantic concept the algorithm enforces by design.

   This is the AXIOMFREE BRIDGE.  The new Hypothesis itself remains
   research-grade (no axiomfree closure attempted in this Phase), but
   it provides a strictly cleaner audit surface than Phase 10's
   [at_most_zero_case_T_globally] (single-state vs trajectory-quantified).

   Architecture:
     - § 11.1 [at_most_one_above_threshold] — single-state predicate.
     - § 11.2 [at_most_one_above_threshold_globally] — over all
                state_at_step n from clean genesis.
     - § 11.3 [delta_d_ge_0_succ_via_threshold] — per-step preservation
                lemma (axiomfree contradiction via § 11.1, replacing
                § 8.6's D ≤ 3 + no_zero_stakes algebra).
     - § 11.4 [at_most_zero_case_T_globally_via_threshold] — main
                implication (induction on n + § 11.3).
     - § 11.5 [credit_bound_discharged_via_threshold] — Phase 10
                variant consuming the new Hypothesis directly. *)

(* === § 11.1 — single-state predicate =================================== *)

(** At a given state [st], at most one delegate has [c + s >= S0].
    By [pick_winner_max], that unique delegate (if any) is necessarily
    the [pick_winner] target.  The single-state form (no quantification
    over [n]) makes this strictly more local than
    [at_most_zero_case_T_globally]. *)
Definition at_most_one_above_threshold (st : state) : Prop :=
  forall d1 d2,
    In d1 st -> In d2 st ->
    d_credit d1 + d_stake d1 >= total_stake st ->
    d_credit d2 + d_stake d2 >= total_stake st ->
    d_id d1 = d_id d2.

(* === § 11.2 — global form over reachable states ======================= *)

(** "At every state reachable from [st_entry] via [state_at_step], at
    most one delegate is above threshold."  This is Phase 11's
    research-grade Hypothesis surface (single-state, single-tick-local,
    empirically testable on a per-state basis). *)
Definition at_most_one_above_threshold_globally (st_entry : state) : Prop :=
  forall n, at_most_one_above_threshold (state_at_step order n st_entry).

(* === § 11.3 — per-step preservation via the threshold predicate ======== *)

(** Axiomfree analog of § 8.6 [delta_d_ge_0_succ_at_D3]: per-step
    preservation of [delta_d_ge_0_at] uniformly in D, replacing the
    D ≤ 3 + no_zero_stakes algebraic contradiction by a direct
    contradiction via [at_most_one_above_threshold] at the current
    state.

    Proof strategy.  The same case structure as § 8.6:
      - winner / non-winner Δ >= 1 / non-winner Δ = 0 + no-cross : close
        via lia from IH + floor_jump_bound (identical to § 8.6).
      - non-winner Δ = 0 + cross : § 8.4 extracts a second delegate
        d_w (the winner) also at Δ = 0 + cross.  Both contribute
        c (at state_at_step n) + s = r + s >= S0 (with [Δ=0] making
        [c = r] via [lookup_credit_via_delta]).  So two distinct
        delegates above threshold at [state_at_step n st_entry] —
        contradicting [at_most_one_above_threshold]. *)
Lemma delta_d_ge_0_succ_via_threshold :
  forall n st_entry,
    wf_state st_entry ->
    (forall d', In d' st_entry -> d_credit d' = 0) ->
    delta_d_ge_0_at n st_entry ->
    at_most_one_above_threshold (state_at_step order n st_entry) ->
    delta_d_ge_0_at (S n) st_entry.
Proof.
  intros n st_entry Hwf Hclean Hge Hone.
  unfold delta_d_ge_0_at. intros d Hd.
  pose proof Hwf as Hwf'. destruct Hwf' as [Hstk_all [Hnd_all Hpos]].
  rewrite Forall_forall in Hstk_all.
  assert (Hwf_n : wf_state (state_at_step order n st_entry))
    by (apply state_at_step_preserves_wf; auto).
  destruct (tick_some_on_wf order (state_at_step order n st_entry) Hwf_n)
    as [w [st_next Htick]].
  rewrite (delta_d_succ_recurrence n st_entry w st_next (d_id d) Hwf Htick).
  pose proof (floor_jump_bound n st_entry (d_id d) Hpos
                (lookup_stake_in_range st_entry d Hwf Hd)) as Hfj.
  pose proof (Hge d Hd) as HΔd.
  destruct (Nat.eq_dec (d_id d) w) as [Heq|Hne].
  - (* Winner: Δ_d(n) + 1 - floor_jump >= 0. *)
    subst w.
    destruct (Nat.eq_dec (d_id d) (d_id d)) as [_|Hnoteq]; [|contradiction].
    lia.
  - (* Non-winner: Δ_d(n) - floor_jump. *)
    destruct (Nat.eq_dec (d_id d) w) as [Heq|_]; [contradiction|].
    destruct (Z_le_dec 1 (delta_d n st_entry (d_id d))) as [Hge1|Hlt1].
    + lia.
    + assert (HΔd_eq : delta_d n st_entry (d_id d) = 0) by lia.
      destruct (Z_lt_le_dec (r_residue n st_entry (d_id d)
                              + lookup_stake st_entry (d_id d))
                            (total_stake st_entry)) as [Hno_cross|Hcross].
      * (* No cross: floor_jump = 0, Δ_d(n+1) = 0. *)
        apply (floor_jump_zero_iff n st_entry (d_id d) Hpos
                 (lookup_stake_in_range st_entry d Hwf Hd)) in Hno_cross.
        lia.
      * (* Cross: derive contradiction via at_most_one_above_threshold
           at [state_at_step n st_entry]. *)
        exfalso.
        assert (Hcross_ge : r_residue n st_entry (d_id d)
                             + lookup_stake st_entry (d_id d)
                             >= total_stake st_entry) by lia.
        (* § 8.4: there exists d_w ∈ st_entry with d_w gagnant à
                  state_at_step n, Δ_w(n) = 0, et r_w + s_w >= S0. *)
        destruct (winner_delta_eq_0_when_non_winner_delta_0_cross
                    n st_entry w st_next d Hwf Hd Hclean Hge HΔd_eq Hcross_ge
                    Hne Htick)
          as [d_w [Hd_w_in [Hd_w_id [HΔ_w_eq_0_w Hcross_w_w]]]].
        (* Convert w to d_id d_w. *)
        rewrite <- Hd_w_id in HΔ_w_eq_0_w, Hcross_w_w.
        rewrite (lookup_stake_eq st_entry (d_id d_w) d_w Hwf Hd_w_in eq_refl)
          in Hcross_w_w.
        rewrite (lookup_stake_eq st_entry (d_id d) d Hwf Hd eq_refl)
          in Hcross_ge.
        assert (Hd_ne_dw : d_id d <> d_id d_w)
          by (rewrite Hd_w_id; exact Hne).
        (* Build d_step, d_w_step ∈ state_at_step n st_entry with matching d_ids. *)
        pose proof (state_at_step_preserves_d_ids order n st_entry Hwf)
          as Hids.
        assert (Hd_in_step :
                  In (d_id d) (map d_id (state_at_step order n st_entry))).
        { rewrite Hids. apply in_map_iff.
          exists d; split; [reflexivity|exact Hd]. }
        apply in_map_iff in Hd_in_step.
        destruct Hd_in_step as [d_step [Hd_step_id Hd_step_in]].
        assert (Hd_w_in_step :
                  In (d_id d_w) (map d_id (state_at_step order n st_entry))).
        { rewrite Hids. apply in_map_iff.
          exists d_w; split; [reflexivity|exact Hd_w_in]. }
        apply in_map_iff in Hd_w_in_step.
        destruct Hd_w_in_step as [d_w_step [Hd_w_step_id Hd_w_step_in]].
        (* Both d_step and d_w_step are above threshold at state_at_step n. *)
        assert (Htot_eq :
          total_stake (state_at_step order n st_entry) = total_stake st_entry).
        { apply state_at_step_preserves_total_stake; auto. }
        assert (Hd_step_ge :
          d_credit d_step + d_stake d_step >=
          total_stake (state_at_step order n st_entry)).
        { rewrite Htot_eq.
          pose proof (lookup_credit_eq (state_at_step order n st_entry)
                                        (d_id d_step) d_step
                                        Hwf_n Hd_step_in eq_refl) as Hlc.
          rewrite <- Hlc, Hd_step_id.
          rewrite (lookup_credit_via_delta n st_entry d Hwf Hd Hclean).
          rewrite HΔd_eq.
          pose proof (lookup_stake_eq (state_at_step order n st_entry)
                                       (d_id d_step) d_step
                                       Hwf_n Hd_step_in eq_refl) as Hls.
          rewrite <- Hls, Hd_step_id.
          rewrite (lookup_stake_state_at_step order n st_entry (d_id d) Hwf).
          rewrite (lookup_stake_eq st_entry (d_id d) d Hwf Hd eq_refl).
          lia. }
        assert (Hd_w_step_ge :
          d_credit d_w_step + d_stake d_w_step >=
          total_stake (state_at_step order n st_entry)).
        { rewrite Htot_eq.
          pose proof (lookup_credit_eq (state_at_step order n st_entry)
                                        (d_id d_w_step) d_w_step
                                        Hwf_n Hd_w_step_in eq_refl) as Hlc.
          rewrite <- Hlc, Hd_w_step_id.
          rewrite (lookup_credit_via_delta n st_entry d_w Hwf Hd_w_in Hclean).
          rewrite HΔ_w_eq_0_w.
          pose proof (lookup_stake_eq (state_at_step order n st_entry)
                                       (d_id d_w_step) d_w_step
                                       Hwf_n Hd_w_step_in eq_refl) as Hls.
          rewrite <- Hls, Hd_w_step_id.
          rewrite (lookup_stake_state_at_step order n st_entry (d_id d_w) Hwf).
          rewrite (lookup_stake_eq st_entry (d_id d_w) d_w Hwf Hd_w_in eq_refl).
          lia. }
        (* Apply at_most_one_above_threshold at state_at_step n. *)
        pose proof (Hone d_step d_w_step Hd_step_in Hd_w_step_in
                         Hd_step_ge Hd_w_step_ge) as Hid_eq.
        rewrite Hd_step_id, Hd_w_step_id in Hid_eq.
        contradiction.
Qed.

(* === § 11.4 — main implication theorem ================================ *)

(** Phase 11 headline.  [at_most_one_above_threshold_globally] implies
    [at_most_zero_case_T_globally] axiomfree, uniformly in D, without
    [no_zero_stakes_at].  Induction on n with base case via
    [delta_d_clean_genesis] and step case via § 11.3. *)
Theorem at_most_zero_case_T_globally_via_threshold :
  forall st_entry,
    wf_state st_entry ->
    (forall d, In d st_entry -> d_credit d = 0) ->
    at_most_one_above_threshold_globally st_entry ->
    at_most_zero_case_T_globally st_entry.
Proof.
  intros st_entry Hwf Hclean Hone.
  unfold at_most_zero_case_T_globally.
  assert (Hge : forall n, delta_d_ge_0_at n st_entry).
  { induction n as [|k IH].
    - intros d _. rewrite delta_d_clean_genesis. lia.
    - apply (delta_d_ge_0_succ_via_threshold k st_entry Hwf Hclean IH).
      apply Hone. }
  intros n d Hd. apply (Hge n d Hd).
Qed.

(* === § 11.5 — Phase 10 variant consuming the threshold predicate ====== *)

(** Closed-form variant of Phase 10 [credit_bound_discharged] taking
    [at_most_one_above_threshold_globally] directly.  Pure composition
    of Phase 11.4 with Phase 10. *)
Theorem credit_bound_discharged_via_threshold :
  forall st_entry,
    is_valid_cycle_entry order st_entry ->
    (forall d, In d st_entry -> d_credit d = 0) ->
    at_most_one_above_threshold_globally st_entry ->
    forall st,
      reachable_in_cycle order st_entry st ->
      credit_bound_inv st.
Proof.
  intros st_entry Hentry Hclean Hone st Hreach.
  assert (Hwf : wf_state st_entry)
    by (eapply is_valid_cycle_entry_wf; eassumption).
  apply (credit_bound_discharged st_entry Hentry Hclean
           (at_most_zero_case_T_globally_via_threshold
              st_entry Hwf Hclean Hone)
           st Hreach).
Qed.

(* =========================================================================
   PHASE 12 — Reverse direction: [at_most_zero] ⟹ [at_most_one]
                                                              [cont. 44]

   Phase 11.4 established [at_most_one_above_threshold_globally] ⟹
   [at_most_zero_case_T_globally] axiomfree.  Phase 12 establishes the
   converse axiomfree, completing the iff.  Result: the two
   research-grade Hypothesis surfaces (Phase 9's
   [at_most_zero_case_T_globally] and Phase 11's
   [at_most_one_above_threshold_globally]) are STRICTLY EQUIVALENT
   axiomfree from clean genesis.

   Proof strategy.  Take two delegates d1, d2 ∈ state_at_step n
   with [c + s ≥ S0] each and [d_id d1 ≠ d_id d2].  Bridge to
   [d1_orig], [d2_orig ∈ st_entry] via [state_at_step_preserves_d_ids].
   Under [at_most_zero] ([Δ ≥ 0]) + [delta_d_upper_bound] ([Δ ≤ 1]) +
   [r_residue_bound] (r ∈ [0, S0)) + [d_stake_le_total] (s ≤ S0),
   force [Δ_orig_i = 0] for both (since [Δ = 1] would need
   [r + s ≥ 2·S0] which is algebraically impossible).  At [Δ = 0],
   [c + s ≥ S0] gives cross [r + s ≥ S0].  The tick winner is unique
   ([tick_some_on_wf]); at most one of [d1_orig, d2_orig] is the
   winner.  The non-winner satisfies [delta_d (S n) = 0 + 0 -
   floor_jump n = -1] via [delta_d_succ_recurrence] +
   [floor_jump_one_iff], contradicting [at_most_zero] applied to
   step (S n).

   Architecture:
     - § 12.1 [at_most_zero_case_T_globally_implies_at_most_one] —
                main reverse-direction theorem.
     - § 12.2 [at_most_one_above_threshold_globally_iff_at_most_zero] —
                iff corollary combining Phase 11.4 + § 12.1.

   Audit interpretation.  Cont. 44 introduced Phase 11 as an
   alternative Hypothesis surface for [credit_bound_discharged].
   Phase 12 confirms that the choice is purely a presentation
   choice: the two surfaces have identical formal strength under
   clean genesis + wf.  A future axiomfree closure of either one
   axiomfree-discharges the other for free. *)

(* === § 12.1 — Reverse direction theorem =============================== *)

(** [at_most_zero_case_T_globally] implies [at_most_one_above_threshold_
    globally] axiomfree.  Uniform in D, no [no_zero_stakes_at], no
    [max_stake_third_bound] (the algebraic step [Δ = 1 → r + s ≥ 2·S0]
    impossible already from r < S0 + s ≤ S0). *)
Theorem at_most_zero_case_T_globally_implies_at_most_one :
  forall st_entry,
    wf_state st_entry ->
    (forall d, In d st_entry -> d_credit d = 0) ->
    at_most_zero_case_T_globally st_entry ->
    at_most_one_above_threshold_globally st_entry.
Proof.
  intros st_entry Hwf Hclean Hno_T n.
  unfold at_most_one_above_threshold.
  intros d1 d2 Hd1_in Hd2_in Hd1_ge Hd2_ge.
  destruct (Nat.eq_dec (d_id d1) (d_id d2)) as [Heq|Hne]; [exact Heq|exfalso].
  pose proof Hwf as Hwf'. destruct Hwf' as [Hstk_all [Hnd_all Hpos]].
  rewrite Forall_forall in Hstk_all.
  assert (Hwf_n : wf_state (state_at_step order n st_entry))
    by (apply state_at_step_preserves_wf; auto).
  pose proof (state_at_step_preserves_d_ids order n st_entry Hwf) as Hids.
  assert (Htot_eq :
    total_stake (state_at_step order n st_entry) = total_stake st_entry).
  { apply state_at_step_preserves_total_stake; auto. }
  (* Bridge d1, d2 ∈ state_at_step to d1_orig, d2_orig ∈ st_entry. *)
  assert (Hd1_id_in : In (d_id d1) (map d_id st_entry)).
  { rewrite <- Hids. apply in_map_iff.
    exists d1; split; [reflexivity|exact Hd1_in]. }
  apply in_map_iff in Hd1_id_in.
  destruct Hd1_id_in as [d1_orig [Hd1_orig_id Hd1_orig_in]].
  assert (Hd2_id_in : In (d_id d2) (map d_id st_entry)).
  { rewrite <- Hids. apply in_map_iff.
    exists d2; split; [reflexivity|exact Hd2_in]. }
  apply in_map_iff in Hd2_id_in.
  destruct Hd2_id_in as [d2_orig [Hd2_orig_id Hd2_orig_in]].
  assert (Hne_orig : d_id d1_orig <> d_id d2_orig)
    by (rewrite Hd1_orig_id, Hd2_orig_id; exact Hne).
  (* Translate Hd1_ge to [r + s - Δ·S0 ≥ S0] form for d1_orig. *)
  assert (Hge_orig_1 :
    r_residue n st_entry (d_id d1_orig) + d_stake d1_orig
    - delta_d n st_entry (d_id d1_orig) * total_stake st_entry
    >= total_stake st_entry).
  { rewrite Htot_eq in Hd1_ge.
    pose proof (lookup_credit_eq (state_at_step order n st_entry)
                                  (d_id d1) d1
                                  Hwf_n Hd1_in eq_refl) as Hlc1.
    pose proof (lookup_stake_eq (state_at_step order n st_entry)
                                 (d_id d1) d1
                                 Hwf_n Hd1_in eq_refl) as Hls1.
    rewrite <- Hlc1, <- Hls1 in Hd1_ge.
    rewrite <- Hd1_orig_id in Hd1_ge.
    rewrite (lookup_credit_via_delta n st_entry d1_orig Hwf Hd1_orig_in Hclean)
      in Hd1_ge.
    rewrite (lookup_stake_state_at_step order n st_entry (d_id d1_orig) Hwf)
      in Hd1_ge.
    rewrite (lookup_stake_eq st_entry (d_id d1_orig) d1_orig
                              Hwf Hd1_orig_in eq_refl)
      in Hd1_ge.
    lia. }
  assert (Hge_orig_2 :
    r_residue n st_entry (d_id d2_orig) + d_stake d2_orig
    - delta_d n st_entry (d_id d2_orig) * total_stake st_entry
    >= total_stake st_entry).
  { rewrite Htot_eq in Hd2_ge.
    pose proof (lookup_credit_eq (state_at_step order n st_entry)
                                  (d_id d2) d2
                                  Hwf_n Hd2_in eq_refl) as Hlc2.
    pose proof (lookup_stake_eq (state_at_step order n st_entry)
                                 (d_id d2) d2
                                 Hwf_n Hd2_in eq_refl) as Hls2.
    rewrite <- Hlc2, <- Hls2 in Hd2_ge.
    rewrite <- Hd2_orig_id in Hd2_ge.
    rewrite (lookup_credit_via_delta n st_entry d2_orig Hwf Hd2_orig_in Hclean)
      in Hd2_ge.
    rewrite (lookup_stake_state_at_step order n st_entry (d_id d2_orig) Hwf)
      in Hd2_ge.
    rewrite (lookup_stake_eq st_entry (d_id d2_orig) d2_orig
                              Hwf Hd2_orig_in eq_refl)
      in Hd2_ge.
    lia. }
  (* Force Δ_d1_orig(n) = 0 via at_most_zero + delta_d_upper_bound + r < S0 + s ≤ S0. *)
  pose proof (Hno_T n d1_orig Hd1_orig_in) as HΔ_1_ge.
  pose proof (delta_d_upper_bound n st_entry Hwf Hclean d1_orig Hd1_orig_in)
    as HΔ_1_le.
  pose proof (r_residue_bound n st_entry (d_id d1_orig) Hpos) as Hr_1.
  pose proof (d_stake_le_total st_entry d1_orig Hwf Hd1_orig_in) as Hs_1_le.
  pose proof (Hstk_all d1_orig Hd1_orig_in) as Hs_1_nn.
  assert (HΔ_1_eq : delta_d n st_entry (d_id d1_orig) = 0) by nia.
  pose proof (Hno_T n d2_orig Hd2_orig_in) as HΔ_2_ge.
  pose proof (delta_d_upper_bound n st_entry Hwf Hclean d2_orig Hd2_orig_in)
    as HΔ_2_le.
  pose proof (r_residue_bound n st_entry (d_id d2_orig) Hpos) as Hr_2.
  pose proof (d_stake_le_total st_entry d2_orig Hwf Hd2_orig_in) as Hs_2_le.
  pose proof (Hstk_all d2_orig Hd2_orig_in) as Hs_2_nn.
  assert (HΔ_2_eq : delta_d n st_entry (d_id d2_orig) = 0) by nia.
  (* Cross at both. *)
  assert (Hcross_1 :
    r_residue n st_entry (d_id d1_orig) + d_stake d1_orig
    >= total_stake st_entry) by (rewrite HΔ_1_eq in Hge_orig_1; lia).
  assert (Hcross_2 :
    r_residue n st_entry (d_id d2_orig) + d_stake d2_orig
    >= total_stake st_entry) by (rewrite HΔ_2_eq in Hge_orig_2; lia).
  (* Get tick winner. *)
  destruct (tick_some_on_wf order (state_at_step order n st_entry) Hwf_n)
    as [w [st_next Htick]].
  (* At most one of d1_orig, d2_orig is the winner. *)
  destruct (Nat.eq_dec (d_id d1_orig) w) as [Heq_w1|Hne_w1].
  - (* d1_orig is the winner ⟹ d2_orig is non-winner. *)
    assert (Hne_w2 : d_id d2_orig <> w)
      by (rewrite <- Heq_w1; congruence).
    (* Compute Δ_d2_orig(n+1) = -1. *)
    pose proof (lookup_stake_in_range st_entry d2_orig Hwf Hd2_orig_in)
      as Hs_2_range.
    pose proof (floor_jump_one_iff n st_entry (d_id d2_orig) Hpos Hs_2_range)
      as Hfj_iff_2.
    rewrite (lookup_stake_eq st_entry (d_id d2_orig) d2_orig Hwf Hd2_orig_in eq_refl)
      in Hfj_iff_2.
    assert (Hfj_2 : floor_jump n st_entry (d_id d2_orig) = 1)
      by (apply Hfj_iff_2; exact Hcross_2).
    pose proof (delta_d_succ_recurrence n st_entry w st_next (d_id d2_orig)
                                          Hwf Htick) as Hrec.
    destruct (Nat.eq_dec (d_id d2_orig) w) as [Heq|_]; [contradiction|].
    rewrite HΔ_2_eq, Hfj_2 in Hrec.
    pose proof (Hno_T (S n) d2_orig Hd2_orig_in) as HΔ_2_ge_Sn. lia.
  - (* d1_orig is a non-winner. *)
    pose proof (lookup_stake_in_range st_entry d1_orig Hwf Hd1_orig_in)
      as Hs_1_range.
    pose proof (floor_jump_one_iff n st_entry (d_id d1_orig) Hpos Hs_1_range)
      as Hfj_iff_1.
    rewrite (lookup_stake_eq st_entry (d_id d1_orig) d1_orig Hwf Hd1_orig_in eq_refl)
      in Hfj_iff_1.
    assert (Hfj_1 : floor_jump n st_entry (d_id d1_orig) = 1)
      by (apply Hfj_iff_1; exact Hcross_1).
    pose proof (delta_d_succ_recurrence n st_entry w st_next (d_id d1_orig)
                                          Hwf Htick) as Hrec.
    destruct (Nat.eq_dec (d_id d1_orig) w) as [Heq|_]; [contradiction|].
    rewrite HΔ_1_eq, Hfj_1 in Hrec.
    pose proof (Hno_T (S n) d1_orig Hd1_orig_in) as HΔ_1_ge_Sn. lia.
Qed.

(* === § 12.2 — Iff corollary =========================================== *)

(** The two research-grade Hypothesis surfaces are strictly equivalent
    axiomfree under clean genesis + wf.  Audit consequence: choosing
    Phase 9's [at_most_zero_case_T_globally] vs Phase 11's
    [at_most_one_above_threshold_globally] is a presentation choice;
    formal closure cost is identical. *)
Theorem at_most_one_above_threshold_globally_iff_at_most_zero_case_T :
  forall st_entry,
    wf_state st_entry ->
    (forall d, In d st_entry -> d_credit d = 0) ->
    (at_most_one_above_threshold_globally st_entry
     <-> at_most_zero_case_T_globally st_entry).
Proof.
  intros st_entry Hwf Hclean. split.
  - apply at_most_zero_case_T_globally_via_threshold; auto.
  - apply at_most_zero_case_T_globally_implies_at_most_one; auto.
Qed.

End DeltaInv.
