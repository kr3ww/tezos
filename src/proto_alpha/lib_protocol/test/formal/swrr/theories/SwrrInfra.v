(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Per-delegate axiomfree infrastructure for the DeltaInv proof chain.

    HISTORY.  This file was originally introduced as the Φ_A (credit range
    Lyapunov) bound proof — a parallel chain to credit_bound via
      Φ_A(st) := max_d (d_credit d) − min_d (d_credit d)
    avoiding the F-02 (α, α) case-A reachability conjecture.  The full
    Σc² Option B Lyapunov chain landed cont. 18-22 (2026-05-23) gated on
    Section Hypothesis [sigma_csq_sublevel_set] (per-tick sub-level-set
    for Σc² at threshold ½·S0²).  Empirical refutation of that Hypothesis
    (R-02, 3561 violations in per-tick conditional sweep, see
    findings/DIVERGENCE_FINDINGS.md §R-02) killed the chain.  Cleanup
    landed 2026-05-25 cont. 44.

    Post-cleanup CONTENT.  The file now contains only the per-delegate
    axiomfree primitives needed by DeltaInv.v (and downstream theorems):

    - [total_stake_nonneg], [d_stake_le_total_of_forall],
      [d_stake_le_total]: wf-state stake arithmetic.
    - [not_forall_implies_exists_neg],
      [sum_credits_nonpos_when_all_nonpos],
      [sum_credits_pos_implies_exists_pos]: sum_credits sign existence
      lemmas (used by winner_credit_plus_stake_pos).
    - [winner_credit_plus_stake_pos]: the key pre-tick lemma showing
      c_w + s_w > 0 at the tick winner under sum_credits = 0 + wf_state.
      Used by DeltaInv § 9.6.1 [credit_strict_lower] to discharge the
      winner branch of the strict c > −S0 induction.
    - [win_count], [win_count_nonneg]: per-delegate Z-valued win count
      via count_occ on winners_at.
    - [lookup_stake_state_at_step]: lookup_stake invariant under n ticks.
    - [lookup_credit_state_at_step_clean]: per-delegate Nemkovych under
      clean genesis (c_d(n) = n·s_d − k_d(n)·S0).  Used by DeltaInv § 1
      [lookup_credit_via_delta] to bridge the win-count formulation to
      the bracket-style credit invariant.

    File renamed PhiABound.v → SwrrInfra.v on 2026-05-25 cont. 44 to
    reflect the post-cleanup content (per-delegate infrastructure, no
    longer Φ_A-specific). *)

Require Import SwrrSpec.SwrrSpec.
From Stdlib Require Import ZArith List Bool Lia.
Import ListNotations.

Open Scope Z_scope.

Section SwrrInfra.

(* === Section variables (mirroring SwrrSpec's) ===

   We re-introduce the section variables so that [tick] (which is
   parameterised over [order] post-End-SWRRSpec) can be invoked here
   with our local [order]. *)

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

(* === Helper for sign existence === *)

(* Constructive: ¬Forall P l ⟹ ∃ x ∈ l, ¬ P x, when P is decidable. *)
Lemma not_forall_implies_exists_neg :
  forall (P : delegate_state -> Prop) (l : state),
  (forall x : delegate_state, {P x} + {~ P x}) ->
  ~ Forall P l -> Exists (fun x => ~ P x) l.
Proof.
  intros P l Pdec Hnf.
  induction l as [|x rest IH].
  - exfalso. apply Hnf. constructor.
  - destruct (Pdec x) as [HPx|HnPx].
    + apply Exists_cons_tl. apply IH. intros Hf. apply Hnf. constructor; assumption.
    + apply Exists_cons_hd. exact HnPx.
Qed.


(* Σc² Lyapunov machinery (max_c, min_c, phi_a, c_squared, sum_csquared,
   sum_sq_stakes, sum_cross_cs) + their ~30 helper lemmas removed
   2026-05-25 cont. 44 cleanup + StrideInv retirement.  All orphan after
   R-02 refutation of [sigma_csq_sublevel_set] and subsequent retirement
   of the StrideInv chain.  See findings/DIVERGENCE_FINDINGS.md §R-02 +
   §F-05 for the refutation/retirement records. *)

(** Sum of nonneg-stake list is nonneg. *)
Lemma total_stake_nonneg : forall st,
  Forall (fun d => 0 <= d_stake d) st -> 0 <= total_stake st.
Proof.
  induction st as [|d rest IH]; intros Hall; [reflexivity|].
  rewrite total_stake_cons.
  apply Forall_cons_iff in Hall. destruct Hall as [Hd Hrest].
  specialize (IH Hrest). lia.
Qed.

(** Each individual stake is ≤ the total stake, when all stakes are nonneg. *)
Lemma d_stake_le_total_of_forall : forall st d,
  Forall (fun d' => 0 <= d_stake d') st ->
  In d st -> d_stake d <= total_stake st.
Proof.
  induction st as [|d0 rest IH]; intros d Hall Hin; [inversion Hin|].
  rewrite total_stake_cons.
  apply Forall_cons_iff in Hall. destruct Hall as [Hd0 Hrest].
  destruct Hin as [->|Hin].
  - pose proof (total_stake_nonneg rest Hrest). lia.
  - specialize (IH d Hrest Hin). lia.
Qed.

(** Specialised form from [wf_state]. *)
Lemma d_stake_le_total : forall st d,
  wf_state st -> In d st -> d_stake d <= total_stake st.
Proof.
  intros st d [Hall _] Hin. apply (d_stake_le_total_of_forall st d Hall Hin).
Qed.

(* === Winner-credit-plus-stake lower bound ===

   The winner of a tick is the argmax of c + s on [credit_increment st].
   Under sum_credits st = 0 and wf_state st, we have
     Σ (c + s) = sum_credits + total_stake = total_stake > 0
   so at least one delegate has c + s > 0.  By argmax, the winner does too. *)

(** Sum of credits is ≤ 0 when every credit is ≤ 0. *)
Lemma sum_credits_nonpos_when_all_nonpos : forall st,
  Forall (fun d => d_credit d <= 0) st ->
  sum_credits st <= 0.
Proof.
  induction st as [|d rest IH]; intros Hall; [reflexivity|].
  rewrite sum_credits_cons.
  apply Forall_cons_iff in Hall. destruct Hall as [Hd Hrest].
  specialize (IH Hrest). lia.
Qed.

(** Contrapositive: sum > 0 implies some delegate has strictly positive credit. *)
Lemma sum_credits_pos_implies_exists_pos : forall st,
  sum_credits st > 0 -> exists d, In d st /\ 0 < d_credit d.
Proof.
  intros st Hsum.
  destruct (Forall_dec (fun d => d_credit d <= 0)
              (fun d => Z_le_dec (d_credit d) 0) st) as [Hall|Hnall].
  - pose proof (sum_credits_nonpos_when_all_nonpos st Hall). lia.
  - assert (Hex : Exists (fun d => ~ d_credit d <= 0) st).
    { apply not_forall_implies_exists_neg; [|exact Hnall].
      intros x. apply Z_le_dec. }
    apply Exists_exists in Hex. destruct Hex as [d [Hin Hno]].
    exists d. split; [exact Hin|lia].
Qed.

(** The winner of a tick has c_w + s_w > 0 (strictly), under wf_state +
    sum_credits = 0.  This is the lower bound needed to drop the
    -2·S0·(c_w + s_w) term in the per-tick Σc² jump bound. *)
Lemma winner_credit_plus_stake_pos : forall st w st',
  wf_state st ->
  sum_credits st = 0 ->
  tick order st = Some (w, st') ->
  exists d_w, In d_w st /\ d_id d_w = w /\ 0 < d_credit d_w + d_stake d_w.
Proof.
  intros st w st' Hwf Hsum Htick.
  unfold tick in Htick.
  destruct (pick_winner order (credit_increment st)) as [winner|] eqn:Hpw;
    [|discriminate].
  injection Htick as <- <-.
  (* Σ d_credit (credit_increment st) = sum_credits st + total_stake st > 0. *)
  pose proof (credit_increment_sum_credits st) as Hci_sum.
  destruct Hwf as [Hstk [Hnd Hts]].
  assert (Hci_pos : sum_credits (credit_increment st) > 0) by lia.
  destruct (sum_credits_pos_implies_exists_pos _ Hci_pos) as [d' [Hd'_in Hd'_pos]].
  destruct (pick_winner_max order _ _ Hpw d' Hd'_in)
    as [d_w_inc [Hd_w_in [Hd_w_id Hle]]].
  (* d_w_inc lives in credit_increment st; lift back to the original
     delegate in st via [in_map_iff]. *)
  unfold credit_increment in Hd_w_in.
  apply in_map_iff in Hd_w_in.
  destruct Hd_w_in as [d_w_orig [Hd_eq Hd_orig_in]].
  exists d_w_orig.
  split; [exact Hd_orig_in|].
  rewrite <- Hd_eq in Hd_w_id, Hle. cbn in Hd_w_id, Hle.
  split; [exact Hd_w_id|lia].
Qed.

(* =========================================================================
   Cleanup history (2026-05-25 cont. 44).

   The [sigma_csq_sublevel_set] Section Hypothesis (R-02; empirically
   refuted) and its full Σc² Option B chain (sum_csquared_*, sum_sq_stakes_*,
   sum_cross_cs_*, tick_sum_csquared_jump_bound, phi_a_bound,
   credit_bound_via_phi_a, P1_proportionality_via_phi_a) was REMOVED as
   dead code per cont. 41 deferred-cleanup note.  See findings/
   DIVERGENCE_FINDINGS.md §R-02.

   Following StrideInv.v retirement (also cont. 44), the orphan helpers
   max_c / min_c / phi_a / c_squared / sum_csquared / sum_sq_stakes /
   sum_cross_cs / stake_weighted_wins and their ~30 supporting lemmas
   were also REMOVED.  The file (renamed SwrrInfra.v) is now strictly
   the per-delegate
   axiomfree infrastructure required by DeltaInv.v (wf-state arithmetic
   primitives, sum_credits existence lemmas, winner_credit_plus_stake_pos,
   win_count, lookup_stake_state_at_step, lookup_credit_state_at_step_clean).
   ========================================================================= *)

(* =========================================================================
   § Per-delegate infrastructure: win_count + lookup_stake_state_at_step +
   lookup_credit_state_at_step_clean.
   ========================================================================= *)

(** A1.1 — Per-delegate win count.  Sugar for
    [count_occ Nat.eq_dec (winners_at order n st) i], lifted to Z so that
    stake-weighted sums type-check uniformly with the existing [Z]-valued
    [stake_weighted_wins]. *)
Definition win_count (n : nat) (st : state) (i : delegate) : Z :=
  Z.of_nat (count_occ Nat.eq_dec (winners_at order n st) i).

Lemma win_count_nonneg : forall n st i,
  0 <= win_count n st i.
Proof. intros. unfold win_count. lia. Qed.

(** A1.2 — [lookup_stake] is invariant across n ticks (each tick preserves
    every delegate's stake; iterate). *)
Lemma lookup_stake_state_at_step : forall n st i,
  wf_state st ->
  lookup_stake (state_at_step order n st) i = lookup_stake st i.
Proof.
  induction n as [|k IH]; intros st i Hwf; [reflexivity|].
  cbn [state_at_step].
  destruct (tick order st) as [[w st']|] eqn:Htick.
  - assert (Hwf' : wf_state st') by (eapply tick_preserves_wf; eauto).
    rewrite (IH st' i Hwf').
    eapply lookup_stake_tick; eauto.
  - exfalso. destruct (tick_some_on_wf order _ Hwf) as [w' [st'' Hsome]].
    rewrite Htick in Hsome. discriminate.
Qed.

(** A1.3 — Per-delegate credit-evolution under clean genesis.  Specialises
    [nemkovych_structural_relation] using c_d(entry) = 0; rewrites
    lookups in terms of the entry record's fields.  Closed-form:

        c_d(state_at_step n st_entry) = n · s_d − k_d(n) · S0

    where k_d(n) = [win_count n st_entry (d_id d)] and S0 = total_stake. *)
Lemma lookup_credit_state_at_step_clean :
  forall n st_entry d,
  wf_state st_entry ->
  In d st_entry ->
  (forall d', In d' st_entry -> d_credit d' = 0) ->
  lookup_credit (state_at_step order n st_entry) (d_id d)
  = Z.of_nat n * d_stake d
    - win_count n st_entry (d_id d) * total_stake st_entry.
Proof.
  intros n st_entry d Hwf Hin Hclean.
  pose proof (nemkovych_structural_relation order n st_entry (d_id d) Hwf) as Hnem.
  rewrite (lookup_credit_eq _ _ _ Hwf Hin eq_refl) in Hnem.
  rewrite (lookup_stake_eq _ _ _ Hwf Hin eq_refl) in Hnem.
  rewrite (Hclean d Hin) in Hnem.
  unfold win_count. lia.
Qed.

End SwrrInfra.
