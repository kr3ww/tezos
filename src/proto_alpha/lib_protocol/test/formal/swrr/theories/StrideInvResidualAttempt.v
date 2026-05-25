(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** * F-05 path 1 residual — REFUTED form, stuck-point diagnostic (DRAFT).

    Goal of this file: re-derive the ORIGINAL form of
    [stride_inv_winner_loser_residual] (i.e. WITHOUT the [is_valid_cycle_
    entry order st] reachability premise) from
    [stride_inv st], [sum_credits st = 0], [max_stake_third_bound st],
    [wf_state st] and the [tick] argmax property — to demonstrate where
    the axiom-free chain gets stuck.

    Approach: walk the proof as far as available algebraic tools allow,
    then [Admit] at the stuck subgoal so [Show.] surfaces the residual
    obligation along with all available context, isolating which
    additional structural premise would be needed.

    STATUS (2026-05-23 cont. 19): the ORIGINAL form (without the
    reachability premise) is REFUTED by an explicit LP-relaxed and
    integer-realised counterexample on premise-satisfying states:

      D = 7, S0 = 21, stakes = [6;6;5;1;1;1;1],
      credits = [20;4;0;25;-17;-17;-15],  w = id 0, j = id 3.

    All premises (wf_state + max_stake_third [non-strict; CE also
    exists under strict] + sum_credits = 0 + stride_inv + tick) hold,
    but the residual is violated by 4 units.  Tightening
    [max_stake_third_bound] to strict [3·s < S0] does not rescue the
    property at D ≥ 7; replacing with [stake_multiplicity_bound] does
    not rescue it either at D ≥ 7 with distinct stakes (LP CE at
    stakes [6;5;4;3;1;1;1]).

    Shape A FIX (landed in [StrideInv.v], same date): the Hypothesis
    [stride_inv_winner_loser_residual] now carries
    [is_valid_cycle_entry order st] as a premise.  See [STATUS.md
    §2026-05-23 cont. 19] for the JOURNAL record.  This file is
    retained as a self-contained diagnostic of WHY the reachability
    premise is necessary. *)

From Coq Require Import Arith List ZArith Lia.

Import ListNotations.

From SwrrSpec Require Import SwrrSpec.
From SwrrSpec Require Import StrideInv.

Local Open Scope Z_scope.

Section Attempt.

(* Mirror the Section variables of [StrideInv]. *)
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

(** Attempted axiom-free version of [stride_inv_winner_loser_residual].
    We admit at the stuck point. *)
Lemma stride_inv_winner_loser_residual_attempt :
  forall (st : state) (w : delegate) (st' : state),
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
  intros st w st' Hwf Hmax Hsum HINV Htick d_w d_j Hd_w_in Hd_j_in Hid_w Hid_j Hsj_lt_sw.
  (* Abbreviations to track. *)
  set (S0 := total_stake st) in *.
  set (s_w := d_stake d_w) in *.
  set (s_j := d_stake d_j) in *.
  set (c_w := d_credit d_w) in *.
  set (c_j := d_credit d_j) in *.
  (* === Tool 1: argmax. =====================================================
     [winner_credit_plus_stake_ge] applied to [d_j_old] gives an existential
     [d_w'] with [d_id d_w' = w] and [c_j + s_j ≤ c_w' + s_w'].  NoDup ids
     in [wf_state] forces [d_w' = d_w]. *)
  pose proof Hwf as Hwf_orig.
  destruct Hwf as [Hstk_forall [Hnd Htot_pos]].
  pose proof (winner_credit_plus_stake_ge order st w st' Hwf_orig Htick d_j Hd_j_in)
    as (d_w' & Hd_w'_in & Hd_w'_id & Hd_w'_ge).
  assert (Hd_w'_eq : d_w' = d_w).
  { apply (nodup_map_d_id_inj st _ _ Hnd Hd_w'_in Hd_w_in).
    rewrite Hd_w'_id. symmetry. exact Hid_w. }
  subst d_w'.
  fold c_w s_w in Hd_w'_ge.
  fold c_j s_j in Hd_w'_ge.
  (* Hd_w'_ge : c_j + s_j ≤ c_w + s_w   (argmax inequality, post identification). *)

  (* === Tool 2: pre-INV at (d_w, d_j). ======================================
     stride_inv st gives |c_w·s_j − c_j·s_w| ≤ S0·(s_w + s_j). *)
  pose proof (HINV d_w d_j Hd_w_in Hd_j_in) as HINV_wj.
  apply Z.abs_le in HINV_wj.
  destruct HINV_wj as [HINV_lo HINV_hi].
  fold c_w c_j s_w s_j S0 in HINV_lo, HINV_hi.

  (* === Tool 3: winner_credit_plus_stake_pos. ===============================
     c_w + s_w > 0. *)
  pose proof (winner_credit_plus_stake_pos order st w st'
                Hwf_orig Hsum Htick d_w Hd_w_in Hid_w) as Hcwsw_pos.
  fold c_w s_w in Hcwsw_pos.

  (* === Tool 4: nonneg stakes. ============================================== *)
  pose proof Hstk_forall as Hstk_forall'.
  rewrite Forall_forall in Hstk_forall'.
  pose proof (Hstk_forall' _ Hd_w_in) as Hs_w_pos.
  pose proof (Hstk_forall' _ Hd_j_in) as Hs_j_pos.
  fold s_w in Hs_w_pos. fold s_j in Hs_j_pos.

  (* === Tool 5: max_stake_third on s_w and s_j. ============================= *)
  unfold max_stake_third_bound in Hmax.
  rewrite Forall_forall in Hmax.
  pose proof (Hmax _ Hd_w_in) as Hmax_w.
  pose proof (Hmax _ Hd_j_in) as Hmax_j.
  fold S0 s_w in Hmax_w. fold S0 s_j in Hmax_j.

  (* === Tool 6: credit_bound_via_stride_state at d_w and d_j. ===============
     |c_w| ≤ (D−2)·s_w + S0,  |c_j| ≤ (D−2)·s_j + S0
     where D = length st. *)
  pose proof (credit_bound_via_stride_state R R_pos st d_w Hwf_orig Hsum HINV Hd_w_in) as Hcb_w.
  pose proof (credit_bound_via_stride_state R R_pos st d_j Hwf_orig Hsum HINV Hd_j_in) as Hcb_j.
  fold c_w s_w S0 in Hcb_w. fold c_j s_j S0 in Hcb_j.
  apply Z.abs_le in Hcb_w.
  apply Z.abs_le in Hcb_j.

  set (D := Z.of_nat (length st)) in *.

  (* Attempt 1: nia with all six tool families. *)
  Fail nia.
  Show.

  (* Attempt 2: bring in argmax-derived chain.
     From Hd_w'_ge: c_j - c_w ≤ s_w - s_j; multiply by s_w (≥ 0):
       c_j · s_w - c_w · s_w ≤ s_w² - s_w · s_j
     Hence
       c_j · s_w - c_w · s_j ≤ s_w² - s_w·s_j + c_w·s_w - c_w·s_j
                              = (s_w − s_j) · (c_w + s_w).
     The goal -S0·s_w ≤ c_w·s_j - c_j·s_w is equivalent to
       c_j · s_w − c_w · s_j ≤ S0 · s_w.
     So we need [(s_w − s_j) · (c_w + s_w) ≤ S0 · s_w].

     Carry this as an explicit assertion (cannot be discharged by nia
     from current context alone; it is the algebraic crux). *)
  Fail (assert (Hcrux : (s_w - s_j) * (c_w + s_w) <= S0 * s_w) by nia).

  (* === STUCK POINT ========================================================
     The remaining obligation reduces (after the argmax algebra) to
       (s_w − s_j) · (c_w + s_w) ≤ S0 · s_w.

     Available facts here:
       * Hd_w'_ge   : c_j + s_j ≤ c_w + s_w
       * HINV_lo/hi : |c_w s_j − c_j s_w| ≤ S0 (s_w + s_j)
       * Hcwsw_pos  : c_w + s_w > 0
       * Hmax_w/j   : 3 s_w ≤ S0,  3 s_j ≤ S0
       * Hcb_w/j    : |c_w| ≤ (D−2) s_w + S0,  |c_j| ≤ (D−2) s_j + S0
       * Hs_w_pos / Hs_j_pos : 0 ≤ s_w, 0 ≤ s_j
       * Hsj_lt_sw  : s_j < s_w
       * Hsum, HINV (still present in symbolic form)

     The LP refutation establishes that the linear feasible region
     defined by these constraints contains states where the crux
     inequality (s_w − s_j)·(c_w + s_w) ≤ S0·s_w is violated, hence
     no [nia]-style combination of these facts will close it.

     What WOULD close it: a tighter upper bound on c_w + s_w —
     specifically c_w + s_w ≤ S0·s_w / (s_w − s_j).  At small s_j and
     D ≥ 7 (strict max_third), the available bound c_w + s_w ≤
     (D−1)·s_w + S0 from [credit_bound_via_stride_state] is too loose
     by a factor of D.

     The empirical screen (65.83 M tick checks on reachable states)
     suggests the residual holds on the [is_valid_cycle_entry] reachable
     manifold but not on arbitrary premise-satisfying states. *)
Admitted.

End Attempt.
