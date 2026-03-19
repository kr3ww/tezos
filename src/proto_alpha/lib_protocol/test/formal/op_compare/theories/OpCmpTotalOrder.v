(** OpCmpTotalOrder — [compare_weight] is a strict total order.

    Five main theorems:
      compare_weight_refl     : compare_weight w w = Eq
      compare_weight_antisym  : compare_weight w1 w2 = CompOpp (compare_weight w2 w1)
      compare_weight_trans    : Lt; Lt -> Lt
      compare_weight_trans_gt : Gt; Gt -> Gt
      compare_weight_total    : = Eq \/ = Lt \/ = Gt

    The manager transitivity proof (the crux) uses [nlinarith] on the
    cross-multiplication inequality:
      fee1*gas2 > fee2*gas1  ∧  fee2*gas3 > fee3*gas2
      → fee1*gas3 > fee3*gas1   (when gas1,gas2,gas3 > 0) *)

From Stdlib Require Import ZArith List Lia.
From OpCmpSpec Require Import OpCmpTypes OpCmpFunction.

Open Scope Z_scope.

(** ================================================================= *)
(** 1. Lemmas on [cmp_Z] and [cmp_nat]                                *)
(** ================================================================= *)

Lemma cmp_Z_refl : forall z, cmp_Z z z = Eq.
Proof. intro z. unfold cmp_Z. apply Z.compare_refl. Qed.

Lemma cmp_Z_antisym : forall z1 z2, cmp_Z z1 z2 = CompOpp (cmp_Z z2 z1).
Proof. intros. unfold cmp_Z. apply Z.compare_antisym. Qed.

Lemma cmp_Z_trans_lt : forall z1 z2 z3,
    cmp_Z z1 z2 = Lt -> cmp_Z z2 z3 = Lt -> cmp_Z z1 z3 = Lt.
Proof.
  intros z1 z2 z3 H1 H2. unfold cmp_Z in *.
  rewrite Z.compare_lt_iff in H1, H2.
  rewrite Z.compare_lt_iff. lia.
Qed.

Lemma cmp_nat_refl : forall n, cmp_nat n n = Eq.
Proof. intro. unfold cmp_nat. apply Nat.compare_refl. Qed.

Lemma cmp_nat_antisym : forall n1 n2, cmp_nat n1 n2 = CompOpp (cmp_nat n2 n1).
Proof. intros. unfold cmp_nat. apply Nat.compare_antisym. Qed.

Lemma cmp_nat_trans_lt : forall n1 n2 n3,
    cmp_nat n1 n2 = Lt -> cmp_nat n2 n3 = Lt -> cmp_nat n1 n3 = Lt.
Proof.
  intros n1 n2 n3 H1 H2. unfold cmp_nat in *.
  rewrite Nat.compare_lt_iff in H1, H2.
  rewrite Nat.compare_lt_iff. lia.
Qed.

Lemma cmp_nat_trans_gt : forall n1 n2 n3,
    cmp_nat n1 n2 = Gt -> cmp_nat n2 n3 = Gt -> cmp_nat n1 n3 = Gt.
Proof.
  intros n1 n2 n3 H1 H2. unfold cmp_nat in *.
  rewrite Nat.compare_gt_iff in H1, H2.
  rewrite Nat.compare_gt_iff. lia.
Qed.

(** ================================================================= *)
(** 2. [cmp_lexico] helpers                                            *)
(** ================================================================= *)

Lemma cmp_lexico_Eq : forall c, cmp_lexico Eq c = c.
Proof. reflexivity. Qed.

Lemma cmp_lexico_neq : forall c1 c2, c1 <> Eq -> cmp_lexico c1 c2 = c1.
Proof.
  intros c1 c2 H. destruct c1.
  - exfalso. apply H. reflexivity.
  - reflexivity.
  - reflexivity.
Qed.

Lemma cmp_lexico_antisym : forall c1 c2,
    cmp_lexico (CompOpp c1) (CompOpp c2) = CompOpp (cmp_lexico c1 c2).
Proof. destruct c1, c2; reflexivity. Qed.

(** ================================================================= *)
(** 3. [cmp_reverse] helpers                                           *)
(** ================================================================= *)

Lemma cmp_reverse_nat_refl : forall n, cmp_reverse (cmp_nat n n) = Eq.
Proof. intro n. rewrite cmp_nat_refl. reflexivity. Qed.

Lemma cmp_reverse_nat_antisym : forall n1 n2,
    cmp_reverse (cmp_nat n1 n2) = CompOpp (cmp_reverse (cmp_nat n2 n1)).
Proof.
  intros. unfold cmp_reverse. rewrite cmp_nat_antisym.
  destruct (cmp_nat n2 n1); reflexivity.
Qed.

Lemma cmp_reverse_nat_trans_lt : forall n1 n2 n3,
    cmp_reverse (cmp_nat n1 n2) = Lt ->
    cmp_reverse (cmp_nat n2 n3) = Lt ->
    cmp_reverse (cmp_nat n1 n3) = Lt.
Proof.
  intros n1 n2 n3. unfold cmp_reverse, cmp_nat.
  destruct (Nat.compare n1 n2) eqn:H12;
  destruct (Nat.compare n2 n3) eqn:H23; intros Hlt1 Hlt2; try discriminate.
  (* only Gt/Gt survives — n2 < n1 and n3 < n2 *)
  rewrite Nat.compare_gt_iff in H12, H23.
  assert (n3 < n1)%nat by lia.
  destruct (Nat.compare n1 n3) eqn:Hres.
  - rewrite Nat.compare_eq_iff in Hres. lia.
  - rewrite Nat.compare_lt_iff in Hres. lia.
  - reflexivity.
Qed.

(** ================================================================= *)
(** 4. [cmp_list_Z] and [cmp_list_nat]                                *)
(** ================================================================= *)

Lemma cmp_list_Z_refl : forall l, cmp_list_Z l l = Eq.
Proof.
  induction l; simpl. reflexivity.
  rewrite cmp_Z_refl. simpl. exact IHl.
Qed.

Lemma cmp_list_Z_antisym : forall l1 l2,
    cmp_list_Z l1 l2 = CompOpp (cmp_list_Z l2 l1).
Proof.
  induction l1 as [|a t1 IH]; intros [|b t2]; simpl; try reflexivity.
  rewrite (cmp_Z_antisym a b).
  destruct (cmp_Z b a); simpl. apply IH. reflexivity. reflexivity.
Qed.

Lemma cmp_list_Z_trans_lt : forall l1 l2 l3,
    cmp_list_Z l1 l2 = Lt -> cmp_list_Z l2 l3 = Lt -> cmp_list_Z l1 l3 = Lt.
Proof.
  induction l1 as [|a t1 IH]; intros [|b t2] [|c t3]; simpl; intros H12 H23;
    try discriminate.
  - reflexivity.
  - unfold cmp_lexico in *.
    destruct (cmp_Z a b) eqn:Hab; destruct (cmp_Z b c) eqn:Hbc; try discriminate.
    + unfold cmp_Z in Hab, Hbc. apply Z.compare_eq in Hab, Hbc. subst.
      rewrite cmp_Z_refl. simpl. eapply IH; eassumption.
    + unfold cmp_Z in Hab. apply Z.compare_eq in Hab. subst. rewrite Hbc. reflexivity.
    + unfold cmp_Z in Hbc. apply Z.compare_eq in Hbc. subst. rewrite Hab. reflexivity.
    + rewrite (cmp_Z_trans_lt _ _ _ Hab Hbc). reflexivity.
Qed.

Lemma cmp_list_nat_refl : forall l, cmp_list_nat l l = Eq.
Proof.
  induction l; simpl. reflexivity.
  rewrite cmp_nat_refl. simpl. exact IHl.
Qed.

Lemma cmp_list_nat_antisym : forall l1 l2,
    cmp_list_nat l1 l2 = CompOpp (cmp_list_nat l2 l1).
Proof.
  induction l1 as [|a t1 IH]; intros [|b t2]; simpl; try reflexivity.
  rewrite (cmp_nat_antisym a b).
  destruct (cmp_nat b a); simpl. apply IH. reflexivity. reflexivity.
Qed.

Lemma cmp_list_Z_Eq : forall l1 l2, cmp_list_Z l1 l2 = Eq -> l1 = l2.
Proof.
  induction l1 as [|a t1 IH]; intros [|b t2]; simpl; intros H; try discriminate.
  - reflexivity.
  - unfold cmp_lexico in H.
    destruct (cmp_Z a b) eqn:Hab; try discriminate.
    unfold cmp_Z in Hab. apply Z.compare_eq in Hab. subst.
    f_equal. apply IH. exact H.
Qed.

Lemma cmp_list_nat_trans_lt : forall l1 l2 l3,
    cmp_list_nat l1 l2 = Lt -> cmp_list_nat l2 l3 = Lt -> cmp_list_nat l1 l3 = Lt.
Proof.
  induction l1 as [|a t1 IH]; intros [|b t2] [|c t3]; simpl; intros H12 H23;
    try discriminate.
  - reflexivity.
  - unfold cmp_lexico in *.
    destruct (cmp_nat a b) eqn:Hab; destruct (cmp_nat b c) eqn:Hbc; try discriminate.
    + unfold cmp_nat in Hab, Hbc. apply Nat.compare_eq in Hab, Hbc. subst.
      rewrite cmp_nat_refl. simpl. eapply IH; eassumption.
    + unfold cmp_nat in Hab. apply Nat.compare_eq in Hab. subst. rewrite Hbc. reflexivity.
    + unfold cmp_nat in Hbc. apply Nat.compare_eq in Hbc. subst. rewrite Hab. reflexivity.
    + rewrite (cmp_nat_trans_lt _ _ _ Hab Hbc). reflexivity.
Qed.

(** ================================================================= *)
(** 5. [cmp_round_infos]                                              *)
(** ================================================================= *)

Lemma cmp_round_infos_refl : forall l r,
    cmp_round_infos l r l r = Eq.
Proof.
  intros. unfold cmp_round_infos, cmp_lexico.
  rewrite cmp_Z_refl. simpl. apply cmp_Z_refl.
Qed.

Lemma cmp_round_infos_antisym : forall l1 r1 l2 r2,
    cmp_round_infos l1 r1 l2 r2 = CompOpp (cmp_round_infos l2 r2 l1 r1).
Proof.
  intros. unfold cmp_round_infos.
  rewrite (cmp_Z_antisym l1 l2).
  destruct (cmp_Z l2 l1); simpl. apply cmp_Z_antisym. reflexivity. reflexivity.
Qed.

Lemma cmp_round_infos_trans_lt : forall l1 r1 l2 r2 l3 r3,
    cmp_round_infos l1 r1 l2 r2 = Lt ->
    cmp_round_infos l2 r2 l3 r3 = Lt ->
    cmp_round_infos l1 r1 l3 r3 = Lt.
Proof.
  intros l1 r1 l2 r2 l3 r3.
  unfold cmp_round_infos, cmp_lexico.
  destruct (cmp_Z l1 l2) eqn:Hl12; destruct (cmp_Z l2 l3) eqn:Hl23;
    intros H12 H23; try discriminate.
  - apply Z.compare_eq in Hl12, Hl23. subst.
    rewrite cmp_Z_refl. simpl. eapply cmp_Z_trans_lt; eassumption.
  - apply Z.compare_eq in Hl12. subst. rewrite Hl23. reflexivity.
  - apply Z.compare_eq in Hl23. subst. rewrite Hl12. reflexivity.
  - rewrite (cmp_Z_trans_lt _ _ _ Hl12 Hl23). reflexivity.
Qed.

(** Utility: extract Eq from round_infos when cmp_lexico expands to Eq *)
Lemma round_infos_eq : forall l1 r1 l2 r2,
    cmp_round_infos l1 r1 l2 r2 = Eq -> l1 = l2 /\ r1 = r2.
Proof.
  intros. unfold cmp_round_infos, cmp_lexico in H.
  destruct (cmp_Z l1 l2) eqn:Hl; try discriminate.
  apply Z.compare_eq in Hl.
  destruct (cmp_Z r1 r2) eqn:Hr; try discriminate.
  apply Z.compare_eq in Hr. split; assumption.
Qed.

(** ================================================================= *)
(** 6. Irreflexivity                                                   *)
(** ================================================================= *)

Theorem compare_weight_refl : forall w, compare_weight w w = Eq.
Proof.
  intro w. unfold compare_weight. rewrite cmp_nat_refl. simpl.
  destruct w; simpl.
  (* OW_preattestation *)
  - rewrite cmp_round_infos_refl. simpl. apply cmp_reverse_nat_refl.
  (* OW_attestation *)
  - rewrite cmp_round_infos_refl. simpl. rewrite cmp_nat_refl. simpl. apply cmp_nat_refl.
  (* OW_aggregate *)
  - rewrite cmp_round_infos_refl. simpl. apply cmp_list_nat_refl.
  (* OW_proposals *)
  - rewrite cmp_Z_refl. simpl. apply cmp_list_Z_refl.
  (* OW_ballot *)
  - rewrite cmp_Z_refl. simpl. apply cmp_list_Z_refl.
  (* OW_double_consensus *)
  - apply cmp_round_infos_refl.
  (* OW_double_baking *)
  - rewrite cmp_round_infos_refl. simpl. apply cmp_list_Z_refl.
  (* OW_dal_entrapment *)
  - rewrite cmp_Z_refl. simpl. apply cmp_nat_refl.
  (* OW_vdf_revelation *)
  - apply cmp_list_Z_refl.
  (* OW_seed_nonce *)
  - apply cmp_Z_refl.
  (* OW_activate_account *)
  - apply cmp_list_Z_refl.
  (* OW_drain_delegate *)
  - apply cmp_list_Z_refl.
  (* OW_manager *)
  - unfold effective_gas. destruct (z0 <=? 0); rewrite Z.compare_refl; simpl; apply cmp_list_Z_refl.
  (* OW_noop *)
  - reflexivity.
Qed.

(** ================================================================= *)
(** 7. Antisymmetry                                                    *)
(** ================================================================= *)

(** Tactic shorthand for the common pattern in cross-round cases *)
Ltac antisym_round_case :=
  rewrite cmp_round_infos_antisym;
  destruct (cmp_round_infos _ _ _ _); reflexivity.

Theorem compare_weight_antisym : forall w1 w2,
    compare_weight w1 w2 = CompOpp (compare_weight w2 w1).
Proof.
  intros w1 w2. unfold compare_weight.
  rewrite (cmp_nat_antisym (pass_of w1) (pass_of w2)).
  destruct (cmp_nat (pass_of w2) (pass_of w1)) eqn:Hp; simpl; try reflexivity.
  apply Nat.compare_eq in Hp.
  (* Same pass: dispatch by constructor. The pass equality constrains
     which constructor pairs can occur. *)
  destruct w1; destruct w2; simpl in Hp |- *; try discriminate; try reflexivity.
  (* ── Consensus: subgoal order from destruct = (w1,w2) pairs in constructor order ── *)
  (* preat × preat *)
  - rewrite (cmp_round_infos_antisym z z0 z1 z2).
    destruct (cmp_round_infos z1 z2 z z0); simpl.
    + apply cmp_reverse_nat_antisym. + reflexivity. + reflexivity.
  (* preat × attest *)
  - antisym_round_case.
  (* preat × agg *)
  - antisym_round_case.
  (* attest × preat *)
  - antisym_round_case.
  (* attest × attest *)
  - rewrite (cmp_round_infos_antisym z z0 z1 z2).
    destruct (cmp_round_infos z1 z2 z z0) eqn:Hr; simpl.
    + destruct (cmp_reverse (cmp_nat n n1)) eqn:Hs;
      destruct (cmp_reverse (cmp_nat n1 n)) eqn:Hs';
      try (pose proof (cmp_reverse_nat_antisym n n1) as Hc;
           rewrite Hs, Hs' in Hc; simpl in Hc; discriminate);
      simpl; first [reflexivity | apply cmp_nat_antisym | apply Nat.compare_antisym].
    + reflexivity. + reflexivity.
  (* attest × agg *)
  - antisym_round_case.
  (* agg × preat *)
  - antisym_round_case.
  (* agg × attest *)
  - antisym_round_case.
  (* agg × agg *)
  - rewrite (cmp_round_infos_antisym z z0 z1 z2).
    destruct (cmp_round_infos z1 z2 z z0); simpl.
    + apply cmp_list_nat_antisym. + reflexivity. + reflexivity.
  (* ── Voting: proposals×ballot and ballot×proposals handled by try reflexivity ── *)
  (* proposals × proposals *)
  - rewrite (cmp_Z_antisym z z0). destruct (cmp_Z z0 z); simpl.
    + apply cmp_list_Z_antisym. + reflexivity. + reflexivity.
  (* ballot × ballot *)
  - rewrite (cmp_Z_antisym z z0). destruct (cmp_Z z0 z); simpl.
    + apply cmp_list_Z_antisym. + reflexivity. + reflexivity.
  (* ── Anonymous: same-kind pairs in constructor order ── *)
  (* dbl_cons × dbl_cons *)
  - apply cmp_round_infos_antisym.
  (* dbl_baking × dbl_baking *)
  - rewrite (cmp_round_infos_antisym z z0 z1 z2).
    destruct (cmp_round_infos z1 z2 z z0); simpl.
    + apply cmp_list_Z_antisym. + reflexivity. + reflexivity.
  (* dal_entrap × dal_entrap *)
  - rewrite (cmp_Z_antisym z z0). destruct (cmp_Z z0 z); simpl.
    + apply cmp_nat_antisym. + reflexivity. + reflexivity.
  (* vdf × vdf *)
  - apply cmp_list_Z_antisym.
  (* seed_nonce × seed_nonce *)
  - apply cmp_Z_antisym.
  (* activate × activate *)
  - apply cmp_list_Z_antisym.
  (* drain × drain *)
  - apply cmp_list_Z_antisym.
  (* safety net for any remaining cross-anon *)
  all: try reflexivity; try discriminate.
  (* ── Manager ── *)
  - unfold compare_manager_weight.
    set (g1 := effective_gas z0). set (g2 := effective_gas z2).
    rewrite (cmp_Z_antisym (z * g2) (z1 * g1)).
    destruct (cmp_Z (z1 * g1) (z * g2)); simpl.
    + apply cmp_list_Z_antisym. + reflexivity. + reflexivity.
Qed.

(** ================================================================= *)
(** 8. Transitivity                                                    *)
(** ================================================================= *)

(** Manager transitivity: the key nonlinear lemma.
    If fee1/g1 < fee2/g2 and fee2/g2 < fee3/g3 (encoded via cross-mul),
    then fee1/g1 < fee3/g3.  Proved by [nlinarith]. *)
Lemma manager_cross_mul_trans : forall fee1 g1 fee2 g2 fee3 g3 : Z,
    g1 > 0 -> g2 > 0 -> g3 > 0 ->
    fee1 * g2 < fee2 * g1 ->
    fee2 * g3 < fee3 * g2 ->
    fee1 * g3 < fee3 * g1.
Proof.
  intros fee1 g1 fee2 g2 fee3 g3 Hg1 Hg2 Hg3 H1 H2.
  assert (Hg1' : 0 < g1) by lia. assert (Hg2' : 0 < g2) by lia. assert (Hg3' : 0 < g3) by lia.
  assert (A1 : fee1 * g2 * g3 < fee2 * g1 * g3).
  { exact (proj1 (Z.mul_lt_mono_pos_r g3 (fee1*g2) (fee2*g1) Hg3') H1). }
  assert (A2 : fee2 * g3 * g1 < fee3 * g2 * g1).
  { exact (proj1 (Z.mul_lt_mono_pos_r g1 (fee2*g3) (fee3*g2) Hg1') H2). }
  assert (A : (fee1 * g3) * g2 < (fee3 * g1) * g2) by lia.
  exact (proj2 (Z.mul_lt_mono_pos_r g2 (fee1*g3) (fee3*g1) Hg2') A).
Qed.

Lemma manager_cross_mul_eq_lt : forall fee1 g1 fee2 g2 fee3 g3 : Z,
    g1 > 0 -> g2 > 0 -> g3 > 0 ->
    fee1 * g2 = fee2 * g1 ->
    fee2 * g3 < fee3 * g2 ->
    fee1 * g3 < fee3 * g1.
Proof.
  intros fee1 g1 fee2 g2 fee3 g3 Hg1 Hg2 Hg3 H1 H2.
  assert (Hg1' : 0 < g1) by lia. assert (Hg2' : 0 < g2) by lia.
  assert (A2 : fee2 * g3 * g1 < fee3 * g2 * g1).
  { exact (proj1 (Z.mul_lt_mono_pos_r g1 (fee2*g3) (fee3*g2) Hg1') H2). }
  assert (Heq : fee2 * g3 * g1 = fee1 * g2 * g3).
  { replace (fee1 * g2) with (fee2 * g1) by lia. ring. }
  assert (A : (fee1 * g3) * g2 < (fee3 * g1) * g2) by lia.
  exact (proj2 (Z.mul_lt_mono_pos_r g2 (fee1*g3) (fee3*g1) Hg2') A).
Qed.

Lemma manager_cross_mul_lt_eq : forall fee1 g1 fee2 g2 fee3 g3 : Z,
    g1 > 0 -> g2 > 0 -> g3 > 0 ->
    fee1 * g2 < fee2 * g1 ->
    fee2 * g3 = fee3 * g2 ->
    fee1 * g3 < fee3 * g1.
Proof.
  intros fee1 g1 fee2 g2 fee3 g3 Hg1 Hg2 Hg3 H1 H2.
  assert (Hg2' : 0 < g2) by lia. assert (Hg3' : 0 < g3) by lia.
  assert (A1 : fee1 * g2 * g3 < fee2 * g1 * g3).
  { exact (proj1 (Z.mul_lt_mono_pos_r g3 (fee1*g2) (fee2*g1) Hg3') H1). }
  assert (Heq : fee2 * g1 * g3 = fee3 * g1 * g2).
  { transitivity (fee2 * g3 * g1). ring. rewrite H2. ring. }
  assert (A : (fee1 * g3) * g2 < (fee3 * g1) * g2) by lia.
  exact (proj2 (Z.mul_lt_mono_pos_r g2 (fee1*g3) (fee3*g1) Hg2') A).
Qed.

Lemma effective_gas_pos : forall g, effective_gas g > 0.
Proof. intro g. unfold effective_gas. destruct (g <=? 0) eqn:H; lia. Qed.

(** Tactic for same-round-info cases in transitivity *)
Ltac round_eq_subst Hr :=
  apply round_infos_eq in Hr; destruct Hr as [Hl Hr]; subst.

(** ================================================================= *)
(** Per-pass transitivity — each Admitted, proved in sub-lemmas later  *)
(** ================================================================= *)

(** ================================================================= *)
(** Consensus transitivity helpers                                    *)
(** ================================================================= *)

(** cmp_reverse Eq iff Eq *)
Lemma cmp_reverse_Eq : forall c, cmp_reverse c = Eq -> c = Eq.
Proof. destruct c; simpl; intro H; [exact H | discriminate | discriminate]. Qed.

(** If round12 ≠ Gt and round23 = Lt, then round13 = Lt. *)
Lemma round_not_gt_lt_to_lt : forall l1 r1 l2 r2 l3 r3,
    cmp_round_infos l1 r1 l2 r2 <> Gt ->
    cmp_round_infos l2 r2 l3 r3 = Lt ->
    cmp_round_infos l1 r1 l3 r3 = Lt.
Proof.
  intros l1 r1 l2 r2 l3 r3 H12 H23.
  destruct (cmp_round_infos l1 r1 l2 r2) eqn:Hr12.
  - apply round_infos_eq in Hr12. destruct Hr12 as [Hl Hr]. subst. exact H23.
  - exact (cmp_round_infos_trans_lt _ _ _ _ _ _ Hr12 H23).
  - exfalso. apply H12. reflexivity.
Qed.

(** If round12 = Lt and round23 ≠ Gt, then round13 = Lt. *)
Lemma round_lt_not_gt_to_lt : forall l1 r1 l2 r2 l3 r3,
    cmp_round_infos l1 r1 l2 r2 = Lt ->
    cmp_round_infos l2 r2 l3 r3 <> Gt ->
    cmp_round_infos l1 r1 l3 r3 = Lt.
Proof.
  intros l1 r1 l2 r2 l3 r3 H12 H23.
  destruct (cmp_round_infos l2 r2 l3 r3) eqn:Hr23.
  - apply round_infos_eq in Hr23. destruct Hr23 as [Hl Hr]. subst. exact H12.
  - exact (cmp_round_infos_trans_lt _ _ _ _ _ _ H12 Hr23).
  - exfalso. apply H23. reflexivity.
Qed.

(** If round12 ≠ Gt and round23 ≠ Gt, then round13 ≠ Gt. *)
Lemma round_not_gt_trans : forall l1 r1 l2 r2 l3 r3,
    cmp_round_infos l1 r1 l2 r2 <> Gt ->
    cmp_round_infos l2 r2 l3 r3 <> Gt ->
    cmp_round_infos l1 r1 l3 r3 <> Gt.
Proof.
  intros l1 r1 l2 r2 l3 r3 H12 H23.
  destruct (cmp_round_infos l1 r1 l2 r2) eqn:Hr12;
  destruct (cmp_round_infos l2 r2 l3 r3) eqn:Hr23;
    try (exfalso; apply H12; reflexivity);
    try (exfalso; apply H23; reflexivity).
  - apply round_infos_eq in Hr12. destruct Hr12 as [Hl Hr]. subst.
    apply round_infos_eq in Hr23. destruct Hr23 as [Hl Hr]. subst.
    rewrite cmp_round_infos_refl. discriminate.
  - apply round_infos_eq in Hr12. destruct Hr12 as [Hl Hr]. subst.
    rewrite Hr23. discriminate.
  - apply round_infos_eq in Hr23. destruct Hr23 as [Hl Hr]. subst.
    rewrite Hr12. discriminate.
  - rewrite (cmp_round_infos_trans_lt _ _ _ _ _ _ Hr12 Hr23). discriminate.
Qed.

(** Preattestation same-kind transitivity (PPP). *)
Lemma preat_preat_preat_trans :
    forall l1 r1 s1 l2 r2 s2 l3 r3 s3,
    cmp_lexico (cmp_round_infos l1 r1 l2 r2) (cmp_reverse (cmp_nat s1 s2)) = Lt ->
    cmp_lexico (cmp_round_infos l2 r2 l3 r3) (cmp_reverse (cmp_nat s2 s3)) = Lt ->
    cmp_lexico (cmp_round_infos l1 r1 l3 r3) (cmp_reverse (cmp_nat s1 s3)) = Lt.
Proof.
  intros l1 r1 s1 l2 r2 s2 l3 r3 s3 H12 H23.
  unfold cmp_lexico in H12, H23 |- *.
  destruct (cmp_round_infos l1 r1 l2 r2) eqn:Hr12;
  destruct (cmp_round_infos l2 r2 l3 r3) eqn:Hr23; try discriminate.
  - apply round_infos_eq in Hr12. destruct Hr12 as [Hl Hr]. subst.
    apply round_infos_eq in Hr23. destruct Hr23 as [Hl Hr]. subst.
    rewrite cmp_round_infos_refl. simpl.
    exact (cmp_reverse_nat_trans_lt _ _ _ H12 H23).
  - apply round_infos_eq in Hr12. destruct Hr12 as [Hl Hr]. subst.
    rewrite Hr23. reflexivity.
  - apply round_infos_eq in Hr23. destruct Hr23 as [Hl Hr]. subst.
    rewrite Hr12. reflexivity.
  - rewrite (cmp_round_infos_trans_lt _ _ _ _ _ _ Hr12 Hr23). reflexivity.
Qed.

(** Aggregate same-kind transitivity (GGG). *)
Lemma agg_agg_agg_trans :
    forall l1 r1 c1 l2 r2 c2 l3 r3 c3,
    cmp_lexico (cmp_round_infos l1 r1 l2 r2) (cmp_list_nat c1 c2) = Lt ->
    cmp_lexico (cmp_round_infos l2 r2 l3 r3) (cmp_list_nat c2 c3) = Lt ->
    cmp_lexico (cmp_round_infos l1 r1 l3 r3) (cmp_list_nat c1 c3) = Lt.
Proof.
  intros l1 r1 c1 l2 r2 c2 l3 r3 c3 H12 H23.
  unfold cmp_lexico in H12, H23 |- *.
  destruct (cmp_round_infos l1 r1 l2 r2) eqn:Hr12;
  destruct (cmp_round_infos l2 r2 l3 r3) eqn:Hr23; try discriminate.
  - apply round_infos_eq in Hr12. destruct Hr12 as [Hl Hr]. subst.
    apply round_infos_eq in Hr23. destruct Hr23 as [Hl Hr]. subst.
    rewrite cmp_round_infos_refl. simpl.
    exact (cmp_list_nat_trans_lt _ _ _ H12 H23).
  - apply round_infos_eq in Hr12. destruct Hr12 as [Hl Hr]. subst.
    rewrite Hr23. reflexivity.
  - apply round_infos_eq in Hr23. destruct Hr23 as [Hl Hr]. subst.
    rewrite Hr12. reflexivity.
  - rewrite (cmp_round_infos_trans_lt _ _ _ _ _ _ Hr12 Hr23). reflexivity.
Qed.

(** Attestation same-kind transitivity (AAA). *)
Lemma attest_attest_attest_trans :
    forall l1 r1 s1 d1 l2 r2 s2 d2 l3 r3 s3 d3,
    cmp_lexico
      (cmp_lexico (cmp_round_infos l1 r1 l2 r2) (cmp_reverse (cmp_nat s1 s2)))
      (cmp_nat d1 d2) = Lt ->
    cmp_lexico
      (cmp_lexico (cmp_round_infos l2 r2 l3 r3) (cmp_reverse (cmp_nat s2 s3)))
      (cmp_nat d2 d3) = Lt ->
    cmp_lexico
      (cmp_lexico (cmp_round_infos l1 r1 l3 r3) (cmp_reverse (cmp_nat s1 s3)))
      (cmp_nat d1 d3) = Lt.
Proof.
  intros l1 r1 s1 d1 l2 r2 s2 d2 l3 r3 s3 d3 H12 H23.
  unfold cmp_lexico in H12, H23 |- *.
  destruct (cmp_round_infos l1 r1 l2 r2) eqn:Hr12;
  destruct (cmp_round_infos l2 r2 l3 r3) eqn:Hr23; try discriminate.
  - (* round Eq/Eq: slot comparison governs *)
    apply round_infos_eq in Hr12. destruct Hr12 as [Hl Hr]. subst.
    apply round_infos_eq in Hr23. destruct Hr23 as [Hl Hr]. subst.
    rewrite cmp_round_infos_refl. simpl in H12, H23 |- *.
    destruct (cmp_reverse (cmp_nat s1 s2)) eqn:Hs12;
    destruct (cmp_reverse (cmp_nat s2 s3)) eqn:Hs23; try discriminate.
    + (* slot Eq/Eq: dal governs *)
      apply cmp_reverse_Eq in Hs12. apply cmp_reverse_Eq in Hs23.
      unfold cmp_nat in Hs12, Hs23. apply Nat.compare_eq in Hs12, Hs23. subst.
      rewrite cmp_reverse_nat_refl. simpl.
      exact (cmp_nat_trans_lt _ _ _ H12 H23).
    + apply cmp_reverse_Eq in Hs12. unfold cmp_nat in Hs12.
      apply Nat.compare_eq in Hs12. subst. rewrite Hs23. reflexivity.
    + apply cmp_reverse_Eq in Hs23. unfold cmp_nat in Hs23.
      apply Nat.compare_eq in Hs23. subst. rewrite Hs12. reflexivity.
    + rewrite (cmp_reverse_nat_trans_lt _ _ _ Hs12 Hs23). reflexivity.
  - apply round_infos_eq in Hr12. destruct Hr12 as [Hl Hr]. subst.
    rewrite Hr23. reflexivity.
  - apply round_infos_eq in Hr23. destruct Hr23 as [Hl Hr]. subst.
    rewrite Hr12. reflexivity.
  - rewrite (cmp_round_infos_trans_lt _ _ _ _ _ _ Hr12 Hr23). reflexivity.
Qed.

(** ================================================================= *)
(** Consensus transitivity — main lemma                               *)
(** ================================================================= *)

Lemma compare_consensus_weight_trans : forall w1 w2 w3,
    compare_consensus_weight w1 w2 = Lt ->
    compare_consensus_weight w2 w3 = Lt ->
    compare_consensus_weight w1 w3 = Lt.
Proof.
  intros w1 w2 w3 H12 H23.
  destruct w1 as [l1 r1 s1 | l1 r1 s1 d1 | l1 r1 c1 | | | | | | | | | | | ];
  destruct w2 as [l2 r2 s2 | l2 r2 s2 d2 | l2 r2 c2 | | | | | | | | | | | ];
  destruct w3 as [l3 r3 s3 | l3 r3 s3 d3 | l3 r3 c3 | | | | | | | | | | | ];
    cbn [compare_consensus_weight] in *; try discriminate; try reflexivity.
  (* 27 cases: all combinations of preat(P)/attest(A)/agg(G) *)

  (* ── PPP ──────────────────────────────────────────────────── *)
  - exact (preat_preat_preat_trans _ _ _ _ _ _ _ _ _ H12 H23).

  (* ── PPA : goal = round_or_Lt ──────────────────────────────── *)
  - (* r12≠Gt (from PP=lexico), r23≠Gt (from PA=round_or_Lt=Lt) *)
    set (r12 := cmp_round_infos l1 r1 l2 r2) in *.
    set (r23 := cmp_round_infos l2 r2 l3 r3) in *.
    set (r13 := cmp_round_infos l1 r1 l3 r3).
    assert (Hr12 : r12 <> Gt).
    { intro Hg. unfold cmp_lexico in H12. rewrite Hg in H12. discriminate. }
    assert (Hr23 : r23 <> Gt).
    { intro Hg. rewrite Hg in H23. discriminate. }
    assert (Hr13 : r13 <> Gt) by exact (round_not_gt_trans _ _ _ _ _ _ Hr12 Hr23).
    unfold r13. destruct (cmp_round_infos l1 r1 l3 r3) eqn:He; try (exfalso; apply Hr13; reflexivity).
    + reflexivity. + reflexivity.

  (* ── PPG : goal = round_or_Lt ──────────────────────────────── *)
  - set (r12 := cmp_round_infos l1 r1 l2 r2) in *.
    set (r23 := cmp_round_infos l2 r2 l3 r3) in *.
    set (r13 := cmp_round_infos l1 r1 l3 r3).
    assert (Hr12 : r12 <> Gt).
    { intro Hg. unfold cmp_lexico in H12. rewrite Hg in H12. discriminate. }
    assert (Hr23 : r23 <> Gt).
    { intro Hg. unfold cmp_lexico in H23. rewrite Hg in H23. discriminate. }
    assert (Hr13 : r13 <> Gt) by exact (round_not_gt_trans _ _ _ _ _ _ Hr12 Hr23).
    unfold r13. destruct (cmp_round_infos l1 r1 l3 r3) eqn:He; try (exfalso; apply Hr13; reflexivity).
    + reflexivity. + reflexivity.

  (* ── PAP : goal = lexico(r13,rev_slot) ─────────────────────── *)
  - (* r12≠Gt (PA=round_or_Lt=Lt), r23=Lt (AP=round_or_Gt=Lt → round=Lt) *)
    set (r12 := cmp_round_infos l1 r1 l2 r2) in *.
    set (r23 := cmp_round_infos l2 r2 l3 r3).
    assert (Hr12 : r12 <> Gt) by (intro Hg; rewrite Hg in H12; discriminate).
    assert (Hr23 : r23 = Lt).
    { unfold r23. destruct (cmp_round_infos l2 r2 l3 r3) eqn:He;
        [discriminate | reflexivity | discriminate]. }
    assert (Hr13 : cmp_round_infos l1 r1 l3 r3 = Lt).
    { exact (round_not_gt_lt_to_lt _ _ _ _ _ _ Hr12 Hr23). }
    unfold cmp_lexico. rewrite Hr13. reflexivity.

  (* ── PAA : goal = round_or_Lt ──────────────────────────────── *)
  - set (r12 := cmp_round_infos l1 r1 l2 r2) in *.
    set (r23 := cmp_round_infos l2 r2 l3 r3) in *.
    set (r13 := cmp_round_infos l1 r1 l3 r3).
    assert (Hr12 : r12 <> Gt) by (intro Hg; rewrite Hg in H12; discriminate).
    assert (Hr23 : r23 <> Gt).
    { intro Hg. unfold cmp_lexico in H23. rewrite Hg in H23. discriminate. }
    assert (Hr13 : r13 <> Gt) by exact (round_not_gt_trans _ _ _ _ _ _ Hr12 Hr23).
    unfold r13. destruct (cmp_round_infos l1 r1 l3 r3) eqn:He; try (exfalso; apply Hr13; reflexivity).
    + reflexivity. + reflexivity.

  (* ── PAG : goal = round_or_Lt ──────────────────────────────── *)
  - set (r12 := cmp_round_infos l1 r1 l2 r2) in *.
    set (r23 := cmp_round_infos l2 r2 l3 r3) in *.
    set (r13 := cmp_round_infos l1 r1 l3 r3).
    assert (Hr12 : r12 <> Gt) by (intro Hg; rewrite Hg in H12; discriminate).
    assert (Hr23 : r23 <> Gt).
    { intro Hg. unfold cmp_lexico in H23. rewrite Hg in H23. discriminate. }
    assert (Hr13 : r13 <> Gt) by exact (round_not_gt_trans _ _ _ _ _ _ Hr12 Hr23).
    unfold r13. destruct (cmp_round_infos l1 r1 l3 r3) eqn:He; try (exfalso; apply Hr13; reflexivity).
    + reflexivity. + reflexivity.

  (* ── PGP : goal = lexico(r13,rev_slot) ─────────────────────── *)
  - set (r12 := cmp_round_infos l1 r1 l2 r2) in *.
    set (r23 := cmp_round_infos l2 r2 l3 r3).
    assert (Hr12 : r12 <> Gt).
    { intro Hg. unfold cmp_lexico in H12. rewrite Hg in H12. discriminate. }
    assert (Hr23 : r23 = Lt).
    { unfold r23. destruct (cmp_round_infos l2 r2 l3 r3) eqn:He;
        [discriminate | reflexivity | discriminate]. }
    assert (Hr13 : cmp_round_infos l1 r1 l3 r3 = Lt).
    { exact (round_not_gt_lt_to_lt _ _ _ _ _ _ Hr12 Hr23). }
    unfold cmp_lexico. rewrite Hr13. reflexivity.

  (* ── PGA : goal = round_or_Lt ──────────────────────────────── *)
  - set (r12 := cmp_round_infos l1 r1 l2 r2) in *.
    set (r23 := cmp_round_infos l2 r2 l3 r3) in *.
    set (r13 := cmp_round_infos l1 r1 l3 r3).
    assert (Hr12 : r12 <> Gt).
    { intro Hg. unfold cmp_lexico in H12. rewrite Hg in H12. discriminate. }
    assert (Hr23 : r23 = Lt).
    { unfold r23. destruct (cmp_round_infos l2 r2 l3 r3) eqn:He;
        [discriminate | reflexivity | discriminate]. }
    assert (Hr13 : r13 <> Gt).
    { unfold r13. rewrite (round_not_gt_lt_to_lt _ _ _ _ _ _ Hr12 Hr23). discriminate. }
    unfold r13. destruct (cmp_round_infos l1 r1 l3 r3) eqn:He; try (exfalso; apply Hr13; reflexivity).
    + reflexivity. + reflexivity.

  (* ── PGG : goal = round_or_Lt ──────────────────────────────── *)
  - set (r12 := cmp_round_infos l1 r1 l2 r2) in *.
    set (r23 := cmp_round_infos l2 r2 l3 r3) in *.
    set (r13 := cmp_round_infos l1 r1 l3 r3).
    assert (Hr12 : r12 <> Gt).
    { intro Hg. unfold cmp_lexico in H12. rewrite Hg in H12. discriminate. }
    assert (Hr23 : r23 <> Gt).
    { intro Hg. unfold cmp_lexico in H23. rewrite Hg in H23. discriminate. }
    assert (Hr13 : r13 <> Gt) by exact (round_not_gt_trans _ _ _ _ _ _ Hr12 Hr23).
    unfold r13. destruct (cmp_round_infos l1 r1 l3 r3) eqn:He; try (exfalso; apply Hr13; reflexivity).
    + reflexivity. + reflexivity.

  (* ── APP : goal = round_or_Gt ──────────────────────────────── *)
  - (* r12=Lt (AP=round_or_Gt=Lt → round=Lt), r23≠Gt (PP=lexico) *)
    assert (Hr12 : cmp_round_infos l1 r1 l2 r2 = Lt).
    { destruct (cmp_round_infos l1 r1 l2 r2) eqn:He; [discriminate|reflexivity|discriminate]. }
    assert (Hr23 : cmp_round_infos l2 r2 l3 r3 <> Gt).
    { intro Hg. unfold cmp_lexico in H23. rewrite Hg in H23. discriminate. }
    rewrite (round_lt_not_gt_to_lt _ _ _ _ _ _ Hr12 Hr23). reflexivity.

  (* ── APA : goal = lexico(lexico(r13,rev_slot),dal) ─────────── *)
  - (* r12=Lt (AP), r23≠Gt (PA=round_or_Lt) *)
    assert (Hr12 : cmp_round_infos l1 r1 l2 r2 = Lt).
    { destruct (cmp_round_infos l1 r1 l2 r2) eqn:He; [discriminate|reflexivity|discriminate]. }
    assert (Hr23 : cmp_round_infos l2 r2 l3 r3 <> Gt).
    { intro Hg. rewrite Hg in H23. discriminate. }
    assert (Hr13 : cmp_round_infos l1 r1 l3 r3 = Lt).
    { exact (round_lt_not_gt_to_lt _ _ _ _ _ _ Hr12 Hr23). }
    unfold cmp_lexico. rewrite Hr13. reflexivity.

  (* ── APG : goal = round_or_Lt ──────────────────────────────── *)
  - assert (Hr12 : cmp_round_infos l1 r1 l2 r2 = Lt).
    { destruct (cmp_round_infos l1 r1 l2 r2) eqn:He; [discriminate|reflexivity|discriminate]. }
    assert (Hr23 : cmp_round_infos l2 r2 l3 r3 <> Gt).
    { intro Hg. unfold cmp_lexico in H23. rewrite Hg in H23. discriminate. }
    assert (Hr13 : cmp_round_infos l1 r1 l3 r3 = Lt).
    { exact (round_lt_not_gt_to_lt _ _ _ _ _ _ Hr12 Hr23). }
    rewrite Hr13. reflexivity.

  (* ── AAP : goal = round_or_Gt ──────────────────────────────── *)
  - assert (Hr12 : cmp_round_infos l1 r1 l2 r2 <> Gt).
    { intro Hg. unfold cmp_lexico in H12. rewrite Hg in H12. discriminate. }
    assert (Hr23 : cmp_round_infos l2 r2 l3 r3 = Lt).
    { destruct (cmp_round_infos l2 r2 l3 r3) eqn:He; [discriminate|reflexivity|discriminate]. }
    rewrite (round_not_gt_lt_to_lt _ _ _ _ _ _ Hr12 Hr23). reflexivity.

  (* ── AAA ──────────────────────────────────────────────────── *)
  - exact (attest_attest_attest_trans _ _ _ _ _ _ _ _ _ _ _ _ H12 H23).

  (* ── AAG : goal = round_or_Lt ──────────────────────────────── *)
  - assert (Hr12 : cmp_round_infos l1 r1 l2 r2 <> Gt).
    { intro Hg. unfold cmp_lexico in H12. rewrite Hg in H12. discriminate. }
    assert (Hr23 : cmp_round_infos l2 r2 l3 r3 <> Gt).
    { intro Hg. unfold cmp_lexico in H23. rewrite Hg in H23. discriminate. }
    assert (Hr13 : cmp_round_infos l1 r1 l3 r3 <> Gt).
    { exact (round_not_gt_trans _ _ _ _ _ _ Hr12 Hr23). }
    destruct (cmp_round_infos l1 r1 l3 r3) eqn:He; try (exfalso; apply Hr13; reflexivity).
    + reflexivity. + reflexivity.

  (* ── AGP : goal = round_or_Gt ──────────────────────────────── *)
  - assert (Hr12 : cmp_round_infos l1 r1 l2 r2 <> Gt).
    { intro Hg. unfold cmp_lexico in H12. rewrite Hg in H12. discriminate. }
    assert (Hr23 : cmp_round_infos l2 r2 l3 r3 = Lt).
    { destruct (cmp_round_infos l2 r2 l3 r3) eqn:He; [discriminate|reflexivity|discriminate]. }
    rewrite (round_not_gt_lt_to_lt _ _ _ _ _ _ Hr12 Hr23). reflexivity.

  (* ── AGA : goal = lexico(lexico(r13,rev_slot),dal) ─────────── *)
  - assert (Hr12 : cmp_round_infos l1 r1 l2 r2 <> Gt).
    { intro Hg. unfold cmp_lexico in H12. rewrite Hg in H12. discriminate. }
    assert (Hr23 : cmp_round_infos l2 r2 l3 r3 = Lt).
    { destruct (cmp_round_infos l2 r2 l3 r3) eqn:He; [discriminate|reflexivity|discriminate]. }
    assert (Hr13 : cmp_round_infos l1 r1 l3 r3 = Lt).
    { exact (round_not_gt_lt_to_lt _ _ _ _ _ _ Hr12 Hr23). }
    unfold cmp_lexico. rewrite Hr13. reflexivity.

  (* ── AGG : goal = round_or_Lt ──────────────────────────────── *)
  - assert (Hr12 : cmp_round_infos l1 r1 l2 r2 <> Gt).
    { intro Hg. unfold cmp_lexico in H12. rewrite Hg in H12. discriminate. }
    assert (Hr23 : cmp_round_infos l2 r2 l3 r3 <> Gt).
    { intro Hg. unfold cmp_lexico in H23. rewrite Hg in H23. discriminate. }
    assert (Hr13 : cmp_round_infos l1 r1 l3 r3 <> Gt).
    { exact (round_not_gt_trans _ _ _ _ _ _ Hr12 Hr23). }
    destruct (cmp_round_infos l1 r1 l3 r3) eqn:He; try (exfalso; apply Hr13; reflexivity).
    + reflexivity. + reflexivity.

  (* ── GPP : goal = round_or_Gt ──────────────────────────────── *)
  - assert (Hr12 : cmp_round_infos l1 r1 l2 r2 = Lt).
    { destruct (cmp_round_infos l1 r1 l2 r2) eqn:He; [discriminate|reflexivity|discriminate]. }
    assert (Hr23 : cmp_round_infos l2 r2 l3 r3 <> Gt).
    { intro Hg. unfold cmp_lexico in H23. rewrite Hg in H23. discriminate. }
    rewrite (round_lt_not_gt_to_lt _ _ _ _ _ _ Hr12 Hr23). reflexivity.

  (* ── GPA : goal = round_or_Gt ──────────────────────────────── *)
  - assert (Hr12 : cmp_round_infos l1 r1 l2 r2 = Lt).
    { destruct (cmp_round_infos l1 r1 l2 r2) eqn:He; [discriminate|reflexivity|discriminate]. }
    assert (Hr23 : cmp_round_infos l2 r2 l3 r3 <> Gt).
    { intro Hg. rewrite Hg in H23. discriminate. }
    rewrite (round_lt_not_gt_to_lt _ _ _ _ _ _ Hr12 Hr23). reflexivity.

  (* ── GPG : goal = lexico(r13,committee) ────────────────────── *)
  - assert (Hr12 : cmp_round_infos l1 r1 l2 r2 = Lt).
    { destruct (cmp_round_infos l1 r1 l2 r2) eqn:He; [discriminate|reflexivity|discriminate]. }
    assert (Hr23 : cmp_round_infos l2 r2 l3 r3 <> Gt).
    { intro Hg. unfold cmp_lexico in H23. rewrite Hg in H23. discriminate. }
    assert (Hr13 : cmp_round_infos l1 r1 l3 r3 = Lt).
    { exact (round_lt_not_gt_to_lt _ _ _ _ _ _ Hr12 Hr23). }
    unfold cmp_lexico. rewrite Hr13. reflexivity.

  (* ── GAP : goal = round_or_Gt ──────────────────────────────── *)
  - assert (Hr12 : cmp_round_infos l1 r1 l2 r2 = Lt).
    { destruct (cmp_round_infos l1 r1 l2 r2) eqn:He; [discriminate|reflexivity|discriminate]. }
    assert (Hr23 : cmp_round_infos l2 r2 l3 r3 = Lt).
    { destruct (cmp_round_infos l2 r2 l3 r3) eqn:He; [discriminate|reflexivity|discriminate]. }
    rewrite (cmp_round_infos_trans_lt _ _ _ _ _ _ Hr12 Hr23). reflexivity.

  (* ── GAA : goal = lexico(lexico(r13,rev_slot),dal) ─────────── *)
  - assert (Hr12 : cmp_round_infos l1 r1 l2 r2 = Lt).
    { destruct (cmp_round_infos l1 r1 l2 r2) eqn:He; [discriminate|reflexivity|discriminate]. }
    assert (Hr23 : cmp_round_infos l2 r2 l3 r3 <> Gt).
    { intro Hg. unfold cmp_lexico in H23. rewrite Hg in H23. discriminate. }
    assert (Hr13 : cmp_round_infos l1 r1 l3 r3 = Lt).
    { exact (round_lt_not_gt_to_lt _ _ _ _ _ _ Hr12 Hr23). }
    unfold cmp_lexico. rewrite Hr13. reflexivity.

  (* ── GAG : goal = lexico(r13,committee) ────────────────────── *)
  - assert (Hr12 : cmp_round_infos l1 r1 l2 r2 = Lt).
    { destruct (cmp_round_infos l1 r1 l2 r2) eqn:He; [discriminate|reflexivity|discriminate]. }
    assert (Hr23 : cmp_round_infos l2 r2 l3 r3 <> Gt).
    { intro Hg. unfold cmp_lexico in H23. rewrite Hg in H23. discriminate. }
    assert (Hr13 : cmp_round_infos l1 r1 l3 r3 = Lt).
    { exact (round_lt_not_gt_to_lt _ _ _ _ _ _ Hr12 Hr23). }
    unfold cmp_lexico. rewrite Hr13. reflexivity.

  (* ── GGP : goal = round_or_Gt ──────────────────────────────── *)
  - assert (Hr12 : cmp_round_infos l1 r1 l2 r2 <> Gt).
    { intro Hg. unfold cmp_lexico in H12. rewrite Hg in H12. discriminate. }
    assert (Hr23 : cmp_round_infos l2 r2 l3 r3 = Lt).
    { destruct (cmp_round_infos l2 r2 l3 r3) eqn:He; [discriminate|reflexivity|discriminate]. }
    rewrite (round_not_gt_lt_to_lt _ _ _ _ _ _ Hr12 Hr23). reflexivity.

  (* ── GGA : goal = round_or_Gt ──────────────────────────────── *)
  - assert (Hr12 : cmp_round_infos l1 r1 l2 r2 <> Gt).
    { intro Hg. unfold cmp_lexico in H12. rewrite Hg in H12. discriminate. }
    assert (Hr23 : cmp_round_infos l2 r2 l3 r3 = Lt).
    { destruct (cmp_round_infos l2 r2 l3 r3) eqn:He; [discriminate|reflexivity|discriminate]. }
    rewrite (round_not_gt_lt_to_lt _ _ _ _ _ _ Hr12 Hr23). reflexivity.

  (* ── GGG ──────────────────────────────────────────────────── *)
  - exact (agg_agg_agg_trans _ _ _ _ _ _ _ _ _ H12 H23).
Qed.

(** Shared helper: transitivity of (period, source_bytes) lex comparison. *)
Lemma vote_lexico_trans : forall p1 p2 p3 s1 s2 s3,
    cmp_lexico (cmp_Z p1 p2) (cmp_list_Z s1 s2) = Lt ->
    cmp_lexico (cmp_Z p2 p3) (cmp_list_Z s2 s3) = Lt ->
    cmp_lexico (cmp_Z p1 p3) (cmp_list_Z s1 s3) = Lt.
Proof.
  intros p1 p2 p3 s1 s2 s3 H12 H23.
  unfold cmp_lexico in H12, H23 |- *.
  destruct (Z.compare_spec p1 p2) as [Heq12 | Hlt12 | Hgt12].
  - (* p1 = p2: period equal, src comparison governs *)
    assert (Hc12 : cmp_Z p1 p2 = Eq).
    { unfold cmp_Z. rewrite Z.compare_eq_iff. exact Heq12. }
    rewrite Hc12 in H12. simpl in H12.
    destruct (Z.compare_spec p2 p3) as [Heq23 | Hlt23 | Hgt23].
    + (* p2 = p3: p1 = p3, use src transitivity *)
      assert (Hc23 : cmp_Z p2 p3 = Eq).
      { unfold cmp_Z. rewrite Z.compare_eq_iff. exact Heq23. }
      rewrite Hc23 in H23. simpl in H23.
      assert (Hc13 : cmp_Z p1 p3 = Eq).
      { unfold cmp_Z. rewrite Z.compare_eq_iff. lia. }
      rewrite Hc13. simpl. exact (cmp_list_Z_trans_lt _ _ _ H12 H23).
    + (* p2 < p3: p1 < p3, period dominates *)
      assert (Hc13 : cmp_Z p1 p3 = Lt).
      { unfold cmp_Z. rewrite Z.compare_lt_iff. lia. }
      rewrite Hc13. reflexivity.
    + (* p2 > p3: H23 contradiction *)
      exfalso.
      assert (Hc23 : cmp_Z p2 p3 = Gt).
      { unfold cmp_Z. rewrite Z.compare_gt_iff. exact Hgt23. }
      rewrite Hc23 in H23. simpl in H23. discriminate.
  - (* p1 < p2: period strictly less *)
    destruct (Z.compare_spec p2 p3) as [Heq23 | Hlt23 | Hgt23].
    + (* p2 = p3: p1 < p3 *)
      assert (Hc13 : cmp_Z p1 p3 = Lt).
      { unfold cmp_Z. rewrite Z.compare_lt_iff. lia. }
      rewrite Hc13. reflexivity.
    + (* p2 < p3: p1 < p3 by transitivity *)
      assert (Hc13 : cmp_Z p1 p3 = Lt).
      { unfold cmp_Z. rewrite Z.compare_lt_iff. lia. }
      rewrite Hc13. reflexivity.
    + (* p2 > p3: H23 contradiction *)
      exfalso.
      assert (Hc23 : cmp_Z p2 p3 = Gt).
      { unfold cmp_Z. rewrite Z.compare_gt_iff. exact Hgt23. }
      rewrite Hc23 in H23. simpl in H23. discriminate.
  - (* p1 > p2: H12 contradiction *)
    exfalso.
    assert (Hc12 : cmp_Z p1 p2 = Gt).
    { unfold cmp_Z. rewrite Z.compare_gt_iff. exact Hgt12. }
    rewrite Hc12 in H12. simpl in H12. discriminate.
Qed.

Lemma compare_vote_weight_trans : forall w1 w2 w3,
    compare_vote_weight w1 w2 = Lt ->
    compare_vote_weight w2 w3 = Lt ->
    compare_vote_weight w1 w3 = Lt.
Proof.
  intros w1 w2 w3 H12 H23.
  destruct w1 as [| | | p1 s1 | p1 s1 | | | | | | | | | ];
  destruct w2 as [| | | p2 s2 | p2 s2 | | | | | | | | | ];
  destruct w3 as [| | | p3 s3 | p3 s3 | | | | | | | | | ];
    cbn [compare_vote_weight] in *; try discriminate; try reflexivity.
  (* Remaining: proposals/proposals/proposals and ballot/ballot/ballot *)
  all: exact (vote_lexico_trans _ _ _ _ _ _ H12 H23).
Qed.

Lemma compare_anonymous_weight_trans : forall w1 w2 w3,
    compare_anonymous_weight w1 w2 = Lt ->
    compare_anonymous_weight w2 w3 = Lt ->
    compare_anonymous_weight w1 w3 = Lt.
Proof.
  intros w1 w2 w3 H12 H23.
  destruct w1 as [| | | | | l1 r1 | l1 r1 h1 | l1 d1 | res1 | l1 | pkh1 | pkh1 | | ];
  destruct w2 as [| | | | | l2 r2 | l2 r2 h2 | l2 d2 | res2 | l2 | pkh2 | pkh2 | | ];
  destruct w3 as [| | | | | l3 r3 | l3 r3 h3 | l3 d3 | res3 | l3 | pkh3 | pkh3 | | ];
    cbn [compare_anonymous_weight] in *; try discriminate; try reflexivity.
  (* 7 same-kind diagonal cases remain *)
  - (* double_consensus / double_consensus / double_consensus *)
    exact (cmp_round_infos_trans_lt _ _ _ _ _ _ H12 H23).
  - (* double_baking / double_baking / double_baking *)
    unfold cmp_lexico in H12, H23 |- *.
    destruct (cmp_round_infos l1 r1 l2 r2) eqn:Hr12;
    destruct (cmp_round_infos l2 r2 l3 r3) eqn:Hr23;
      try discriminate.
    + apply round_infos_eq in Hr12. destruct Hr12 as [Hl12 Hrr12]. subst.
      apply round_infos_eq in Hr23. destruct Hr23 as [Hl23 Hrr23]. subst.
      rewrite cmp_round_infos_refl. simpl.
      exact (cmp_list_Z_trans_lt _ _ _ H12 H23).
    + apply round_infos_eq in Hr12. destruct Hr12 as [Hl12 Hrr12]. subst.
      rewrite Hr23. reflexivity.
    + apply round_infos_eq in Hr23. destruct Hr23 as [Hl23 Hrr23]. subst.
      rewrite Hr12. reflexivity.
    + rewrite (cmp_round_infos_trans_lt _ _ _ _ _ _ Hr12 Hr23). reflexivity.
  - (* dal_entrapment / dal_entrapment / dal_entrapment *)
    unfold cmp_lexico in H12, H23 |- *.
    destruct (Z.compare_spec l1 l2) as [Heq12 | Hlt12 | Hgt12].
    + assert (Hc12 : cmp_Z l1 l2 = Eq).
      { unfold cmp_Z. rewrite Z.compare_eq_iff. exact Heq12. }
      rewrite Hc12 in H12. simpl in H12.
      destruct (Z.compare_spec l2 l3) as [Heq23 | Hlt23 | Hgt23].
      * assert (Hc23 : cmp_Z l2 l3 = Eq).
        { unfold cmp_Z. rewrite Z.compare_eq_iff. exact Heq23. }
        rewrite Hc23 in H23. simpl in H23.
        assert (Hc13 : cmp_Z l1 l3 = Eq).
        { unfold cmp_Z. rewrite Z.compare_eq_iff. lia. }
        rewrite Hc13. simpl. exact (cmp_nat_trans_lt _ _ _ H12 H23).
      * assert (Hc13 : cmp_Z l1 l3 = Lt).
        { unfold cmp_Z. rewrite Z.compare_lt_iff. lia. }
        rewrite Hc13. reflexivity.
      * exfalso.
        assert (Hc23 : cmp_Z l2 l3 = Gt).
        { unfold cmp_Z. rewrite Z.compare_gt_iff. exact Hgt23. }
        rewrite Hc23 in H23. simpl in H23. discriminate.
    + destruct (Z.compare_spec l2 l3) as [Heq23 | Hlt23 | Hgt23].
      * assert (Hc13 : cmp_Z l1 l3 = Lt). { unfold cmp_Z. rewrite Z.compare_lt_iff. lia. }
        rewrite Hc13. reflexivity.
      * assert (Hc13 : cmp_Z l1 l3 = Lt). { unfold cmp_Z. rewrite Z.compare_lt_iff. lia. }
        rewrite Hc13. reflexivity.
      * exfalso.
        assert (Hc23 : cmp_Z l2 l3 = Gt). { unfold cmp_Z. rewrite Z.compare_gt_iff. exact Hgt23. }
        rewrite Hc23 in H23. simpl in H23. discriminate.
    + exfalso.
      assert (Hc12 : cmp_Z l1 l2 = Gt). { unfold cmp_Z. rewrite Z.compare_gt_iff. exact Hgt12. }
      rewrite Hc12 in H12. simpl in H12. discriminate.
  - (* vdf_revelation / vdf_revelation / vdf_revelation *)
    exact (cmp_list_Z_trans_lt _ _ _ H12 H23).
  - (* seed_nonce / seed_nonce / seed_nonce *)
    exact (cmp_Z_trans_lt _ _ _ H12 H23).
  - (* activate_account / activate_account / activate_account *)
    exact (cmp_list_Z_trans_lt _ _ _ H12 H23).
  - (* drain_delegate / drain_delegate / drain_delegate *)
    exact (cmp_list_Z_trans_lt _ _ _ H12 H23).
Qed.

Lemma compare_manager_weight_trans : forall w1 w2 w3,
    compare_manager_weight w1 w2 = Lt ->
    compare_manager_weight w2 w3 = Lt ->
    compare_manager_weight w1 w3 = Lt.
Proof.
  intros w1 w2 w3 H12 H23.
  destruct w1 as [| | | | | | | | | | | | fee1 gas1 src1 | ];
  destruct w2 as [| | | | | | | | | | | | fee2 gas2 src2 | ];
  destruct w3 as [| | | | | | | | | | | | fee3 gas3 src3 | ];
    cbn [compare_manager_weight] in *; try discriminate.
  (* OW_manager / OW_manager / OW_manager *)
  (* H12 : cmp_lexico (cmp_Z (fee1 * eff gas2) (fee2 * eff gas1)) (cmp_list_Z src1 src2) = Lt *)
  (* H23 : cmp_lexico (cmp_Z (fee2 * eff gas3) (fee3 * eff gas2)) (cmp_list_Z src2 src3) = Lt *)
  pose proof (effective_gas_pos gas1) as Hg1.
  pose proof (effective_gas_pos gas2) as Hg2.
  pose proof (effective_gas_pos gas3) as Hg3.
  set (g1 := effective_gas gas1) in *.
  set (g2 := effective_gas gas2) in *.
  set (g3 := effective_gas gas3) in *.
  unfold cmp_lexico in H12, H23 |- *.
  (* Case split on fee ratio comparisons using Z.compare_spec *)
  destruct (Z.compare_spec (fee1 * g2) (fee2 * g1)) as [Heq12 | Hlt12 | Hgt12].
  - (* fee1*g2 = fee2*g1 : same ratio for w1,w2; H12 reduces to src1 < src2 *)
    assert (Hc12 : cmp_Z (fee1 * g2) (fee2 * g1) = Eq).
    { unfold cmp_Z. rewrite Z.compare_eq_iff. exact Heq12. }
    rewrite Hc12 in H12. simpl in H12.
    (* H12 : cmp_list_Z src1 src2 = Lt *)
    destruct (Z.compare_spec (fee2 * g3) (fee3 * g2)) as [Heq23 | Hlt23 | Hgt23].
    + (* fee2*g3 = fee3*g2 : same ratio for w2,w3; H23 reduces to src2 < src3 *)
      assert (Hc23 : cmp_Z (fee2 * g3) (fee3 * g2) = Eq).
      { unfold cmp_Z. rewrite Z.compare_eq_iff. exact Heq23. }
      rewrite Hc23 in H23. simpl in H23.
      (* H23 : cmp_list_Z src2 src3 = Lt *)
      assert (Heq13 : fee1 * g3 = fee3 * g1). { nia. }
      assert (Hc13 : cmp_Z (fee1 * g3) (fee3 * g1) = Eq).
      { unfold cmp_Z. rewrite Z.compare_eq_iff. exact Heq13. }
      rewrite Hc13. simpl.
      exact (cmp_list_Z_trans_lt _ _ _ H12 H23).
    + (* fee2*g3 < fee3*g2 : w2 ratio < w3 ratio; w1 ratio = w2 ratio < w3 ratio *)
      assert (Hlt13 : fee1 * g3 < fee3 * g1).
      { exact (manager_cross_mul_eq_lt fee1 g1 fee2 g2 fee3 g3 Hg1 Hg2 Hg3 Heq12 Hlt23). }
      assert (Hc13 : cmp_Z (fee1 * g3) (fee3 * g1) = Lt).
      { unfold cmp_Z. rewrite Z.compare_lt_iff. exact Hlt13. }
      rewrite Hc13. reflexivity.
    + (* fee2*g3 > fee3*g2 : H23 would be Gt = Lt; contradiction *)
      exfalso.
      assert (Hc23 : cmp_Z (fee2 * g3) (fee3 * g2) = Gt).
      { unfold cmp_Z. rewrite Z.compare_gt_iff. exact Hgt23. }
      rewrite Hc23 in H23. simpl in H23. discriminate.
  - (* fee1*g2 < fee2*g1 : w1 ratio < w2 ratio *)
    destruct (Z.compare_spec (fee2 * g3) (fee3 * g2)) as [Heq23 | Hlt23 | Hgt23].
    + (* fee2*g3 = fee3*g2 : w1 ratio < w2 ratio = w3 ratio *)
      assert (Hlt13 : fee1 * g3 < fee3 * g1).
      { exact (manager_cross_mul_lt_eq fee1 g1 fee2 g2 fee3 g3 Hg1 Hg2 Hg3 Hlt12 Heq23). }
      assert (Hc13 : cmp_Z (fee1 * g3) (fee3 * g1) = Lt).
      { unfold cmp_Z. rewrite Z.compare_lt_iff. exact Hlt13. }
      rewrite Hc13. reflexivity.
    + (* fee2*g3 < fee3*g2 : w1 ratio < w2 ratio < w3 ratio *)
      assert (Hlt13 : fee1 * g3 < fee3 * g1).
      { exact (manager_cross_mul_trans fee1 g1 fee2 g2 fee3 g3 Hg1 Hg2 Hg3 Hlt12 Hlt23). }
      assert (Hc13 : cmp_Z (fee1 * g3) (fee3 * g1) = Lt).
      { unfold cmp_Z. rewrite Z.compare_lt_iff. exact Hlt13. }
      rewrite Hc13. reflexivity.
    + (* fee2*g3 > fee3*g2 : H23 contradiction *)
      exfalso.
      assert (Hc23 : cmp_Z (fee2 * g3) (fee3 * g2) = Gt).
      { unfold cmp_Z. rewrite Z.compare_gt_iff. exact Hgt23. }
      rewrite Hc23 in H23. simpl in H23. discriminate.
  - (* fee1*g2 > fee2*g1 : H12 would be Gt = Lt; contradiction *)
    exfalso.
    assert (Hc12 : cmp_Z (fee1 * g2) (fee2 * g1) = Gt).
    { unfold cmp_Z. rewrite Z.compare_gt_iff. exact Hgt12. }
    rewrite Hc12 in H12. simpl in H12. discriminate.
Qed.

Theorem compare_weight_trans : forall w1 w2 w3,
    compare_weight w1 w2 = Lt ->
    compare_weight w2 w3 = Lt ->
    compare_weight w1 w3 = Lt.
Proof.
  intros w1 w2 w3 H12 H23.
  unfold compare_weight in *.
  destruct (cmp_nat (pass_of w1) (pass_of w2)) eqn:Hp12;
  destruct (cmp_nat (pass_of w2) (pass_of w3)) eqn:Hp23;
    try discriminate.
  - (* Hp12=Eq, Hp23=Eq: same pass for all three *)
    apply Nat.compare_eq in Hp12, Hp23.
    rewrite <- Hp12 in Hp23. rewrite Hp23. rewrite cmp_nat_refl.
    destruct w1 as [l1 r1 s1 | l1 r1 s1 d1 | l1 r1 c1 | p1 src1 | p1 src1 |
                    l1 r1 | l1 r1 h1 | l1 d1 | res1 | l1 | pkh1 | pkh1 | fee1 gas1 src1 | ];
    destruct w2 as [l2 r2 s2 | l2 r2 s2 d2 | l2 r2 c2 | p2 src2 | p2 src2 |
                    l2 r2 | l2 r2 h2 | l2 d2 | res2 | l2 | pkh2 | pkh2 | fee2 gas2 src2 | ];
    destruct w3 as [l3 r3 s3 | l3 r3 s3 d3 | l3 r3 c3 | p3 src3 | p3 src3 |
                    l3 r3 | l3 r3 h3 | l3 d3 | res3 | l3 | pkh3 | pkh3 | fee3 gas3 src3 | ];
    (* cbn reduces pass arithmetic and dispatch without unfolding per-pass comparators *)
    cbn -[compare_consensus_weight compare_vote_weight
          compare_anonymous_weight compare_manager_weight]
      in H12, H23 |- *; try discriminate;
    first
      [ eapply compare_consensus_weight_trans; [exact H12 | exact H23]
      | eapply compare_vote_weight_trans;      [exact H12 | exact H23]
      | eapply compare_anonymous_weight_trans; [exact H12 | exact H23]
      | eapply compare_manager_weight_trans;   [exact H12 | exact H23] ].
  - (* Hp12=Eq, Hp23=Gt: pass_of w1 = pass_of w2, pass_of w2 > pass_of w3 *)
    apply Nat.compare_eq in Hp12. rewrite <- Hp12 in Hp23. rewrite Hp23. reflexivity.
  - (* Hp12=Gt, Hp23=Eq: pass_of w1 > pass_of w2 = pass_of w3 *)
    apply Nat.compare_eq in Hp23. rewrite Hp23 in Hp12. rewrite Hp12. reflexivity.
  - (* Hp12=Gt, Hp23=Gt: pass_of w1 > pass_of w2 > pass_of w3 *)
    rewrite (cmp_nat_trans_gt _ _ _ Hp12 Hp23). reflexivity.
Qed.

Theorem compare_weight_trans_gt : forall w1 w2 w3,
    compare_weight w1 w2 = Gt ->
    compare_weight w2 w3 = Gt ->
    compare_weight w1 w3 = Gt.
Proof.
  intros w1 w2 w3 H12 H23.
  (* Gt direction reduces to Lt direction via antisymmetry. *)
  rewrite compare_weight_antisym in H12.
  rewrite compare_weight_antisym in H23.
  (* H12 : CompOpp (compare_weight w2 w1) = Gt  →  compare_weight w2 w1 = Lt *)
  destruct (compare_weight w2 w1) eqn:E21; simpl in H12; try discriminate.
  (* H23 : CompOpp (compare_weight w3 w2) = Gt  →  compare_weight w3 w2 = Lt *)
  destruct (compare_weight w3 w2) eqn:E32; simpl in H23; try discriminate.
  (* Now: compare_weight w3 w2 = Lt, compare_weight w2 w1 = Lt → compare_weight w3 w1 = Lt *)
  assert (H31 : compare_weight w3 w1 = Lt) by exact (compare_weight_trans w3 w2 w1 E32 E21).
  (* compare_weight w1 w3 = CompOpp (compare_weight w3 w1) = CompOpp Lt = Gt *)
  rewrite compare_weight_antisym. rewrite H31. reflexivity.
Qed.

Theorem compare_weight_total : forall w1 w2,
    compare_weight w1 w2 = Eq \/
    compare_weight w1 w2 = Lt \/
    compare_weight w1 w2 = Gt.
Proof.
  intros w1 w2.
  destruct (compare_weight w1 w2) eqn:H.
  - left.  reflexivity.
  - right. left.  reflexivity.
  - right. right. reflexivity.
Qed.
