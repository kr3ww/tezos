(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Static-insufficiency record for the SWRR credit bound (cont. 69).

    The sole Section Hypothesis of the credit-bound chain is
    [at_most_one_near2S0_inv] (SwrrSpec.v): on every reachable cycle-entry
    state, at most one delegate has [c + s >= 2*S0].  cont. 67 proved it
    axiom-free for [length st <= 5]; the D >= 6 tail is open.

    cont. 68 established (via the stride counterexample CE2) that NO static
    structural invariant of "stride strength" can IMPLY [at_most_one_near2S0]
    — the gap between "statically admissible" and "true" is exactly
    reachability.

    This file records the sharper, complementary fact discovered cont. 69 and
    proves it AXIOM-FREE: [at_most_one_near2S0] is not even statically
    *self-preserving* (tick-inductive).  That rules out the most direct
    discharge route of all — a one-step induction proving the Hypothesis
    preserves itself — and so confirms that the residual D >= 6 obligation is
    irreducibly a reachability / dynamical property.

    --------------------------------------------------------------------------
    CE3 (the witness, D = 10, S0 = 30):

      stakes  = [1;1;1; 4;4;4;4;4;4; 3]
      credits = [58;58;58; -24;-25;-25;-25;-25;-25;-25]   (Sum = 0)

    This state is fully structural:
      * [wf_state]            (stakes >= 0, ids distinct, S0 = 30 > 0);
      * [sum_credits = 0]     (conservation, [total_credit_zero]);
      * [max_stake_third]     (3*4 = 12 <= 30);
      * the credit window     (-S0 < c < 2*S0 for every delegate);
      * [at_most_one_near2S0] holds — in fact NO delegate is near
        (max c+s = 59 < 60 = 2*S0).

    Yet one [tick] (lowest-id tie-break [order0]) makes the unique winner
    (id 0, the lexicographically-first credit-maximiser) drop by S0 while the
    two OTHER top delegates (ids 1, 2) each rise by their stake to
    c+s = 60 = 2*S0 — so the post-state has TWO near-2*S0 delegates, violating
    [at_most_one_near2S0].

    The mechanism is exactly the "regress" of SwrrSpec.v §3.4: a single
    winner-knockdown of S0 cannot counter up to D-1 losers each crossing the
    threshold from just below.  Conservation forces D >= 10 to absorb the
    compensating negative credit, which is why the property is FREE for
    D <= 5 but the bound for general D needs the dynamics, not a static
    invariant.

    Empirical context (cont. 69 screens, experiments/a2_sweep/):
      * a uniform 200k-trial static-inductiveness screen found ZERO CEs — a
        false negative: uniform credit sampling essentially never places
        three delegates simultaneously at c ~ 2*S0.  CE3 was found by
        targeting that adversarial corner by hand, reinforcing the
        adversarial-sweep-range discipline.
      * every sum-over-delegates Lyapunov candidate (e.g. Phi = sum_d (c+s)_+)
        is O(D), not O(1): bounded growth, but the ceiling scales linearly in
        D, so no sum-potential caps the max at 2*S0.
      * the reachable ceiling max(c+s)/S0 is uniform and < 1.3 across
        D in [3,60] (target 2.0): the Hypothesis is true with a large margin.

    See findings/DIVERGENCE_FINDINGS.md §F-02 and SWRRSpec.tex §3.4. *)

Require Import SwrrSpec.SwrrSpec.
Require Import List ZArith Lia.
Import ListNotations.
Open Scope Z_scope.

(* A concrete, legitimate strict-total tie-break: lowest delegate id wins.
   (The CE works for ANY total order — whichever of the three tied top
   delegates wins, the other two cross — but a concrete [order0] lets the
   whole counterexample be checked by computation.) *)
Definition order0 (a b : delegate) : bool := Nat.ltb a b.

Definition ce3 : state :=
  [ mkDelegateState 0%nat 1 58
  ; mkDelegateState 1%nat 1 58
  ; mkDelegateState 2%nat 1 58
  ; mkDelegateState 3%nat 4 (-24)
  ; mkDelegateState 4%nat 4 (-25)
  ; mkDelegateState 5%nat 4 (-25)
  ; mkDelegateState 6%nat 4 (-25)
  ; mkDelegateState 7%nat 4 (-25)
  ; mkDelegateState 8%nat 4 (-25)
  ; mkDelegateState 9%nat 3 (-25) ].

Definition ce3' : state :=
  [ mkDelegateState 0%nat 1 29
  ; mkDelegateState 1%nat 1 59
  ; mkDelegateState 2%nat 1 59
  ; mkDelegateState 3%nat 4 (-20)
  ; mkDelegateState 4%nat 4 (-21)
  ; mkDelegateState 5%nat 4 (-21)
  ; mkDelegateState 6%nat 4 (-21)
  ; mkDelegateState 7%nat 4 (-21)
  ; mkDelegateState 8%nat 4 (-21)
  ; mkDelegateState 9%nat 3 (-22) ].

(** [at_most_one_near2S0] is NOT preserved by a single [tick], even on a
    fully structural state (well-formed, conservation, max-stake-third, and
    inside the credit window).  Hence the sole credit-bound Hypothesis cannot
    be discharged by static one-step induction; the D >= 6 residual is a
    reachability property.  Axiom-free ([Print Assumptions] is closed). *)
Lemma at_most_one_near2S0_not_tick_inductive :
  exists (st : state) (w : delegate) (st' : state),
    wf_state st
    /\ sum_credits st = 0
    /\ max_stake_third_bound st
    /\ Forall (fun d => - total_stake st < d_credit d
                        /\ d_credit d < 2 * total_stake st) st
    /\ at_most_one_near2S0 st
    /\ tick order0 st = Some (w, st')
    /\ ~ at_most_one_near2S0 st'.
Proof.
  exists ce3, 0%nat, ce3'.
  refine (conj _ (conj _ (conj _ (conj _ (conj _ (conj _ _)))))).
  { (* wf_state *)
    unfold wf_state, ce3.
    split. { repeat constructor; cbn; lia. }
    split. { change (map d_id _) with (seq 0 10)%nat. apply seq_NoDup. }
    cbn; lia. }
  { (* sum_credits = 0 *) vm_compute; reflexivity. }
  { (* max_stake_third_bound *)
    unfold max_stake_third_bound, ce3. repeat constructor; cbn; lia. }
  { (* credit window: -S0 < c < 2*S0 *)
    unfold ce3. repeat constructor; cbn; lia. }
  { (* at_most_one_near2S0 ce3 : nobody is near, so vacuously true *)
    unfold at_most_one_near2S0. intros d1 d2 Hin1 Hin2 Hn1 Hn2. exfalso.
    assert (Ht : total_stake ce3 = 30) by reflexivity. rewrite Ht in Hn1.
    unfold ce3 in Hin1. cbn in Hin1.
    repeat (destruct Hin1 as [<-|Hin1]); cbn in Hn1; lia. }
  { (* tick computes to ce3' *) vm_compute; reflexivity. }
  { (* ~ at_most_one_near2S0 ce3' : ids 1 and 2 are both near 2*S0 *)
    unfold at_most_one_near2S0, ce3'. intro H.
    specialize (H (mkDelegateState 1%nat 1 59) (mkDelegateState 2%nat 1 59)).
    cbn in H.
    assert (H12 : (1 = 2)%nat)
      by (apply H;
          [ right; left; reflexivity
          | right; right; left; reflexivity
          | lia | lia ]).
    discriminate H12. }
Qed.
