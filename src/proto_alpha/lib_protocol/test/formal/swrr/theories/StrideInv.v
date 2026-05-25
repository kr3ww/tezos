(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** * Stride-INV — Waldspurger pairwise relative bound on SWRR

    The Waldspurger & Weihl 1995 stride-scheduling pairwise relative
    error bound `|k_i·t_j − k_j·t_i| ≤ t_i + t_j` becomes, in SWRR
    coordinates via Nemkovych
        c_d(n) = c_entry_d + n · s_d − k_d(n) · S0,
    the state-level predicate

        stride_inv(st) := forall i j in st,
          |c_i · s_j − c_j · s_i| <= S0 · (s_i + s_j).

    This is a structural invariant of stride-style proportional-share
    schedulers, sketched in F-05 of [findings/DIVERGENCE_FINDINGS.md]
    as a candidate axiom-free replacement for the R-02-refuted
    Σc²-Lyapunov chain in [PhiABound.v].

    Empirical pre-validation (2026-05-23, see
    [experiments/a2_sweep/stride_inv_screen.ml]):

        S0 ∈ [3, 100], D ∈ [2, 12], 5 tiebreaks (incl. proto-style),
        5·S0 ticks per trajectory, per-tick check
      = 44684 partitions × 5 tiebreaks = 223420 trajectories
      = 65 831 970 tick checks, 0 violations.

    Yields a NON-STRICT, D-dependent bound
        |c_d| <= (D−2) · s_d + S0
    which under [max_stake_third_bound] is bounded by
        |c_d| <= (D+1) · S0 / 3
    (matching the dead Option B chain's constant for D = 5).
    Does NOT yield the strict `|c_d| < S0` of the production
    [credit_bound] chain; that remains gated on the F-02 closure.

    This file lands:
      * the predicate [stride_inv];
      * the clean-genesis base case [stride_inv_clean_genesis] (Qed);
      * small algebraic helpers reused by the preservation argument;
      * the per-tick preservation argument SKETCH in a comment block.

    Preservation, the corollary credit bound, and the parallel P1 are
    follow-on sessions (estimated 200–400 LoC of axiom-free Rocq per
    F-05's path 1 cost projection). *)

From Coq Require Import Arith List ZArith Lia.

Import ListNotations.

From SwrrSpec Require Import SwrrSpec.

Local Open Scope Z_scope.

Section StrideInv.

(* === Section variables (mirroring [SwrrSpec.v] / [PhiABound.v]) =========
   [tick] and the spec lemmas are parameterised over a tiebreak order
   that gets re-introduced here so we can compose with both. *)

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

(* === Section Hypothesis: credit_bound on valid cycle entries ============

   Research-grade Section Hypothesis: every state reachable through
   [is_valid_cycle_entry] satisfies the strict per-delegate credit bound
   [|c_d| < S0].

   Logically equivalent to [SwrrSpec.credit_bound] (a uniform-D Section
   Hypothesis post-2026-05-24 cont. 41, replacing the prior W1/W2-
   narrowed [alpha_alpha_caseA_combinatorial_narrow]; see DIVERGENCE_
   FINDINGS.md §F-02).  Stated here as a single short Hypothesis rather
   than reusing the SwrrSpec form so this file can discharge
   [stride_inv_winner_loser_residual] axiom-free without depending on
   the full SwrrSpec wire-up.

   Effect on Hypothesis surface (2026-05-23 cont. 20):
     - Before: F-05 [stride_inv_winner_loser_residual] is a Section
       Hypothesis in this file, gated on [is_valid_cycle_entry].
     - After: [stride_inv_winner_loser_residual] is a Lemma proven from
       this credit-bound Hypothesis + argmax + [max_stake_third_bound] +
       [s_j < s_w].  The named F-05 Hypothesis is absorbed into the same
       equivalence class as F-02 (i.e., follows from credit_bound).

   The reachability-keyed [is_valid_cycle_entry] premise is REQUIRED:
   without reachability, the LP refutation at D = 7, S0 = 21, stakes
   [6;6;5;1;1;1;1], credits [20;4;0;25;-17;-17;-15] satisfies the
   algebraic premises but violates the strict credit bound on the
   loser (|c_j| = 25 > 21 = S0), so it is excluded by this
   Hypothesis. *)
Hypothesis stride_inv_credit_bound :
  forall st,
    is_valid_cycle_entry order st ->
    credit_bound_inv st.

(* === Predicate ========================================================== *)

(** Pairwise relative-credit bound: for every pair of delegates [d1],
    [d2] in [st], the absolute value of the cross-product
    [c_1·s_2 − c_2·s_1] is bounded by [S0·(s_1 + s_2)].

    Note: the pair is unordered — the predicate is symmetric in [d1]
    and [d2] because [|x| = |−x|] and [s_1 + s_2 = s_2 + s_1].

    Note: the predicate is reflexively true at [d1 = d2]: the
    cross-product vanishes and [S0·(s_d + s_d)] is nonnegative under
    [wf_state]. *)
Definition stride_inv (st : state) : Prop :=
  let S0 := total_stake st in
  forall d1 d2,
    In d1 st -> In d2 st ->
    Z.abs (d_credit d1 * d_stake d2 - d_credit d2 * d_stake d1)
      <= S0 * (d_stake d1 + d_stake d2).

(* === Small algebraic helpers ============================================ *)

(** [d_stake] is nonneg under [wf_state] — restatement of
    [PhiABound.wf_state_stakes_nonneg] localised to this file's
    section context. *)
Lemma stride_inv_stake_nonneg : forall st d,
  wf_state st -> In d st -> 0 <= d_stake d.
Proof.
  intros st d Hwf Hd.
  destruct Hwf as [Hforall _].
  rewrite Forall_forall in Hforall.
  apply Hforall; auto.
Qed.

(** [total_stake] is nonneg under [wf_state] (strict positivity holds
    too, but nonneg suffices for the algebraic inequalities here). *)
Lemma stride_inv_total_nonneg : forall st,
  wf_state st -> 0 <= total_stake st.
Proof.
  intros st [_ [_ Hpos]]. lia.
Qed.

(* === Clean-genesis base case =========================================== *)

(** All credits zero ⟹ stride_inv trivially. *)
Lemma stride_inv_clean_genesis : forall st,
  wf_state st ->
  (forall d, In d st -> d_credit d = 0) ->
  stride_inv st.
Proof.
  intros st Hwf Hc0 d1 d2 H1 H2.
  rewrite (Hc0 _ H1), (Hc0 _ H2).
  (* LHS = |0·s_2 − 0·s_1| = 0 *)
  replace (0 * d_stake d2 - 0 * d_stake d1) with 0 by ring.
  rewrite Z.abs_0.
  (* RHS = S0 · (s_1 + s_2) >= 0 *)
  apply Z.mul_nonneg_nonneg.
  - apply stride_inv_total_nonneg; auto.
  - assert (Hs1 : 0 <= d_stake d1) by (eapply stride_inv_stake_nonneg; eauto).
    assert (Hs2 : 0 <= d_stake d2) by (eapply stride_inv_stake_nonneg; eauto).
    lia.
Qed.

(** Specialisation: [is_valid_cycle_entry] holds on a state whose
    [clean_genesis] constructor witnesses [stride_inv].  This is the
    entry point for the eventual [stride_inv_at_state_at_step] forward
    induction. *)
Lemma stride_inv_from_clean_genesis_constructor :
  forall st,
    wf_state st ->
    stake_multiplicity_bound st ->
    (forall d, In d st -> d_credit d = 0) ->
    stride_inv st.
Proof.
  intros st Hwf _ Hc0.
  apply stride_inv_clean_genesis; auto.
Qed.

(* === Credit-increment preservation ===================================== *)

(** Element-level inversion: every member of [credit_increment st] is the
    image of some [d_old] in [st] with bumped credit and unchanged
    [d_id] / [d_stake]. *)
Lemma in_credit_increment : forall st d_inc,
  In d_inc (credit_increment st) ->
  exists d_old,
    In d_old st
    /\ d_id d_inc = d_id d_old
    /\ d_stake d_inc = d_stake d_old
    /\ d_credit d_inc = d_credit d_old + d_stake d_old.
Proof.
  intros st d_inc Hin.
  unfold credit_increment in Hin.
  apply in_map_iff in Hin.
  destruct Hin as [d_old [Heq Hin_old]].
  exists d_old.
  subst d_inc. cbn [d_id d_stake d_credit].
  repeat split; auto.
Qed.

(** [credit_increment] preserves [stride_inv].

    The cross product is invariant under the c_i ⟼ c_i + s_i shift:

      (c_i + s_i) · s_j − (c_j + s_j) · s_i
      = c_i · s_j + s_i · s_j − c_j · s_i − s_j · s_i
      = c_i · s_j − c_j · s_i.

    [total_stake] is preserved by [credit_increment_total_stake]. *)
Lemma stride_inv_credit_increment : forall st,
  stride_inv st -> stride_inv (credit_increment st).
Proof.
  intros st HINV d1 d2 H1 H2.
  apply in_credit_increment in H1 as (d1' & H1in & Hid1 & Hs1 & Hc1).
  apply in_credit_increment in H2 as (d2' & H2in & Hid2 & Hs2 & Hc2).
  (* Rewrite total_stake under credit_increment. *)
  rewrite credit_increment_total_stake.
  (* Apply pre-INV at the original (d1', d2'). *)
  specialize (HINV d1' d2' H1in H2in).
  (* Cross product collapses: (c1+s1)·s2 − (c2+s2)·s1 = c1·s2 − c2·s1. *)
  rewrite Hc1, Hc2, Hs1, Hs2.
  replace ((d_credit d1' + d_stake d1') * d_stake d2'
           - (d_credit d2' + d_stake d2') * d_stake d1')
    with (d_credit d1' * d_stake d2' - d_credit d2' * d_stake d1')
    by ring.
  exact HINV.
Qed.

(* === Loser-loser preservation ========================================== *)

(** Per-tick preservation restricted to pairs of non-winners.

    For any pair (d1, d2) in the post-tick state with [d_id d1 ≠ w] and
    [d_id d2 ≠ w], the stride bound holds.  The proof uses
    [tick_state_correspondence] to expose each d's origin in [st],
    notes that the winner-deduct branch is [0] for non-winners, and
    collapses the cross-product to its pre-credit-increment value
    (same algebra as [stride_inv_credit_increment]).  Total-stake
    preservation by [tick_preserves_total_stake]. *)
Lemma stride_inv_post_tick_loser_loser :
  forall st w st',
    wf_state st ->
    stride_inv st ->
    tick order st = Some (w, st') ->
    forall d1 d2,
      In d1 st' -> In d2 st' ->
      d_id d1 <> w -> d_id d2 <> w ->
      Z.abs (d_credit d1 * d_stake d2 - d_credit d2 * d_stake d1)
        <= total_stake st' * (d_stake d1 + d_stake d2).
Proof.
  intros st w st' Hwf HINV Htick d1 d2 H1 H2 Hnw1 Hnw2.
  pose proof (tick_state_correspondence _ _ _ _ _ Htick H1)
    as (d1' & H1in & Hid1 & Hs1 & Hc1).
  pose proof (tick_state_correspondence _ _ _ _ _ Htick H2)
    as (d2' & H2in & Hid2 & Hs2 & Hc2).
  (* Winner-flag = 0 for both d1 and d2 (since d_id ≠ w). *)
  assert (Hnw1' : (if Nat.eqb (d_id d1') w then total_stake st else 0) = 0).
  { destruct (Nat.eqb (d_id d1') w) eqn:Heq; [|reflexivity].
    apply Nat.eqb_eq in Heq.
    exfalso. apply Hnw1. rewrite Hid1. exact Heq. }
  assert (Hnw2' : (if Nat.eqb (d_id d2') w then total_stake st else 0) = 0).
  { destruct (Nat.eqb (d_id d2') w) eqn:Heq; [|reflexivity].
    apply Nat.eqb_eq in Heq.
    exfalso. apply Hnw2. rewrite Hid2. exact Heq. }
  rewrite Hnw1' in Hc1. rewrite Hnw2' in Hc2.
  (* Replace total_stake st' by total_stake st (preserved by tick). *)
  rewrite (tick_preserves_total_stake _ _ _ _ Htick).
  (* Apply pre-INV at the originals. *)
  specialize (HINV d1' d2' H1in H2in).
  rewrite Hc1, Hc2, Hs1, Hs2.
  replace ((d_credit d1' + d_stake d1' - 0) * d_stake d2'
           - (d_credit d2' + d_stake d2' - 0) * d_stake d1')
    with (d_credit d1' * d_stake d2' - d_credit d2' * d_stake d1')
    by ring.
  exact HINV.
Qed.

(* === Winner-loser preservation: residual Lemma ========================== *)

(** Winner-loser cross-product lower bound, [s_j_o < s_w_o] case.

    For a pair (d_w_o, d_j_o) in the pre-tick state with [d_w_o] the
    tick winner and [d_j_o] a loser of STRICTLY smaller stake, we prove
    the cross-product lower bound

      − S0 · s_w_o  ≤  c_w_o · s_j_o − c_j_o · s_w_o     (Y_pre ≥ −S0·s_w_o)

    Status (2026-05-23 cont. 20): closed as a Lemma from the
    [stride_inv_credit_bound] Section Hypothesis (logically equivalent
    to F-02 via [SwrrSpec.credit_bound]).

    Algebraic crux.  Letting S0 = total_stake st, c_w = d_credit d_w_o,
    s_w = d_stake d_w_o, c_j = d_credit d_j_o, s_j = d_stake d_j_o:

      (argmax) · s_j  ⟹  c_w · s_j ≥ c_j · s_j + s_j² − s_w · s_j
                    ⟹  c_j · s_w − c_w · s_j ≤ (c_j + s_j) · (s_w − s_j).

      (S0 − 1 − c_j) · (s_w − s_j) ≥ 0     [credit_bound on j: c_j ≤ S0 − 1]
      (S0 − 3·s_w)  · s_j        ≥ 0     [max_stake_third on w]
      (s_w − s_j − 1) · s_j      ≥ 0     [s_j < s_w]
      argmax · s_j                ≥ 0     [argmax + s_j ≥ 0]

    Summing these four nonneg products with multipliers 1 each yields a
    Positivstellensatz witness for the goal (degree 2; nia closes).

    Why the [is_valid_cycle_entry] premise is necessary: without
    reachability, the residual is REFUTED by the integer
    counterexample at D = 7, S0 = 21, stakes [6;6;5;1;1;1;1],
    credits [20;4;0;25;-17;-17;-15].  In that state, |c_j| = 25 >
    21 = S0 violates the strict per-delegate credit bound, so the
    state is excluded by [stride_inv_credit_bound].

    Why the bound cannot be closed without the credit-bound chain: the
    axiom-free [credit_bound_via_stride_state] bound
    |c_d| ≤ (D − 2)·s_d + S0 is loose by a factor of D; the LP CE
    family is admitted by it.  Closing the residual axiom-free is
    therefore equivalent to closing F-02, which remains open research. *)
Lemma stride_inv_winner_loser_residual :
  forall (st : state) (w : delegate) (st' : state),
    is_valid_cycle_entry order st ->
    wf_state st ->
    max_stake_third_bound st ->
    sum_credits st = 0 ->
    stride_inv st ->
    tick order st = Some (w, st') ->
    forall (d_w_old d_j_old : delegate_state),
      In d_w_old st ->
      In d_j_old st ->
      d_id d_w_old = w ->
      d_id d_j_old <> w ->
      d_stake d_j_old < d_stake d_w_old ->
      - total_stake st * d_stake d_w_old
        <= d_credit d_w_old * d_stake d_j_old
           - d_credit d_j_old * d_stake d_w_old.
Proof.
  intros st w st' Hvalid Hwf Hmax Hsum HINV Htick
         d_w d_j H_w_in H_j_in H_w_id H_j_id Hsj_lt_sw.
  (* credit_bound on st from the [stride_inv_credit_bound] Hypothesis. *)
  pose proof (stride_inv_credit_bound _ Hvalid) as Hcbi.
  unfold credit_bound_inv in Hcbi.
  rewrite Forall_forall in Hcbi.
  pose proof (Hcbi _ H_w_in) as [Hcw_lo Hcw_hi].
  pose proof (Hcbi _ H_j_in) as [Hcj_lo Hcj_hi].
  (* argmax: c_w + s_w ≥ c_j + s_j (after NoDup unification). *)
  pose proof Hwf as Hwf_orig.
  destruct Hwf as [Hstk [Hnd HS0_pos]].
  pose proof (winner_credit_plus_stake_ge order st w st'
                Hwf_orig Htick d_j H_j_in)
    as (d_w' & Hd_w'_in & Hd_w'_id & Hargmax).
  assert (Hd_w'_eq : d_w' = d_w).
  { apply (nodup_map_d_id_inj st _ _ Hnd Hd_w'_in H_w_in).
    rewrite Hd_w'_id. symmetry. exact H_w_id. }
  subst d_w'.
  (* max_stake_third on the winner. *)
  unfold max_stake_third_bound in Hmax.
  rewrite Forall_forall in Hmax.
  pose proof (Hmax _ H_w_in) as Hmax_w.
  (* Stake nonneg. *)
  rewrite Forall_forall in Hstk.
  pose proof (Hstk _ H_w_in) as Hs_w_nn.
  pose proof (Hstk _ H_j_in) as Hs_j_nn.
  nia.
Qed.

(* === Winner-loser preservation ========================================== *)

(** Per-tick preservation for pairs where exactly one side is the tick
    winner.

    Algebra (with c_w_o, s_w_o, c_j_o, s_j_o the pre-tick credit/stake
    of the winner/loser correspondents in [st], and S0 = total_stake st):

      post-tick X
        = (c_w_o + s_w_o − S0) · s_j_o − (c_j_o + s_j_o) · s_w_o
        = (c_w_o · s_j_o − c_j_o · s_w_o) − S0 · s_j_o
        = Y_pre − S0 · s_j_o.

    Upper bound (axiom-free): Y_pre − S0·s_j_o ≤ S0·(s_w_o + 2·s_j_o)
      ≤ S0·(s_w_o + s_j_o) is FALSE — we need ≤ S0·(s_w_o + s_j_o), so
      target rewritten in bilateral form:
        |Y_pre − S0·s_j_o| ≤ S0·(s_w_o + s_j_o)
      ⟺ −S0·s_w_o ≤ Y_pre ≤ S0·(s_w_o + 2·s_j_o).
      The upper Y_pre ≤ S0·(s_w_o + s_j_o) ≤ S0·(s_w_o + 2·s_j_o)
      follows from pre-INV + s_j_o ≥ 0.

    Lower bound: case-split on s_j_o vs s_w_o.
      (i)  s_j_o ≥ s_w_o (axiom-free):
            Y_pre ≥ (c_w_o + s_w_o) · (s_j_o − s_w_o) ≥ 0 ≥ −S0·s_w_o
            using argmax (c_j_o + s_j_o ≤ c_w_o + s_w_o via
            [winner_credit_plus_stake_ge] + NoDup) and
            c_w_o + s_w_o > 0 ([winner_credit_plus_stake_pos]).
      (ii) s_j_o < s_w_o: invoke [stride_inv_winner_loser_residual]. *)
Lemma stride_inv_post_tick_winner_loser :
  forall st w st',
    is_valid_cycle_entry order st ->
    wf_state st ->
    max_stake_third_bound st ->
    sum_credits st = 0 ->
    stride_inv st ->
    tick order st = Some (w, st') ->
    forall d_w d_j,
      In d_w st' -> In d_j st' ->
      d_id d_w = w -> d_id d_j <> w ->
      Z.abs (d_credit d_w * d_stake d_j - d_credit d_j * d_stake d_w)
        <= total_stake st' * (d_stake d_w + d_stake d_j).
Proof.
  intros st w st' Hvalid Hwf Hmax Hsum HINV Htick d_w d_j Hd_w Hd_j Hid_w Hid_j.
  pose proof (tick_state_correspondence _ _ _ _ _ Htick Hd_w)
    as (d_w_o & H_w_in & H_w_id_eq & H_w_s_eq & H_w_c_eq).
  pose proof (tick_state_correspondence _ _ _ _ _ Htick Hd_j)
    as (d_j_o & H_j_in & H_j_id_eq & H_j_s_eq & H_j_c_eq).
  assert (H_w_old_id : d_id d_w_o = w) by congruence.
  assert (H_j_old_id_ne : d_id d_j_o <> w) by congruence.
  assert (H_eqb_w : Nat.eqb (d_id d_w_o) w = true)
    by (apply Nat.eqb_eq; exact H_w_old_id).
  assert (H_eqb_j : Nat.eqb (d_id d_j_o) w = false)
    by (apply Nat.eqb_neq; exact H_j_old_id_ne).
  rewrite H_eqb_w in H_w_c_eq.
  rewrite H_eqb_j in H_j_c_eq.
  rewrite H_w_c_eq, H_j_c_eq, H_w_s_eq, H_j_s_eq.
  rewrite (tick_preserves_total_stake _ _ _ _ Htick).
  pose proof (HINV d_w_o d_j_o H_w_in H_j_in) as HINV_wj.
  pose proof Hwf as Hwf_orig.
  destruct Hwf as [Hstk_forall [Hnd Htot_pos]].
  pose proof Hstk_forall as Hstk_forall'.
  rewrite Forall_forall in Hstk_forall'.
  pose proof (Hstk_forall' _ H_w_in) as Hs_w_pos.
  pose proof (Hstk_forall' _ H_j_in) as Hs_j_pos.
  pose proof (winner_credit_plus_stake_pos order st w st'
                Hwf_orig Hsum Htick d_w_o H_w_in H_w_old_id) as Hcwo_pos.
  apply Z.abs_le in HINV_wj.
  destruct HINV_wj as [HINV_lo HINV_hi].
  apply Z.abs_le.
  split.
  - (* Lower bound on the post-tick cross product. *)
    destruct (Z_le_dec (d_stake d_w_o) (d_stake d_j_o)) as [Hle | Hgt].
    + (* s_w_o ≤ s_j_o: axiom-free via argmax + winner_credit_plus_stake_pos. *)
      pose proof (winner_credit_plus_stake_ge order st w st'
                    Hwf_orig Htick d_j_o H_j_in)
        as (d_w' & Hd_w'_in & Hd_w'_id & Hd_w'_ge).
      assert (Hd_w'_eq : d_w' = d_w_o).
      { apply (nodup_map_d_id_inj st _ _ Hnd Hd_w'_in H_w_in).
        rewrite Hd_w'_id. symmetry. exact H_w_old_id. }
      subst d_w'.
      nia.
    + (* s_w_o > s_j_o: residual Section Hypothesis. *)
      apply Z.nle_gt in Hgt.
      pose proof (stride_inv_winner_loser_residual st w st'
                    Hvalid Hwf_orig Hmax Hsum HINV Htick
                    d_w_o d_j_o H_w_in H_j_in H_w_old_id H_j_old_id_ne Hgt) as Hres.
      nia.
  - (* Upper bound: pre-INV upper + S0 · s_j_o ≥ 0. *)
    nia.
Qed.

(* === Full per-tick preservation ========================================== *)

(** Per-tick preservation of [stride_inv].

    Combines the three sub-cases:
      - loser-loser ([stride_inv_post_tick_loser_loser], axiom-free);
      - winner-loser ([stride_inv_post_tick_winner_loser], Hypothesis-
        gated on [stride_inv_winner_loser_residual]);
      - winner-winner (resolves to d1 = d2 via NoDup on d_id, then
        the cross product vanishes and the bound holds trivially).

    The residual Hypothesis [stride_inv_winner_loser_residual] flows
    through unchanged: this assembly does not introduce or discharge
    any new structural assumption. *)
Lemma tick_preserves_stride_inv :
  forall st w st',
    is_valid_cycle_entry order st ->
    wf_state st ->
    max_stake_third_bound st ->
    sum_credits st = 0 ->
    stride_inv st ->
    tick order st = Some (w, st') ->
    stride_inv st'.
Proof.
  intros st w st' Hvalid Hwf Hmax Hsum HINV Htick.
  unfold stride_inv. intros d1 d2 Hd1 Hd2.
  destruct (Nat.eq_dec (d_id d1) w) as [Hid1_eq | Hid1_ne];
    destruct (Nat.eq_dec (d_id d2) w) as [Hid2_eq | Hid2_ne].
  - (* Both equal w: under NoDup on d_id of st', d1 = d2. *)
    pose proof (tick_preserves_wf order st w st' Hwf Htick) as Hwf'.
    pose proof Hwf' as Hwf'_orig.
    destruct Hwf' as [Hstk' [Hnd' Htot']].
    assert (Heq : d1 = d2).
    { apply (nodup_map_d_id_inj st' _ _ Hnd' Hd1 Hd2). congruence. }
    subst d2.
    replace (d_credit d1 * d_stake d1 - d_credit d1 * d_stake d1) with 0 by ring.
    rewrite Z.abs_0.
    apply Z.mul_nonneg_nonneg; [lia|].
    rewrite Forall_forall in Hstk'.
    pose proof (Hstk' _ Hd1) as Hs_pos. lia.
  - (* d1 winner, d2 loser: direct winner-loser case. *)
    apply (stride_inv_post_tick_winner_loser st w st'
             Hvalid Hwf Hmax Hsum HINV Htick d1 d2 Hd1 Hd2 Hid1_eq Hid2_ne).
  - (* d1 loser, d2 winner: swap arguments, recover via abs/+ symmetry. *)
    pose proof (stride_inv_post_tick_winner_loser st w st'
                  Hvalid Hwf Hmax Hsum HINV Htick d2 d1 Hd2 Hd1 Hid2_eq Hid1_ne)
      as Hswap.
    replace (d_credit d1 * d_stake d2 - d_credit d2 * d_stake d1)
      with (- (d_credit d2 * d_stake d1 - d_credit d1 * d_stake d2)) by ring.
    rewrite Z.abs_opp.
    replace (d_stake d1 + d_stake d2) with (d_stake d2 + d_stake d1) by lia.
    exact Hswap.
  - (* loser-loser. *)
    apply (stride_inv_post_tick_loser_loser st w st'
             Hwf HINV Htick d1 d2 Hd1 Hd2 Hid1_ne Hid2_ne).
Qed.

(* === Forward induction across ticks ====================================== *)

(** Small helper: if every delegate in [st] has zero credit, then
    [sum_credits st = 0].  Used to derive [sum_credits = 0] from the
    [clean_genesis] precondition of [is_valid_cycle_entry]. *)
Lemma sum_credits_all_zero : forall st,
  (forall d, In d st -> d_credit d = 0) ->
  sum_credits st = 0.
Proof.
  induction st as [|d rest IH]; intros Hzero; [reflexivity|].
  rewrite sum_credits_cons.
  rewrite (Hzero d) by (cbn; left; reflexivity).
  rewrite IH; [lia|].
  intros d' Hd'. apply Hzero. cbn. right. exact Hd'.
Qed.

(** Forward induction: pre-INV + structural invariants on entry imply
    pre-INV at every reachable state via [n] ticks.

    Three preconditions ride through unchanged at every step:
      - [wf_state]: stakes nonneg + NoDup ids + S0 > 0;
      - [max_stake_third_bound]: 3 · s_d ≤ S0;
      - [sum_credits = 0]: invariant of valid cycle entry.

    Each is individually preserved by [tick] (via the existing
    [tick_preserves_*] lemmas in [SwrrSpec.v]), so the induction's
    inductive hypothesis chains over them as well as over [stride_inv]
    itself.  When [tick] returns [None] (only possible on an empty
    [st], excluded by [wf_state] but treated defensively), the state
    is unchanged and pre-INV is preserved trivially. *)
Lemma stride_inv_at_state_at_step :
  forall n st_entry,
    is_valid_cycle_entry order st_entry ->
    wf_state st_entry ->
    max_stake_third_bound st_entry ->
    sum_credits st_entry = 0 ->
    stride_inv st_entry ->
    stride_inv (state_at_step order n st_entry).
Proof.
  induction n as [|k IH]; intros st_entry Hvalid Hwf Hmax Hsum HINV;
    [exact HINV|].
  cbn [state_at_step].
  destruct (tick order st_entry) as [[w st']|] eqn:Htick; [|exact HINV].
  assert (Hvalid' : is_valid_cycle_entry order st') by
    (eapply reach_step; eauto).
  assert (Hwf' : wf_state st') by
    (exact (tick_preserves_wf order st_entry w st' Hwf Htick)).
  assert (Hmax' : max_stake_third_bound st') by
    (exact (tick_preserves_max_stake_third_bound order st_entry w st'
              Hmax Htick)).
  assert (Hsum' : sum_credits st' = 0).
  { rewrite (tick_preserves_sum_credits order st_entry w st' Hwf Htick).
    exact Hsum. }
  assert (HINV' : stride_inv st') by
    (exact (tick_preserves_stride_inv st_entry w st'
              Hvalid Hwf Hmax Hsum HINV Htick)).
  apply (IH st' Hvalid' Hwf' Hmax' Hsum' HINV').
Qed.

(** Clean-genesis specialisation: from any [st_clean] with all credits
    zero (plus [wf_state] + [stake_multiplicity_bound]), [stride_inv]
    holds at every state reached in [n] ticks.  This is the
    F-05 path 1 entry-point shape.

    Premise upgrade (Shape A, 2026-05-23 cont. 19): the prior
    [max_stake_third_bound] precondition is upgraded to the strictly
    stronger [stake_multiplicity_bound] so we can construct the
    [is_valid_cycle_entry] witness via the [clean_genesis]
    constructor — the [stride_inv_winner_loser_residual] residual now
    requires that reachability premise to remain logically consistent
    with the LP-refuted unrestricted form.

    [stake_multiplicity_bound] still implies [max_stake_third_bound]
    (multiplicity ≥ 1), so all downstream arithmetic that used the
    third-bound continues to apply via
    [stake_multiplicity_bound_implies_max_stake_third_bound]. *)
Lemma stride_inv_via_clean_genesis :
  forall n st_clean,
    wf_state st_clean ->
    stake_multiplicity_bound st_clean ->
    (forall d, In d st_clean -> d_credit d = 0) ->
    stride_inv (state_at_step order n st_clean).
Proof.
  intros n st_clean Hwf Hsm Hclean.
  apply stride_inv_at_state_at_step.
  - apply clean_genesis; auto.
  - exact Hwf.
  - apply stake_multiplicity_bound_implies_max_stake_third_bound; auto.
  - apply sum_credits_all_zero; exact Hclean.
  - apply stride_inv_clean_genesis; auto.
Qed.

(* === Per-delegate credit bound via stride-INV ============================ *)

(** Pairwise cross-product fold over a delegate list, with a fixed
    "anchor" [d_w].  Used to extract the per-delegate credit bound
    from the pairwise [stride_inv] predicate via the algebraic
    identity below. *)
Fixpoint sum_cross_w (d_w : delegate_state) (l : list delegate_state) : Z :=
  match l with
  | [] => 0
  | d :: rest =>
      (d_credit d_w * d_stake d - d_credit d * d_stake d_w)
      + sum_cross_w d_w rest
  end.

(** Algebraic identity: the fold equals [c_w · S0 − s_w · sum_credits l].
    This is the "sum-of-pairs collapses to credit times total stake
    minus stake times credit sum" identity. *)
Lemma sum_cross_w_identity : forall d_w l,
  sum_cross_w d_w l
    = d_credit d_w * total_stake l - d_stake d_w * sum_credits l.
Proof.
  intros d_w l. induction l as [|d rest IH]; cbn [sum_cross_w]; [cbn; lia|].
  rewrite IH, sum_credits_cons, total_stake_cons. nia.
Qed.

(** Triangle bound on the absolute value of the fold: if every element
    satisfies the [stride_inv]-style pairwise bound against [d_w], then
    the absolute value of the fold is bounded by
    [S0 · (length l · s_w + total_stake l)].  Note this is the "loose"
    form (sum is taken over ALL of [l], including [d_w] itself if
    present); the [d = d_w] term contributes 0 to the fold but its
    pairwise bound [S0 · 2 · s_w] is included on the RHS — costing
    exactly [2 · s_w · S0] of slack relative to the tight
    [(length − 2) · s_w + total_stake] form. *)
Lemma sum_cross_w_abs_bound : forall d_w l S0,
  (forall d_x, In d_x l ->
     Z.abs (d_credit d_w * d_stake d_x - d_credit d_x * d_stake d_w)
       <= S0 * (d_stake d_w + d_stake d_x)) ->
  Z.abs (sum_cross_w d_w l)
    <= S0 * (Z.of_nat (length l) * d_stake d_w + total_stake l).
Proof.
  intros d_w l S0. induction l as [|d rest IH]; intros Hbound.
  - cbn. lia.
  - cbn [sum_cross_w length].
    rewrite total_stake_cons, Nat2Z.inj_succ.
    eapply Z.le_trans; [apply Z.abs_triangle|].
    pose proof (Hbound d (or_introl eq_refl)) as Hhead.
    assert (Htail : forall d_x, In d_x rest ->
              Z.abs (d_credit d_w * d_stake d_x - d_credit d_x * d_stake d_w)
              <= S0 * (d_stake d_w + d_stake d_x))
      by (intros d_x Hd_x; apply Hbound; right; exact Hd_x).
    specialize (IH Htail). nia.
Qed.

(** Filter-extraction identity: the [d_w]-anchored cross-sum is
    unchanged by removing the unique element with [d_id = d_id d_w]
    from the list (under [NoDup] on d_ids + In d_w l).  The
    eliminated element contributes [c_w · s_w − c_w · s_w = 0]. *)
Lemma sum_cross_w_filter_d_w :
  forall (d_w : delegate_state) (l : list delegate_state),
    In d_w l ->
    NoDup (map d_id l) ->
    sum_cross_w d_w l
      = sum_cross_w d_w
          (filter (fun d => negb (Nat.eqb (d_id d) (d_id d_w))) l).
Proof.
  intros d_w l. induction l as [|h rest IH]; intros Hin Hnd; cbn in Hin;
    [contradiction|].
  cbn [filter sum_cross_w].
  inversion Hnd as [|? ? Hnot_in Hnd_rest]. subst.
  destruct (Nat.eqb (d_id h) (d_id d_w)) eqn:Heq; cbn [negb].
  - apply Nat.eqb_eq in Heq.
    destruct Hin as [Heq_h | Hin_rest].
    + subst h.
      rewrite (filter_keeps_all_id_neq rest (d_id d_w) Hnot_in).
      remember (sum_cross_w d_w rest) as S eqn:HS_eq. clear HS_eq.
      ring.
    + exfalso. apply Hnot_in. apply in_map_iff.
      exists d_w. split; [symmetry; exact Heq | exact Hin_rest].
  - apply Nat.eqb_neq in Heq.
    cbn [sum_cross_w]. f_equal.
    destruct Hin as [Heq_h | Hin_rest].
    + subst h. exfalso. apply Heq. reflexivity.
    + apply IH; auto.
Qed.

(** Length of the filtered list = [length l - 1] (one element removed). *)
Lemma length_filter_d_w_eq :
  forall (d_w : delegate_state) (l : list delegate_state),
    In d_w l ->
    NoDup (map d_id l) ->
    length (filter (fun d => negb (Nat.eqb (d_id d) (d_id d_w))) l)
      = (length l - 1)%nat.
Proof.
  intros d_w l. induction l as [|h rest IH]; intros Hin Hnd;
    cbn in Hin; [contradiction|].
  cbn [filter].
  inversion Hnd as [|? ? Hnot_in Hnd_rest]. subst.
  destruct (Nat.eqb (d_id h) (d_id d_w)) eqn:Heq; cbn [negb].
  - apply Nat.eqb_eq in Heq.
    rewrite Heq in Hnot_in.
    rewrite (filter_keeps_all_id_neq rest (d_id d_w) Hnot_in).
    cbn [length]. lia.
  - cbn [length].
    apply Nat.eqb_neq in Heq.
    destruct Hin as [Heq_h | Hin_rest].
    + subst h. exfalso. apply Heq. reflexivity.
    + assert (Hrest_ne : rest <> []).
      { intros Heq_rest. subst rest. cbn in Hin_rest. contradiction. }
      pose proof (IH Hin_rest Hnd_rest) as IH'.
      rewrite IH'.
      destruct rest; [exfalso; auto|cbn; lia].
Qed.

(** Total stake of the filtered list = [total_stake l - d_stake d_w]. *)
Lemma total_stake_filter_d_w_eq :
  forall (d_w : delegate_state) (l : list delegate_state),
    In d_w l ->
    NoDup (map d_id l) ->
    total_stake (filter (fun d => negb (Nat.eqb (d_id d) (d_id d_w))) l)
      = total_stake l - d_stake d_w.
Proof.
  intros d_w l. induction l as [|h rest IH]; intros Hin Hnd;
    cbn in Hin; [contradiction|].
  cbn [filter].
  inversion Hnd as [|? ? Hnot_in Hnd_rest]. subst.
  destruct (Nat.eqb (d_id h) (d_id d_w)) eqn:Heq; cbn [negb].
  - apply Nat.eqb_eq in Heq.
    destruct Hin as [Heq_h | Hin_rest]; [|exfalso; apply Hnot_in;
        apply in_map_iff; exists d_w; split; [symmetry; exact Heq | exact Hin_rest]].
    subst h.
    rewrite (filter_keeps_all_id_neq rest (d_id d_w) Hnot_in).
    rewrite total_stake_cons. lia.
  - apply Nat.eqb_neq in Heq.
    rewrite !total_stake_cons.
    destruct Hin as [Heq_h | Hin_rest].
    + subst h. exfalso. apply Heq. reflexivity.
    + rewrite (IH Hin_rest Hnd_rest). lia.
Qed.

(** Tight state-level bound: under [stride_inv] + [sum_credits = 0] +
    [wf_state], every delegate's credit magnitude is bounded by
    [(D − 2) · s_d + S0] where [D = length st], [S0 = total_stake st].

    Tighter than the unfiltered form [D · s_d + S0] by [2 · s_d],
    obtained by removing the [d = d_w] term from the cross-sum (which
    contributes 0 but inflates the pre-INV bound by [2 · s_w · S0]).

    Derivation:
      sum_cross_w d_w st = sum_cross_w d_w filt   (filter removes only d_w)
      Σ at filt is bounded by S0 · ((D − 1) · s_w + (S0 − s_w))
                               = S0 · ((D − 2) · s_w + S0).
    Combined with the identity sum_cross_w d_w st = c_d · S0 at
    sum_credits = 0 ⟹ |c_d| ≤ (D − 2) · s_d + S0. *)
Lemma credit_bound_via_stride_state :
  forall st d,
    wf_state st ->
    sum_credits st = 0 ->
    stride_inv st ->
    In d st ->
    Z.abs (d_credit d)
      <= (Z.of_nat (length st) - 2) * d_stake d + total_stake st.
Proof.
  intros st d_w Hwf Hsum HINV Hd_w_in.
  set (S0 := total_stake st) in *.
  destruct Hwf as [Hstk [Hnd HS0_pos]]. fold S0 in HS0_pos.
  set (filt := filter (fun d => negb (Nat.eqb (d_id d) (d_id d_w))) st).
  (* sum_cross_w d_w st = sum_cross_w d_w filt. *)
  pose proof (sum_cross_w_filter_d_w d_w st Hd_w_in Hnd) as Hfilt_eq.
  fold filt in Hfilt_eq.
  (* sum_cross_w d_w st = c_w · S0 (identity at sum_credits = 0). *)
  pose proof (sum_cross_w_identity d_w st) as Hid.
  fold S0 in Hid. rewrite Hsum in Hid.
  rewrite Z.mul_0_r, Z.sub_0_r in Hid.
  rewrite Hfilt_eq in Hid.
  (* Apply bound to filt.  Each d_x ∈ filt is also ∈ st (filter_In), so
     stride_inv at (d_w, d_x) gives the pointwise bound. *)
  assert (Hpw : forall d_x, In d_x filt ->
            Z.abs (d_credit d_w * d_stake d_x - d_credit d_x * d_stake d_w)
            <= S0 * (d_stake d_w + d_stake d_x)).
  { intros d_x Hd_x_filt. unfold filt in Hd_x_filt.
    apply filter_In in Hd_x_filt. destruct Hd_x_filt as [Hd_x_in _].
    exact (HINV d_w d_x Hd_w_in Hd_x_in). }
  pose proof (sum_cross_w_abs_bound d_w filt S0 Hpw) as Hbnd.
  (* Substitute length and total_stake of filt. *)
  pose proof (length_filter_d_w_eq d_w st Hd_w_in Hnd) as Hlen_filt.
  fold filt in Hlen_filt.
  pose proof (total_stake_filter_d_w_eq d_w st Hd_w_in Hnd) as Hts_filt.
  fold S0 in Hts_filt. fold filt in Hts_filt.
  rewrite Hlen_filt, Hts_filt in Hbnd.
  (* From Hid: sum_cross_w d_w filt = c_w · S0.  Substitute in Hbnd. *)
  rewrite Hid in Hbnd.
  rewrite Z.abs_mul in Hbnd.
  rewrite (Z.abs_eq S0) in Hbnd by lia.
  (* Need: Z.of_nat (length st - 1) = Z.of_nat (length st) - 1.
     Under In d_w st, length st ≥ 1. *)
  assert (Hlen_pos : (length st >= 1)%nat).
  { destruct st; [contradiction Hd_w_in|cbn; lia]. }
  rewrite (Nat2Z.inj_sub _ _ Hlen_pos) in Hbnd. cbn [Z.of_nat] in Hbnd.
  nia.
Qed.

(** Forward-induction corollary: at every state reachable from a clean-
    genesis [st_clean] (under [wf_state] + [stake_multiplicity_bound] +
    all-credits-zero), each delegate's credit magnitude is bounded by
    [(D − 2) · s_d + S0], where D, s_d, S0 are evaluated at the post-
    tick state.

    Premise upgrade (Shape A): [max_stake_third_bound] is upgraded to
    [stake_multiplicity_bound] to match [stride_inv_via_clean_genesis]'s
    requirement for the [is_valid_cycle_entry] reachability witness. *)
Lemma credit_bound_via_stride :
  forall n st_clean d,
    wf_state st_clean ->
    stake_multiplicity_bound st_clean ->
    (forall d', In d' st_clean -> d_credit d' = 0) ->
    In d (state_at_step order n st_clean) ->
    Z.abs (d_credit d)
      <= (Z.of_nat (length (state_at_step order n st_clean)) - 2) * d_stake d
         + total_stake (state_at_step order n st_clean).
Proof.
  intros n st_clean d Hwf Hsm Hclean Hd_in.
  apply credit_bound_via_stride_state; auto.
  - apply state_at_step_preserves_wf; auto.
  - rewrite (state_at_step_preserves_sum_credits order n st_clean Hwf).
    apply sum_credits_all_zero; exact Hclean.
  - apply stride_inv_via_clean_genesis; auto.
Qed.

(* === is_valid_cycle_entry-level invariants ============================== *)

(** Bundled invariants at any [is_valid_cycle_entry st]:
      wf_state st + max_stake_third_bound st
      + sum_credits st = 0 + stride_inv st.

    Each is preserved by [tick], and clean-genesis discharges all four
    (max_stake_third via [stake_multiplicity_bound_implies_*]; the
    others directly).  This bundle is the entry-point precondition for
    [credit_bound_via_stride_state] at any valid entry. *)
Lemma valid_entry_invariants : forall st,
  is_valid_cycle_entry order st ->
  wf_state st /\ max_stake_third_bound st
  /\ sum_credits st = 0 /\ stride_inv st.
Proof.
  induction 1 as [st Hwf Hsm Hclean | st w st' Hvalid IH Htick].
  - assert (Hmax : max_stake_third_bound st)
      by (apply stake_multiplicity_bound_implies_max_stake_third_bound;
          auto).
    split; [exact Hwf|].
    split; [exact Hmax|].
    split; [apply sum_credits_all_zero; exact Hclean|].
    apply stride_inv_clean_genesis; auto.
  - destruct IH as (Hwf_st & Hmax_st & Hsum_st & HINV_st).
    assert (Hwf_st' : wf_state st')
      by (exact (tick_preserves_wf order st w st' Hwf_st Htick)).
    assert (Hmax_st' : max_stake_third_bound st')
      by (exact (tick_preserves_max_stake_third_bound order st w st'
                   Hmax_st Htick)).
    assert (Hsum_st' : sum_credits st' = 0).
    { rewrite (tick_preserves_sum_credits order st w st' Hwf_st Htick).
      exact Hsum_st. }
    assert (HINV_st' : stride_inv st')
      by (exact (tick_preserves_stride_inv st w st' Hvalid Hwf_st Hmax_st
                   Hsum_st HINV_st Htick)).
    split; [exact Hwf_st'|].
    split; [exact Hmax_st'|].
    split; [exact Hsum_st'|exact HINV_st'].
Qed.

(** [is_valid_cycle_entry] is closed under [state_at_step]. *)
Lemma state_at_step_preserves_is_valid_cycle_entry : forall n st,
  is_valid_cycle_entry order st ->
  is_valid_cycle_entry order (state_at_step order n st).
Proof.
  induction n as [|k IH]; intros st Hentry; cbn [state_at_step];
    [exact Hentry|].
  destruct (tick order st) as [[w st']|] eqn:Htick; [|exact Hentry].
  apply IH. eapply reach_step; eauto.
Qed.

(* === P1 proportionality via stride ====================================== *)

(** P1 proportionality via the stride-INV credit bound.

    Shape: matches [SwrrSpec.P1_proportionality] and [PhiABound.
    P1_proportionality_via_phi_a].  The constant on the RHS is the
    per-delegate stride-based bound, summed over the two states
    appearing on either side of the Nemkovych identity:

      |Selected_i · S0 − R · s_i|  =  |c_entry_i − c_R_i|
                                    ≤  |c_entry_i| + |c_R_i|
                                    ≤  2 · (D · s_i + S0).

    Compared to the SwrrSpec P1 (K = 2·S0 strict via [credit_bound]):
      this is non-strict and the constant depends linearly on D and
      s_i.  Compared to the dead Option B P1_via_phi_a (K = 4·S0 non-
      strict via [credit_bound_via_phi_a]): K is replaced by the
      stride form [2 · (D · s_i + S0)], which under
      [max_stake_third_bound] is ≤ [(2D + 6)/3 · S0] (matches 4·S0
      at D = 3).

    Note: length and total_stake are preserved across [state_at_step]
    via [tick_preserves_d_ids] / [tick_preserves_total_stake], so the
    bound expressed in entry-side quantities is well-defined. *)
(** [lookup_stake] is preserved across [tick] (stakes don't change). *)
Lemma state_at_step_preserves_lookup_stake : forall n st i,
  wf_state st ->
  lookup_stake (state_at_step order n st) i = lookup_stake st i.
Proof.
  induction n as [|k IH]; intros st i Hwf; cbn [state_at_step];
    [reflexivity|].
  destruct (tick order st) as [[w st']|] eqn:Htick; [|reflexivity].
  rewrite (IH st' i (tick_preserves_wf order st w st' Hwf Htick)).
  exact (lookup_stake_tick order st w st' i Htick).
Qed.

(** Length is preserved across [tick] (d_ids list is preserved). *)
Lemma state_at_step_preserves_length : forall n st,
  wf_state st ->
  length (state_at_step order n st) = length st.
Proof.
  intros n st Hwf.
  rewrite <- (length_map d_id (state_at_step order n st)).
  rewrite state_at_step_preserves_d_ids by exact Hwf.
  apply length_map.
Qed.

(** Lookup-form of [credit_bound_via_stride_state].  Restates the bound
    using [lookup_credit] / [lookup_stake] instead of pinning a specific
    delegate record, which composes cleanly across [state_at_step]. *)
Lemma credit_bound_via_stride_lookup : forall st i,
  wf_state st ->
  sum_credits st = 0 ->
  stride_inv st ->
  In i (map d_id st) ->
  Z.abs (lookup_credit st i)
    <= (Z.of_nat (length st) - 2) * lookup_stake st i + total_stake st.
Proof.
  intros st i Hwf Hsum HINV Hi.
  apply in_map_iff in Hi. destruct Hi as [d [Hd_id Hd_in]].
  rewrite (lookup_credit_eq _ _ _ Hwf Hd_in Hd_id).
  rewrite (lookup_stake_eq _ _ _ Hwf Hd_in Hd_id).
  exact (credit_bound_via_stride_state _ _ Hwf Hsum HINV Hd_in).
Qed.

(** P1 proportionality via the stride-INV credit bound.

    Shape: matches [SwrrSpec.P1_proportionality] and [PhiABound.
    P1_proportionality_via_phi_a].  The constant on the RHS is the
    per-delegate stride-based bound, summed over the two states
    appearing on either side of the Nemkovych identity:

      |Selected_i · S0 − R · s_i|  =  |c_entry_i − c_R_i|
                                    ≤  |c_entry_i| + |c_R_i|
                                    ≤  2 · (D · s_i + S0).

    Compared to the SwrrSpec P1 (K = 2·S0 strict via [credit_bound]):
      this is non-strict and the constant depends linearly on D and
      s_i.  Compared to the dead Option B P1_via_phi_a (K = 4·S0 non-
      strict via [credit_bound_via_phi_a]): K is replaced by the
      stride form [2 · (D · s_i + S0)], which under
      [max_stake_third_bound] is ≤ [(2D + 6)/3 · S0] (matches 4·S0
      at D = 3). *)
Theorem P1_proportionality_via_stride :
  forall st_entry,
  is_valid_cycle_entry order st_entry ->
  forall i,
  In i (map d_id st_entry) ->
  Z.abs (count_selected (selected_of R order st_entry) i * total_stake st_entry
         - R * lookup_stake st_entry i)
    <= 2 * ((Z.of_nat (length st_entry) - 2) * lookup_stake st_entry i
            + total_stake st_entry).
Proof.
  intros st_entry Hentry i Hi.
  destruct (valid_entry_invariants _ Hentry)
    as (Hwf_e & _ & Hsum_e & HINV_e).
  pose proof R_pos as HR_pos.
  rewrite (selected_of_winners_at _ _ _ Hwf_e).
  unfold count_selected.
  pose proof (nemkovych_structural_relation order (Z.to_nat R) st_entry i Hwf_e)
    as Hnem.
  assert (HnR : Z.of_nat (Z.to_nat R) = R) by (rewrite Z2Nat.id; lia).
  rewrite HnR in Hnem.
  assert (Hentry_R : is_valid_cycle_entry order
                       (state_at_step order (Z.to_nat R) st_entry))
    by (apply state_at_step_preserves_is_valid_cycle_entry; auto).
  destruct (valid_entry_invariants _ Hentry_R)
    as (Hwf_R & _ & Hsum_R & HINV_R).
  assert (Hi_R : In i (map d_id
                          (state_at_step order (Z.to_nat R) st_entry))).
  { rewrite state_at_step_preserves_d_ids; auto. }
  pose proof (credit_bound_via_stride_lookup _ _ Hwf_e Hsum_e HINV_e Hi)
    as Hb_e.
  pose proof (credit_bound_via_stride_lookup _ _ Hwf_R Hsum_R HINV_R Hi_R)
    as Hb_R.
  (* Align state_at_step quantities to st_entry. *)
  rewrite (state_at_step_preserves_lookup_stake (Z.to_nat R) st_entry i Hwf_e)
    in Hb_R.
  rewrite (state_at_step_preserves_length (Z.to_nat R) st_entry Hwf_e)
    in Hb_R.
  rewrite (state_at_step_preserves_total_stake order (Z.to_nat R) st_entry Hwf_e)
    in Hb_R.
  apply Z.abs_le.
  apply Z.abs_le in Hb_e.
  apply Z.abs_le in Hb_R.
  destruct Hb_e as [Hbe_lo Hbe_hi].
  destruct Hb_R as [HbR_lo HbR_hi].
  split; nia.
Qed.

(* === Per-tick preservation — proof SKETCH ==============================

   Preservation target:

     forall st w st',
       wf_state st ->
       max_stake_third_bound st ->
       sum_credits st = 0 ->            (* invariant of valid cycle entry *)
       stride_inv st ->
       tick st = Some (w, st') ->
       stride_inv st'.

   Let [st_ci := credit_increment st] (so post-credit-increment:
   c+_d = c_d + s_d for every d in [st]).  Then [tick st = Some (w, st')]
   means [w = argmax c+] (with tiebreak by [order] on ids) AND
   [st' = map (if id=w then c-=S0 else id) st_ci].

   FACT (key shape): post-credit-increment, the cross-product is
   UNCHANGED for every pair (i, j):

     c+_i · s_j − c+_j · s_i
       = (c_i + s_i) · s_j − (c_j + s_j) · s_i
       = c_i · s_j − c_j · s_i + s_i · s_j − s_j · s_i
       = c_i · s_j − c_j · s_i.

   So [stride_inv (credit_increment st)] follows directly from
   [stride_inv st] (and [total_stake (credit_increment st) =
   total_stake st]).  See [stride_inv_credit_increment] (to land).

   Three sub-cases for the post-deduct step [st']:

   (i) Loser-loser pair (i, j ∈ st', i ≠ w, j ≠ w):
       c'_i = c+_i, c'_j = c+_j.  Cross-product unchanged from
       credit-increment; bound holds directly.

   (ii) Winner-loser pair (w, j ∈ st', j ≠ w):
       c'_w = c+_w − S0, c'_j = c+_j.
       c'_w · s_j − c'_j · s_w = (c+_w − S0) · s_j − c+_j · s_w
                               = (c+_w · s_j − c+_j · s_w) − S0 · s_j.

       Let X := c+_w · s_j − c+_j · s_w.  Pre-shift [|X| ≤ S0·(s_w+s_j)].

       The post-deduct quantity is X − S0·s_j.  Want
         |X − S0·s_j| ≤ S0·(s_w + s_j),
       equivalently
         −S0·s_w ≤ X ≤ S0·(s_w + 2·s_j).

       Upper bound: [X ≤ S0·(s_w + s_j) ≤ S0·(s_w + 2·s_j)] (since
       s_j ≥ 0 ⟹ S0·s_j ≥ 0).  OK from pre-INV.

       Lower bound [X ≥ −S0·s_w] needs the argmax property.
       Since [w = argmax c+], [c+_w ≥ c+_j] (with tiebreak on j ≠ w
       resolved either way: in c+_w > c+_j strict, or =, possibly with
       tiebreak, but the algebraic content here is just the ≥).
       Thus
         X = c+_w · s_j − c+_j · s_w
           ≥ c+_j · s_j − c+_j · s_w        (replacing c+_w by c+_j on
                                              the first term using c+_w ≥
                                              c+_j and s_j ≥ 0)
           = c+_j · (s_j − s_w).

       This bound is sign-mixed.  Tighter alternative: take any
       upper/lower bound on c+_j directly — under [wf_state +
       sum_credits = 0 + max_stake_third_bound], one expects
       [c+_j ≥ −2·S0/3] roughly (loser ⟹ c_j ≤ c_w − 1 type bound).
       Per F-05's preservation-cost estimate (200–400 LoC), this is
       the non-trivial step requiring the most work; the existing
       [winner_credit_plus_stake_pos] / [pick_winner_max] lemmas from
       [PhiABound.v] are the entry points.

   (iii) Pairs involving the same delegate twice (d, d): handled
       reflexively as in the predicate's [d_1 = d_2] case.

   Strategy for next sessions:
     (1) ✅ [stride_inv_credit_increment] landed (Qed, axiom-free).
     (2) ✅ [stride_inv_post_tick_loser_loser] landed (Qed, axiom-free).
     (3) ✅ [stride_inv_post_tick_winner_loser] landed.  The s_j ≥ s_w
         sub-case closes axiom-free via argmax substitution
         ((c+_w − c+_j) · s_w ≥ 0) plus [winner_credit_plus_stake_pos]
         ⟹ c+_w > 0.  The s_j < s_w sub-case is gated on the narrow
         Section Hypothesis [stride_inv_winner_loser_residual] (see
         the documentation block above the Hypothesis for the precise
         shape and empirical backing).
     (4) ✅ [tick_preserves_stride_inv] landed.  Loser-loser via (2);
         winner-loser via (3); winner-winner reduces to d1 = d2 by
         NoDup on d_id of st'.  Print Assumptions still "Closed under
         the global context" — the residual Hypothesis from (3) flows
         through unchanged.
     (5) ✅ [stride_inv_at_state_at_step] + [stride_inv_via_clean_genesis]
         landed.  The general form takes
         (wf + max_stake_third + sum_credits=0 + stride_inv) on the
         entry state and pushes through n ticks via repeated
         [tick_preserves_*] invocations.  The clean-genesis
         specialisation derives [sum_credits = 0] from the [forall d,
         d_credit d = 0] precondition via [sum_credits_all_zero] (new
         axiom-free helper, ~6 LoC).
     (6) ✅ [credit_bound_via_stride] landed.  The bound shape is the
         loose D-dependent form
           |c_d| ≤ D · s_d + S0     (D = length st, S0 = total_stake st)
         derived via the sum-of-pairs identity
           Σ_{d ∈ st} (c_w · s_d − c_d · s_w) = c_w · S0 − s_w · Σ c_d
         combined with the pairwise stride_inv pointwise bound +
         Z.abs_triangle.  At sum_credits = 0 (forwarded from clean
         genesis via [state_at_step_preserves_sum_credits]) this
         yields |c_w · S0| ≤ S0 · (D · s_w + S0), hence |c_w| ≤
         D · s_w + S0.  Under max_stake_third this gives
         ((D+3)/3) · S0.  Tight form
           |c_d| ≤ (D − 2) · s_d + S0
         (corresponding to ((D+1)/3) · S0 under max_stake_third,
         matching 2·S0 at D = 5) is a follow-up refinement that
         requires NoDup-based extraction of d_w from the sum to
         replace the |Y_{w,w}| bound 2·S0·s_w by the actual value 0.
     (7) ✅ [P1_proportionality_via_stride] landed.  Same Option B
         shape as the dead [P1_proportionality_via_phi_a]: takes
         [is_valid_cycle_entry order st_entry] + [In i (map d_id
         st_entry)] and concludes
           |Selected_i · S0 − R · s_i|
             ≤ 2 · (D · s_i + S0)
         where D = length st_entry, S0 = total_stake st_entry,
         s_i = lookup_stake st_entry i.  Under [max_stake_third_bound]
         this is ≤ ((2D + 6)/3) · S0, matching the dead chain's 4·S0
         constant at D = 3.

   Helpers added in this pass:
     - [valid_entry_invariants]: bundles wf_state + max_stake_third
       + sum_credits = 0 + stride_inv from any [is_valid_cycle_entry].
     - [state_at_step_preserves_is_valid_cycle_entry]: closure
       across n ticks.
     - [state_at_step_preserves_lookup_stake] /
       [state_at_step_preserves_length]: bookkeeping for the
       Nemkovych-style P1 derivation.
     - [credit_bound_via_stride_lookup]: lookup-form of
       [credit_bound_via_stride_state], composing cleanly across
       [state_at_step].

   The Hypothesis surface, as of this commit:
     - F-02 [alpha_alpha_caseA_combinatorial_narrow] (SwrrSpec.v;
       retired 2026-05-24 cont. 41 in favor of uniform-D
       [credit_bound] Section Hypothesis — see DIVERGENCE_FINDINGS.md
       §F-02 History)
     - F-03 [no_consecutive_repeats]                (SwrrSpec.v)
     - R-02 [sigma_csq_sublevel_set]                (PhiABound.v, refuted)
     - F-05 [stride_inv_winner_loser_residual]      (here, NEW) *)

End StrideInv.
