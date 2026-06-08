(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(* ⚠ EXCLUDED FROM _CoqProject (cont. 112).  This theory is the ONLY one using
   Stdlib.Reals, so it carries the 4 standard classical-Reals axioms.  C2 is
   CLOSED-not-proven (see notes/C2_HARMONIC.md); this file is kept on disk as a
   banked, reusable PARTIAL result (the reduction + base case + brick), but is NOT
   built — so the SWRR project is strictly 0-axiom project-wide.  To resume C2,
   re-add the [theories/Harmonic.v] line to _CoqProject. *)

(* Harmonic.v — C2: the harmonic credit ceiling  c < H(D)·S0  (UNCONDITIONAL),
   tightening [SwrrSpec.credit_upper_bound_unconditional]'s (D-1)·S0 from LINEAR
   to LOGARITHMIC.  See notes/C2_HARMONIC.md for the full design record.

   F-02 RESOLVED-NEGATIVE killed [c < 2·S0]; this is a genuinely different,
   TRUE target (H(4) = 25/12 > 2, so it does NOT recover 2·S0).  It is the
   tight worst-case deficit of the greedy "emptiest-bucket-first" rule
   (Adler et al., SPAA 2003).  Verify-before-proving (cont. 105,
   test/swrr_harmonic_screen.ml, certified SwrrModel.tick): the bound holds
   with margin ~0.42 across every family; NO counterexample.

   PROOF ARCHITECTURE (cont. 105, Reals route — user-confirmed).  The whole
   bound reduces to a single REAL exponential-potential invariant:

       Phi(st) := Σ_i exp(c_i / S0)   ≤   exp(H(D))           (C2 invariant)

   because exp(max_i c_i / S0) ≤ Phi(st) (one term ≤ a sum of positive terms)
   and exp is increasing, so  Phi ≤ exp(H(D))  ⟹  max_i c_i ≤ H(D)·S0.
   The base MUST be e: log_2 D > H(D) for all D, but ln D < H(D), so only the
   natural base reaches the harmonic target.

   THIS FILE proves the REDUCTION (the easy, COMPLETE, axiom-free-mod-Reals
   half): [credit_le_harmonic_of_Phi] — GIVEN the invariant [Phi st ≤ exp(H(D))],
   every credit is ≤ H(D)·S0.  The invariant itself is the caller-supplied
   premise (an explicit ∀-bound argument, NOT an axiom; the file has 0
   Admitted).  Discharging it on the trajectory
   ([reachable_in_cycle st_entry st → Phi st ≤ exp(H(D))]) is the open core.

   It also proves (cont. 106) the BASE CASE of that invariant induction:
   [Phi_le_exp_harmonic_clean] — a clean entry (all credits 0) has
   [Phi st = INR D ≤ exp(H(D))], via the number fact
   [Rharmonic_exp_lower] ([INR n + 1 ≤ exp(H(n))], i.e. [D ≤ e^{H(D)}]); and the
   per-element ΔΦ brick [incr_term_bound] ([exp q·(exp x − 1) ≤ x·exp(q+x)], the
   pointwise core of [Σ_i x_i e^{p_i}]).  The remaining [reach_step] (per-tick)
   case is the research-grade locus: a single-tick-preserved strengthening of
   [Phi ≤ exp(H(D))] (contraction or stake-credit coupling) — Phi itself is NOT
   single-tick-local (cont. 105 §J: homogeneous Phi rises, harmlessly).

   Screened empirical fact backing the premise (notes/C2_HARMONIC.md §K):
   sup Phi / exp(H(D)) ≈ 0.6–0.76 across geometric ladders, many-tinies
   (D ≤ 1206), homogeneous (D ≤ 100); ZERO boundary crossings.

   ⚠ AXIOM NOTE.  Stdlib [Reals] is AXIOMATIC (classical logic + Dedekind
   completeness).  [Print Assumptions credit_le_harmonic_of_Phi] therefore
   reports 4 standard axioms — [Classical_Prop.classic],
   [functional_extensionality_dep], [ClassicalDedekindReals.sig_not_dec],
   [ClassicalDedekindReals.sig_forall_dec] — NOT "Closed under the global
   context".  These are the universally-accepted classical-real-analysis
   axioms, NOT a SWRR-specific gap; the [c_i/S0] credit-fraction reasoning is
   genuinely real-analytic (exp/ln).  The project's Z-based core
   (fairness/exact-period, [credit_lower_bound], the (D-1)·S0 backstop,
   P1/P2/P4) remains FULLY axiom-free — this OPTIONAL C2 theory is the only one
   carrying the Reals axioms.  See notes/C2_HARMONIC.md "ARCHITECTURE FORK":
   the alternative axiom-preserving route (rational surrogate / integer
   threshold-count over QArith) trades these 4 standard axioms for messier
   algebra + an as-yet-unfound integer count-invariant. *)

From SwrrSpec Require Import SwrrSpec.
From Stdlib Require Import List ZArith Lia Reals Lra.
Import ListNotations.

Section Harmonic.

Local Open Scope R_scope.

(* ---- harmonic number and the exponential potential (over R) ---- *)

(* H(n) = Σ_{k=1}^{n} 1/k. *)
Fixpoint Rharmonic (n : nat) : R :=
  match n with
  | O => 0
  | S k => Rharmonic k + / INR (S k)
  end.

Definition S0R (st : state) : R := IZR (total_stake st).

(* Phi parameterised by an explicit denominator so the per-element fold does
   not re-derive the denominator from the (changing) sublist during induction. *)
Definition Phi_denom (denom : R) (st : state) : R :=
  fold_right (fun d acc => exp (IZR (d_credit d) / denom) + acc) 0 st.

Definition Phi (st : state) : R := Phi_denom (S0R st) st.

(* ---- generic real facts ---- *)

Lemma exp_le_inv : forall a b, exp a <= exp b -> a <= b.
Proof.
  intros a b H. destruct (Rle_lt_dec a b) as [Hle | Hlt]; [exact Hle |].
  apply exp_increasing in Hlt. lra.
Qed.

(* Convexity bound used by the per-tick step (next phase): the increment
   [exp(c_i/S0)·(exp(s_i/S0) − 1)] is controlled by [x_i·exp(p_i)].  Holds for
   all x (from [exp_ineq1_le] at [-x]: 1 − x ≤ exp(-x) = 1/exp x). *)
Lemma exp_minus1_le : forall x, exp x - 1 <= x * exp x.
Proof.
  intro x.
  pose proof (exp_ineq1_le (- x)) as H. rewrite exp_Ropp in H.
  pose proof (exp_pos x) as Hp.
  apply (Rmult_le_compat_r (exp x)) in H; [| lra].
  rewrite Rinv_l in H by lra. nra.
Qed.

(* ---- base-case arithmetic:  D ≤ exp(H(D))  ----

   The clean-entry potential is exactly [INR D] (all credits 0 ⟹ every term is
   [exp 0 = 1]).  For the C2 invariant base case we need [INR D ≤ exp(H(D))].
   We prove the slightly stronger [INR n + 1 ≤ exp(H(n))] by induction, which is
   what makes the step go through: at [S k],
       exp(H(S k)) = exp(H k)·exp(1/(k+1))
                   ≥ (INR k + 1)·(1 + 1/(k+1))            (IH + [exp_ineq1_le])
                   = (INR k + 1) + 1 = INR (S k) + 1.
   (Equivalently [exp(H(n)) ≥ n + 1 ≥ n]; note [H(n) ≥ ln(n+1)] is the analytic
   shadow of this.) *)
Lemma Rharmonic_exp_lower : forall n, INR n + 1 <= exp (Rharmonic n).
Proof.
  induction n as [|k IH].
  - simpl. rewrite exp_0. lra.
  - assert (HSkpos : 0 < INR (S k)) by (apply lt_0_INR; lia).
    assert (HSk : INR (S k) = INR k + 1) by (rewrite S_INR; ring).
    simpl (Rharmonic (S k)). rewrite exp_plus.
    pose proof (exp_ineq1_le (/ INR (S k))) as Hb.
    pose proof (pos_INR k) as Hk.
    pose proof (Rinv_0_lt_compat _ HSkpos) as Hinv.
    assert (Hprod : (INR k + 1) * (1 + / INR (S k)) = INR (S k) + 1).
    { rewrite HSk. field. lra. }
    apply Rle_trans with ((INR k + 1) * (1 + / INR (S k))).
    + rewrite Hprod. lra.
    + apply Rmult_le_compat; [lra | lra | exact IH | exact Hb].
Qed.

(* ---- per-element increment brick (the directive's "use exp_minus1_le") ----

   For one delegate, the per-tick credit-increment term [exp(q)·(exp(x) − 1)]
   (with [q = c_i/S0], [x = s_i/S0]) is dominated by [x·exp(q + x) = x·exp(p_i)].
   Summed over delegates this is the LHS of the per-tick bound
       ΔΦ ≤ Σ_i x_i·exp(p_i) − (1 − 1/e)·exp(p_w)
   (notes/C2_HARMONIC.md "per-tick inequality").  This is the pointwise core;
   the ΔΦ identity that ties it to [tick] (winner deducts S0) and the
   contraction/coupling that closes the invariant are the open next phase. *)
Lemma incr_term_bound : forall q x, exp q * (exp x - 1) <= x * exp (q + x).
Proof.
  intros q x. rewrite exp_plus.
  pose proof (exp_minus1_le x) as H. pose proof (exp_pos q) as Hp.
  apply (Rmult_le_compat_l (exp q)) in H; [| lra].
  replace (x * (exp q * exp x)) with (exp q * (x * exp x)) by ring.
  exact H.
Qed.

Lemma Phi_denom_nonneg : forall denom st, 0 <= Phi_denom denom st.
Proof.
  intros denom st. induction st as [| d rest IH]; simpl; [lra |].
  pose proof (exp_pos (IZR (d_credit d) / denom)). lra.
Qed.

(* Each delegate's term is dominated by the whole potential (one nonneg term
   ≤ the sum). *)
Lemma Phi_denom_ge_term : forall denom st d,
  In d st -> exp (IZR (d_credit d) / denom) <= Phi_denom denom st.
Proof.
  intros denom st d Hin. induction st as [| a rest IH]; simpl in *; [contradiction |].
  destruct Hin as [Heq | Hin].
  - subst a. pose proof (Phi_denom_nonneg denom rest). lra.
  - pose proof (exp_pos (IZR (d_credit a) / denom)). pose proof (IH Hin). lra.
Qed.

(* ---- base case of the C2 invariant: clean entry ----

   At a cycle entry with all credits 0 (LaTeX [clean_genesis]; Rocq
   [is_valid_cycle_entry]'s base constructor), every term is [exp 0 = 1], so
   [Phi st = INR (length st) = D], and [D ≤ exp(H(D))] by [Rharmonic_exp_lower].
   This discharges the base case of the eventual induction
   [is_valid_cycle_entry st → Phi st ≤ exp(H(length st))]; the [reach_step]
   (per-[tick]) case is the open core. *)

Lemma Phi_denom_all_zero : forall denom st,
  (forall d, In d st -> d_credit d = 0%Z) ->
  Phi_denom denom st = INR (length st).
Proof.
  intros denom st Hz. induction st as [| d rest IH]; [reflexivity |].
  cbn [length].
  change (Phi_denom denom (d :: rest))
    with (exp (IZR (d_credit d) / denom) + Phi_denom denom rest).
  rewrite IH by (intros d' Hd'; apply Hz; right; exact Hd').
  rewrite (Hz d (or_introl eq_refl)).
  replace (IZR 0) with 0 by reflexivity.
  rewrite S_INR. unfold Rdiv. rewrite Rmult_0_l, exp_0. ring.
Qed.

Lemma Phi_clean_entry_eq : forall st,
  (forall d, In d st -> d_credit d = 0%Z) -> Phi st = INR (length st).
Proof. intros st Hz. unfold Phi. apply Phi_denom_all_zero; exact Hz. Qed.

Theorem Phi_le_exp_harmonic_clean : forall st,
  (forall d, In d st -> d_credit d = 0%Z) ->
  Phi st <= exp (Rharmonic (length st)).
Proof.
  intros st Hz. rewrite (Phi_clean_entry_eq st Hz).
  pose proof (Rharmonic_exp_lower (length st)). lra.
Qed.

(* =========================================================================
   The C2 REDUCTION (complete, axiom-free).

   Given the exponential-potential invariant [Phi st ≤ exp (H(D))], every
   delegate credit is bounded by H(D)·S0.  This is the analogue of the
   (deleted, F-02) [credit_upper_bound_via_*] interfaces, but for a TRUE
   invariant: the premise is supplied by the caller, the conclusion is the
   harmonic ceiling, and the whole lemma carries ZERO axioms.
   ========================================================================= *)

Theorem credit_le_harmonic_of_Phi : forall st,
  (total_stake st > 0)%Z ->
  Phi st <= exp (Rharmonic (length st)) ->
  Forall (fun d => IZR (d_credit d) <= Rharmonic (length st) * S0R st) st.
Proof.
  intros st Hpos Hinv. apply Forall_forall. intros d Hd.
  assert (HS0 : 0 < S0R st) by (unfold S0R; apply IZR_lt; lia).
  assert (HS0ne : S0R st <> 0) by lra.
  (* term ≤ Phi ≤ exp(H(D)) *)
  pose proof (Phi_denom_ge_term (S0R st) st d Hd) as Hterm.
  unfold Phi in Hinv.
  assert (Hexp : exp (IZR (d_credit d) / S0R st) <= exp (Rharmonic (length st)))
    by lra.
  apply exp_le_inv in Hexp.
  (* c/S0 ≤ H ⟹ c ≤ H·S0 (S0 > 0) *)
  assert (Hc : IZR (d_credit d) = IZR (d_credit d) / S0R st * S0R st)
    by (field; exact HS0ne).
  rewrite Hc. apply Rmult_le_compat_r; [lra | exact Hexp].
Qed.

End Harmonic.
