(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(* SwrrMtf.v — move-to-front (proto-faithful, DYNAMIC tie-break) semantics
   and the phantom-invariant route to the credit upper bound (cont. 85).

   Motivation (see notes/DYNAMICAL_ATTACK.md cont. 84/85).  The base spec
   [SwrrSpec.v] models the tie-break as an ABSTRACT STATIC order, so the
   credit bound must hold for EVERY order, forcing the loose [2·S0] ceiling
   and admitting adversarial counterexamples.  The proto's ACTUAL tie-break
   is move-to-front (among equal [c+s] the earliest in the credit list wins;
   the winner is consed to the front).  This is DYNAMIC — no static order can
   express it — and empirically much tighter than the abstract 2·S0 (proto
   probe: ceiling ~1.46·S0, ZERO delegates ever at [c+s >= 2·S0]; the older
   "1.23·S0" was an under-explored D<=8 figure, corrected cont. 92 — see
   notes/P_CHARACTERIZATION.md §5.3).  This theory models it and aims to
   discharge [at_most_one_near2S0] from a move-to-front structural invariant
   (the "phantom" P of SwrrSpec.v's reduction frame). *)

From SwrrSpec Require Import SwrrSpec.
From Stdlib Require Import List ZArith Lia Permutation.
Import ListNotations.
Open Scope Z_scope.

(* =========================================================================
   § A — Minimum-stake realism (kept per design discussion; INERT for the
   credit bound by scale-invariance, but true on mainnet and recorded).

   [min_stake_bound s_min st] : every delegate stakes at least [s_min].
   It yields [S0 >= D · s_min] (D = number of delegates).  NB this does NOT
   help the credit bound: the SWRR dynamics depend only on the weight vector
   [s_d / S0] and credits scale linearly with S0, so any counterexample with
   tiny stakes rescales to one with all stakes >= s_min (verified by Compute:
   [1,1,3,3,3] and [100,100,300,300,300] produce identical winner sequences).
   ========================================================================= *)

Definition min_stake_bound (s_min : Z) (st : state) : Prop :=
  Forall (fun d => s_min <= d_stake d) st.

Lemma min_stake_total : forall s_min st,
  min_stake_bound s_min st ->
  Z.of_nat (length st) * s_min <= total_stake st.
Proof.
  intros s_min st H. rewrite total_stake_as_fold_right.
  induction st as [|d r IH]; [cbn; lia|].
  inversion H as [|x l Hd Hr Heq]; subst.
  cbn [length fold_right]. rewrite Nat2Z.inj_succ.
  specialize (IH Hr). nia.
Qed.

(* =========================================================================
   § B — Move-to-front operational semantics.

   The credit DYNAMICS are identical to [SwrrSpec.tick] (increment c += s for
   all; winner's credit -= S0); only (1) the tie-break is "earliest in list
   among credit-maximisers" (no abstract order), and (2) the winner is moved
   to the FRONT of the list after the deduction.  So [tick_mtf st] is a
   PERMUTATION of the record multiset a static tick would produce.
   ========================================================================= *)

(* Earliest credit-maximiser of a list (switches only on STRICTLY greater
   credit, so the first maximiser is kept — that is the list-position
   tie-break). *)
Definition mtf_pick (st : state) : option delegate :=
  match st with
  | [] => None
  | d :: rest =>
      Some (d_id (fold_left
        (fun cur d' => if Z.gtb (d_credit d') (d_credit cur) then d' else cur)
        rest d))
  end.

(* Deduct [s0] from the winner's credit (leaves list order unchanged). *)
Definition deduct_winner (w : delegate) (s0 : Z) (st : state) : state :=
  map (fun d => if Nat.eqb (d_id d) w
                then mkDelegateState (d_id d) (d_stake d) (d_credit d - s0)
                else d) st.

(* Move the (unique, by NoDup) delegate [w] to the front of the list. *)
Definition move_to_front (w : delegate) (st : state) : state :=
  filter (fun d => Nat.eqb (d_id d) w) st
  ++ filter (fun d => negb (Nat.eqb (d_id d) w)) st.

Definition tick_mtf (st : state) : option (delegate * state) :=
  let ci := credit_increment st in
  match mtf_pick ci with
  | None => None
  | Some w => Some (w, move_to_front w (deduct_winner w (total_stake ci) ci))
  end.

(* =========================================================================
   § C — Sanity: tick_mtf on the cap-respecting clean entry [1,1,3,3,3].
   Expected: increment gives credits = stakes [1,1,3,3,3]; earliest max is
   id 2 (credit 3); s0 = 11; winner id 2 -> credit 3 - 11 = -8, moved to
   front; the losers keep their incremented credit (c + s).
   ========================================================================= *)

Definition stA : state :=
  [mkDelegateState 0%nat 1 0; mkDelegateState 1%nat 1 0; mkDelegateState 2%nat 3 0;
   mkDelegateState 3%nat 3 0; mkDelegateState 4%nat 3 0].

Compute (tick_mtf stA).

(* =========================================================================
   § D — Phantom-invariant hunt: the credit-SORTED candidate is FALSE.

   The natural move-to-front phantom would be "the credit list stays sorted
   ascending" (recent winners — low credit after their -S0 drop — at the
   front).  It holds for several ticks but FAILS: along the [1,1,3,3,3]
   trajectory the list order is the RECENCY order (last winner consed to
   front), which is NOT the credit order.  At step 6 the front delegate
   carries credit -4 while a later delegate carries -5, so the list is not
   credit-ascending (and the front is not even the minimum).

   Consequence: the move-to-front phantom that would discharge
   [at_most_one_near2S0] is NOT the simple credit-sorted invariant; it must
   encode the weaker recency/credit relationship (akin to the M-drift bound).
   Identifying it is the open crux of the move-to-front route.  Recorded as a
   machine-checked negative witness so the dead candidate is not re-walked.
   ========================================================================= *)

Fixpoint run_mtf (n : nat) (st : state) : state :=
  match n with
  | O => st
  | S k => match tick_mtf st with Some (_, st') => run_mtf k st' | None => st end
  end.

Definition creds_in_list_order (st : state) : list Z := map d_credit st.

(* The credit list is NOT sorted ascending at step 6: the recency-ordered
   front (-4) exceeds a later entry (-5). *)
Example mtf_list_not_credit_sorted :
  creds_in_list_order (run_mtf 6 stA) = [-4; -5; -5; 7; 7].
Proof. vm_compute. reflexivity. Qed.

(* The orbit is S0-periodic under move-to-front too (consistent with the
   abstract [orbit_periodic_at_total_stake]): all credits return to 0. *)
Example mtf_orbit_periodic_stA :
  creds_in_list_order (run_mtf 11 stA) = [0; 0; 0; 0; 0].
Proof. vm_compute. reflexivity. Qed.

(* =========================================================================
   § E — REMOVED (cont. 104).

   This section instantiated the (now-deleted) transition-parametric
   credit-upper-bound closure [SwrrSpec.credit_upper_bound_via_transition]
   for the proto move-to-front rule [tick_mtf]
   ([credit_upper_bound_mtf_via_transition], plus its support:
   [credit_upper_step_mtf] and the [tick_mtf] faithfulness lemmas
   [tick_mtf_preserves_wf]/[_total_stake]/[_max_stake_third],
   [tick_mtf_state_correspondence], [tick_mtf_winner_*], and the
   [mtf_pick]/[move_to_front]/[deduct_winner] algebra they relied on).

   It was the move-to-front arm of the dead [c < 2·S0] framework, which
   cont. 104 deleted OUTRIGHT: [c < 2·S0] is FALSE under
   [max_stake_third_bound] alone (clean-entry CE reaches c = 2.045·S0 on the
   real [tick] AND [tick_mtf]; notes/witness6b.v).  F-02 is RESOLVED-NEGATIVE.
   The proto tie-break is validated against proto by the EXTRACTION +
   conformance path (SwrrModel.tick ≡ proto), not by these abstract lemmas.
   See findings/DIVERGENCE_FINDINGS.md §F-02 + notes/F02_SYNTHESIS.md.

   §A–D above (the [tick_mtf] definition, the sanity Compute, and the
   credit-SORTED-invariant-is-FALSE experiment) remain as the standalone
   move-to-front documentation.
   ========================================================================= *)

