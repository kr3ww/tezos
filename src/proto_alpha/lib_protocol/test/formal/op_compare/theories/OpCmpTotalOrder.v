(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Total-order proofs for [compare_operation_weight].

    Five top-level theorems:
    1. [compare_operation_weight_refl]   — [cmp ow ow = Eq]
    2. [compare_operation_weight_antisym] — [cmp ow1 ow2 = CompOpp (cmp ow2 ow1)]
    3. [compare_operation_weight_trans]   — transitivity (Lt)
    4. [compare_operation_weight_trans_gt]— transitivity (Gt), derived
    5. [compare_operation_weight_total]   — trichotomy

    Supporting lemmas:
    - [cmp_list_Z]: refl, antisym, trans, trans_gt
    - [compare_round_infos]: refl, antisym, trans, trans_gt
    - Per-pass sub-comparators: refl, antisym, trans, trans_gt
*)

From Stdlib Require Import ZArith List Lia.
Require Import OpCmpTypes OpCmpFunction.
Import ListNotations.
Open Scope Z_scope.

(* ══════════════════════════════════════════════════════════════════════════ *)
(*  §1. cmp_lexico helpers                                                    *)
(* ══════════════════════════════════════════════════════════════════════════ *)

Lemma cmp_lexico_antisym_gen : forall c (f g : unit -> comparison),
    (forall u, g u = CompOpp (f u)) ->
    cmp_lexico (CompOpp c) g = CompOpp (cmp_lexico c f).
Proof.
  intros c f g Hfg. destruct c; simpl.
  - rewrite Hfg. reflexivity.
  - reflexivity.
  - reflexivity.
Qed.

(* ══════════════════════════════════════════════════════════════════════════ *)
(*  §2. cmp_list_Z total order                                                *)
(* ══════════════════════════════════════════════════════════════════════════ *)

Lemma cmp_list_Z_refl : forall l, cmp_list_Z l l = Eq.
Proof.
  induction l; simpl. reflexivity.
  rewrite Z.compare_refl. simpl. exact IHl.
Qed.

Lemma cmp_list_Z_antisym : forall l1 l2,
    cmp_list_Z l1 l2 = CompOpp (cmp_list_Z l2 l1).
Proof.
  induction l1 as [|h1 t1 IH]; destruct l2 as [|h2 t2]; simpl; try reflexivity.
  rewrite Z.compare_antisym.
  destruct (Z.compare h2 h1); simpl; try reflexivity. apply IH.
Qed.

Lemma cmp_list_Z_trans : forall l1 l2 l3,
    cmp_list_Z l1 l2 = Lt ->
    cmp_list_Z l2 l3 = Lt ->
    cmp_list_Z l1 l3 = Lt.
Proof.
  induction l1 as [|h1 t1 IH]; destruct l2 as [|h2 t2]; destruct l3 as [|h3 t3];
    simpl; intros H12 H23; try discriminate; try reflexivity.
  unfold cmp_lexico in *.
  destruct (Z.compare h1 h2) eqn:Hc12; destruct (Z.compare h2 h3) eqn:Hc23;
    try discriminate.
  - apply Z.compare_eq in Hc12. apply Z.compare_eq in Hc23. subst.
    rewrite Z.compare_refl. simpl. exact (IH t2 t3 H12 H23).
  - apply Z.compare_eq in Hc12. subst. rewrite Hc23. reflexivity.
  - apply Z.compare_eq in Hc23. subst. rewrite Hc12. simpl. exact H12.
  - apply Z.compare_lt_iff in Hc12. apply Z.compare_lt_iff in Hc23.
    assert (h1 < h3) as Hlt by (exact (Z.lt_trans _ _ _ Hc12 Hc23)).
    rewrite <- Z.compare_lt_iff in Hlt. rewrite Hlt. reflexivity.
Qed.

Lemma cmp_list_Z_trans_gt : forall l1 l2 l3,
    cmp_list_Z l1 l2 = Gt ->
    cmp_list_Z l2 l3 = Gt ->
    cmp_list_Z l1 l3 = Gt.
Proof.
  intros l1 l2 l3 H12 H23.
  rewrite cmp_list_Z_antisym in H12.
  destruct (cmp_list_Z l2 l1) eqn:E21; simpl in H12; try discriminate.
  rewrite cmp_list_Z_antisym in H23.
  destruct (cmp_list_Z l3 l2) eqn:E32; simpl in H23; try discriminate.
  rewrite cmp_list_Z_antisym.
  rewrite (cmp_list_Z_trans l3 l2 l1 E32 E21). reflexivity.
Qed.

(* ══════════════════════════════════════════════════════════════════════════ *)
(*  §3. compare_round_infos total order                                       *)
(* ══════════════════════════════════════════════════════════════════════════ *)

Lemma compare_round_infos_refl : forall r, compare_round_infos r r = Eq.
Proof.
  intros r. unfold compare_round_infos, cmp_lexico.
  rewrite Z.compare_refl. simpl. apply Z.compare_refl.
Qed.

Lemma compare_round_infos_antisym : forall r1 r2,
    compare_round_infos r1 r2 = CompOpp (compare_round_infos r2 r1).
Proof.
  intros r1 r2. unfold compare_round_infos.
  rewrite Z.compare_antisym.
  apply cmp_lexico_antisym_gen. intros _. apply Z.compare_antisym.
Qed.

(** When compare_round_infos r1 r2 = Eq, both fields are equal. *)
Lemma compare_round_infos_eq : forall r1 r2,
    compare_round_infos r1 r2 = Eq ->
    ri_level r1 = ri_level r2 /\ ri_round r1 = ri_round r2.
Proof.
  intros r1 r2 H.
  unfold compare_round_infos, cmp_lexico in H.
  destruct (Z.compare (ri_level r1) (ri_level r2)) eqn:Hl; try discriminate.
  destruct (Z.compare (ri_round r1) (ri_round r2)) eqn:Hr; try discriminate.
  apply Z.compare_eq in Hl. apply Z.compare_eq in Hr. split; assumption.
Qed.

Lemma compare_round_infos_trans : forall r1 r2 r3,
    compare_round_infos r1 r2 = Lt ->
    compare_round_infos r2 r3 = Lt ->
    compare_round_infos r1 r3 = Lt.
Proof.
  intros r1 r2 r3 H12 H23.
  unfold compare_round_infos, cmp_lexico in *.
  destruct (Z.compare (ri_level r1) (ri_level r2)) eqn:Hl12;
  destruct (Z.compare (ri_level r2) (ri_level r3)) eqn:Hl23; try discriminate.
  - (* ri_level r1 = ri_level r2 = ri_level r3 *)
    apply Z.compare_eq in Hl12 as Heql12. apply Z.compare_eq in Hl23 as Heql23.
    rewrite Heql12, Heql23, Z.compare_refl. simpl.
    destruct (Z.compare (ri_round r1) (ri_round r2)) eqn:Hr12;
    destruct (Z.compare (ri_round r2) (ri_round r3)) eqn:Hr23; try discriminate.
    (* only Lt/Lt survives *)
    apply Z.compare_lt_iff in Hr12. apply Z.compare_lt_iff in Hr23.
    apply Z.compare_lt_iff. exact (Z.lt_trans _ _ _ Hr12 Hr23).
  - (* ri_level r1 = ri_level r2 < ri_level r3 *)
    apply Z.compare_eq in Hl12 as Heql12. rewrite Heql12, Hl23. reflexivity.
  - (* ri_level r1 < ri_level r2 = ri_level r3 *)
    apply Z.compare_eq in Hl23 as Heql23. rewrite <- Heql23, Hl12. reflexivity.
  - (* ri_level r1 < ri_level r2 < ri_level r3 *)
    apply Z.compare_lt_iff in Hl12. apply Z.compare_lt_iff in Hl23.
    assert (ri_level r1 < ri_level r3) as Hlt by exact (Z.lt_trans _ _ _ Hl12 Hl23).
    rewrite <- Z.compare_lt_iff in Hlt. rewrite Hlt. reflexivity.
Qed.

Lemma compare_round_infos_trans_gt : forall r1 r2 r3,
    compare_round_infos r1 r2 = Gt ->
    compare_round_infos r2 r3 = Gt ->
    compare_round_infos r1 r3 = Gt.
Proof.
  intros r1 r2 r3 H12 H23.
  rewrite compare_round_infos_antisym in H12.
  destruct (compare_round_infos r2 r1) eqn:E21; simpl in H12; try discriminate.
  rewrite compare_round_infos_antisym in H23.
  destruct (compare_round_infos r3 r2) eqn:E32; simpl in H23; try discriminate.
  rewrite compare_round_infos_antisym.
  rewrite (compare_round_infos_trans r3 r2 r1 E32 E21). reflexivity.
Qed.

(* ══════════════════════════════════════════════════════════════════════════ *)
(*  §4. compare_consensus_weight total order                                  *)
(* ══════════════════════════════════════════════════════════════════════════ *)

Lemma compare_consensus_weight_refl : forall w,
    compare_consensus_weight w w = Eq.
Proof.
  intros w. unfold compare_consensus_weight.
  rewrite compare_round_infos_refl. simpl.
  rewrite Z.compare_refl. simpl.
  destruct w; simpl;
    [ unfold cmp_lexico; rewrite Z.compare_refl; simpl; apply Z.compare_refl
    | apply Z.compare_refl
    | apply cmp_list_Z_refl
    | reflexivity | reflexivity | reflexivity | reflexivity | reflexivity
    | reflexivity | reflexivity | reflexivity | reflexivity | reflexivity
    | reflexivity ].
Qed.

Lemma compare_consensus_weight_antisym : forall w1 w2,
    compare_consensus_weight w1 w2 = CompOpp (compare_consensus_weight w2 w1).
Proof.
  intros w1 w2. unfold compare_consensus_weight.
  rewrite compare_round_infos_antisym.
  destruct (compare_round_infos (consensus_round w2) (consensus_round w1)) eqn:Hr; simpl.
  - rewrite Z.compare_antisym.
    destruct (Z.compare (consensus_tier w2) (consensus_tier w1)) eqn:Ht; simpl.
    + destruct w1, w2; simpl; try reflexivity;
        [ (* W_attestation vs W_attestation *)
          rewrite Z.compare_antisym;
          apply cmp_lexico_antisym_gen; intros _; apply Z.compare_antisym
        | (* W_preattestation vs W_preattestation *)
          apply Z.compare_antisym
        | (* W_aggregate vs W_aggregate *)
          apply cmp_list_Z_antisym ].
    + reflexivity.
    + reflexivity.
  - reflexivity.
  - reflexivity.
Qed.

(** Helper: r12=Eq and r23=Eq implies r13=Eq. *)
Lemma round_infos_eq_trans : forall r1 r2 r3,
    compare_round_infos r1 r2 = Eq ->
    compare_round_infos r2 r3 = Eq ->
    compare_round_infos r1 r3 = Eq.
Proof.
  intros r1 r2 r3 H12 H23.
  apply compare_round_infos_eq in H12. apply compare_round_infos_eq in H23.
  unfold compare_round_infos, cmp_lexico.
  destruct H12 as [Hl12 Hr12]. destruct H23 as [Hl23 Hr23].
  rewrite Hl12, Hl23. rewrite Z.compare_refl. simpl.
  rewrite Hr12, Hr23. apply Z.compare_refl.
Qed.

(** Helper: r12=Eq and r23=Lt implies r13=Lt. *)
Lemma compare_round_infos_eq_lt : forall r1 r2 r3,
    compare_round_infos r1 r2 = Eq ->
    compare_round_infos r2 r3 = Lt ->
    compare_round_infos r1 r3 = Lt.
Proof.
  intros r1 r2 r3 H12 H23.
  apply compare_round_infos_eq in H12 as [Hl Hr].
  unfold compare_round_infos, cmp_lexico. rewrite Hl, Hr. exact H23.
Qed.

(** Helper: r12=Lt and r23=Eq implies r13=Lt. *)
Lemma compare_round_infos_lt_eq : forall r1 r2 r3,
    compare_round_infos r1 r2 = Lt ->
    compare_round_infos r2 r3 = Eq ->
    compare_round_infos r1 r3 = Lt.
Proof.
  intros r1 r2 r3 H12 H23.
  apply compare_round_infos_eq in H23 as [Hl Hr].
  unfold compare_round_infos, cmp_lexico. rewrite <- Hl, <- Hr. exact H12.
Qed.

(** Helper: slot-reversed + dal comparison, transitivity. *)
Lemma compare_attest_detail_trans : forall s1 d1 s2 d2 s3 d3,
    cmp_lexico (Z.compare s2 s1) (fun _ => Z.compare d1 d2) = Lt ->
    cmp_lexico (Z.compare s3 s2) (fun _ => Z.compare d2 d3) = Lt ->
    cmp_lexico (Z.compare s3 s1) (fun _ => Z.compare d1 d3) = Lt.
Proof.
  intros s1 d1 s2 d2 s3 d3 H12 H23.
  unfold cmp_lexico in *.
  destruct (Z.compare s2 s1) eqn:Hs21; destruct (Z.compare s3 s2) eqn:Hs32;
    try discriminate.
  - apply Z.compare_eq in Hs21. apply Z.compare_eq in Hs32. subst.
    rewrite Z.compare_refl. simpl.
    destruct (Z.compare d1 d2) eqn:Hd12; destruct (Z.compare d2 d3) eqn:Hd23;
      try discriminate.
    (* only Lt/Lt survives *)
    apply Z.compare_lt_iff in Hd12. apply Z.compare_lt_iff in Hd23.
    apply Z.compare_lt_iff. exact (Z.lt_trans _ _ _ Hd12 Hd23).
  - apply Z.compare_eq in Hs21. subst. rewrite Hs32. reflexivity.
  - apply Z.compare_eq in Hs32. subst. rewrite Hs21. reflexivity.
  - apply Z.compare_lt_iff in Hs21. apply Z.compare_lt_iff in Hs32.
    assert (s3 < s1) as Hlt by exact (Z.lt_trans _ _ _ Hs32 Hs21).
    rewrite <- Z.compare_lt_iff in Hlt. rewrite Hlt. reflexivity.
Qed.

Lemma compare_consensus_weight_trans : forall w1 w2 w3,
    compare_consensus_weight w1 w2 = Lt ->
    compare_consensus_weight w2 w3 = Lt ->
    compare_consensus_weight w1 w3 = Lt.
Proof.
  intros w1 w2 w3 H12 H23.
  unfold compare_consensus_weight in *.
  destruct (compare_round_infos (consensus_round w1) (consensus_round w2)) eqn:Ecr12;
  destruct (compare_round_infos (consensus_round w2) (consensus_round w3)) eqn:Ecr23;
    try discriminate.
  - (* Eq/Eq rounds: tiers decide *)
    rewrite (round_infos_eq_trans _ (consensus_round w2) _ Ecr12 Ecr23). simpl.
    destruct (Z.compare (consensus_tier w1) (consensus_tier w2)) eqn:Ect12;
    destruct (Z.compare (consensus_tier w2) (consensus_tier w3)) eqn:Ect23;
      try discriminate.
    + (* Eq/Eq tiers: detail decides *)
      apply Z.compare_eq in Ect12 as Heqt12. apply Z.compare_eq in Ect23 as Heqt23.
      assert (Hteq13 : Z.compare (consensus_tier w1) (consensus_tier w3) = Eq)
        by (rewrite Heqt12, Heqt23; apply Z.compare_refl).
      rewrite Hteq13. simpl.
      destruct w1, w2, w3; simpl in *; try discriminate;
        [ eapply compare_attest_detail_trans; eassumption
        | apply Z.compare_lt_iff;
          apply Z.compare_lt_iff in H12; apply Z.compare_lt_iff in H23;
          exact (Z.lt_trans _ _ _ H23 H12)
        | eapply cmp_list_Z_trans; eassumption ].
    + (* Eq/Lt tiers *)
      apply Z.compare_eq in Ect12 as Heqt12.
      assert (Htlt13 : Z.compare (consensus_tier w1) (consensus_tier w3) = Lt)
        by (rewrite Heqt12; exact Ect23).
      rewrite Htlt13. reflexivity.
    + (* Lt/Eq tiers *)
      apply Z.compare_eq in Ect23 as Heqt23.
      assert (Htlt13 : Z.compare (consensus_tier w1) (consensus_tier w3) = Lt)
        by (rewrite <- Heqt23; exact Ect12).
      rewrite Htlt13. reflexivity.
    + (* Lt/Lt tiers *)
      assert (Htlt13 : Z.compare (consensus_tier w1) (consensus_tier w3) = Lt).
      { apply Z.compare_lt_iff. apply Z.compare_lt_iff in Ect12.
        apply Z.compare_lt_iff in Ect23. exact (Z.lt_trans _ _ _ Ect12 Ect23). }
      rewrite Htlt13. reflexivity.
  - (* Eq/Lt rounds *)
    rewrite (compare_round_infos_eq_lt _ (consensus_round w2) _ Ecr12 Ecr23). reflexivity.
  - (* Lt/Eq rounds *)
    rewrite (compare_round_infos_lt_eq _ (consensus_round w2) _ Ecr12 Ecr23). reflexivity.
  - (* Lt/Lt rounds *)
    rewrite (compare_round_infos_trans _ (consensus_round w2) _ Ecr12 Ecr23). reflexivity.
Qed.

Lemma compare_consensus_weight_trans_gt : forall w1 w2 w3,
    compare_consensus_weight w1 w2 = Gt ->
    compare_consensus_weight w2 w3 = Gt ->
    compare_consensus_weight w1 w3 = Gt.
Proof.
  intros w1 w2 w3 H12 H23.
  rewrite compare_consensus_weight_antisym in H12.
  destruct (compare_consensus_weight w2 w1) eqn:E21; simpl in H12; try discriminate.
  rewrite compare_consensus_weight_antisym in H23.
  destruct (compare_consensus_weight w3 w2) eqn:E32; simpl in H23; try discriminate.
  rewrite compare_consensus_weight_antisym.
  rewrite (compare_consensus_weight_trans w3 w2 w1 E32 E21). reflexivity.
Qed.

(* ══════════════════════════════════════════════════════════════════════════ *)
(*  §5. compare_vote_weight total order                                        *)
(* ══════════════════════════════════════════════════════════════════════════ *)

Lemma compare_vote_weight_refl : forall w,
    compare_vote_weight w w = Eq.
Proof.
  intros w. unfold compare_vote_weight. rewrite Z.compare_refl. simpl.
  destruct w; simpl;
    [ reflexivity | reflexivity | reflexivity
    | unfold cmp_lexico; rewrite Z.compare_refl; simpl; apply cmp_list_Z_refl
    | unfold cmp_lexico; rewrite Z.compare_refl; simpl; apply cmp_list_Z_refl
    | reflexivity | reflexivity | reflexivity | reflexivity | reflexivity
    | reflexivity | reflexivity | reflexivity | reflexivity ].
Qed.

Lemma compare_vote_weight_antisym : forall w1 w2,
    compare_vote_weight w1 w2 = CompOpp (compare_vote_weight w2 w1).
Proof.
  intros w1 w2. unfold compare_vote_weight.
  rewrite Z.compare_antisym.
  destruct (Z.compare (vote_tier w2) (vote_tier w1)) eqn:Hvt; simpl.
  - destruct w1, w2; simpl; try reflexivity;
      [ unfold cmp_lexico; rewrite Z.compare_antisym;
        destruct (Z.compare period0 period); simpl;
        [ apply cmp_list_Z_antisym | reflexivity | reflexivity ]
      | unfold cmp_lexico; rewrite Z.compare_antisym;
        destruct (Z.compare period0 period); simpl;
        [ apply cmp_list_Z_antisym | reflexivity | reflexivity ] ].
  - reflexivity.
  - reflexivity.
Qed.

(** Transitivity helper for (period, source) voting key. *)
Lemma compare_vote_key_trans : forall p1 s1 p2 s2 p3 s3,
    cmp_lexico (Z.compare p1 p2) (fun _ => cmp_list_Z s1 s2) = Lt ->
    cmp_lexico (Z.compare p2 p3) (fun _ => cmp_list_Z s2 s3) = Lt ->
    cmp_lexico (Z.compare p1 p3) (fun _ => cmp_list_Z s1 s3) = Lt.
Proof.
  intros p1 s1 p2 s2 p3 s3 H12 H23.
  unfold cmp_lexico in *.
  destruct (Z.compare p1 p2) eqn:Hp12; destruct (Z.compare p2 p3) eqn:Hp23;
    try discriminate.
  - apply Z.compare_eq in Hp12. apply Z.compare_eq in Hp23. subst.
    rewrite Z.compare_refl. simpl. apply cmp_list_Z_trans with s2; assumption.
  - apply Z.compare_eq in Hp12. subst. rewrite Hp23. reflexivity.
  - apply Z.compare_eq in Hp23. subst. rewrite Hp12. simpl. exact H12.
  - apply Z.compare_lt_iff in Hp12. apply Z.compare_lt_iff in Hp23.
    assert (p1 < p3) as Hlt by exact (Z.lt_trans _ _ _ Hp12 Hp23).
    rewrite <- Z.compare_lt_iff in Hlt. rewrite Hlt. reflexivity.
Qed.

Lemma compare_vote_weight_trans : forall w1 w2 w3,
    compare_vote_weight w1 w2 = Lt ->
    compare_vote_weight w2 w3 = Lt ->
    compare_vote_weight w1 w3 = Lt.
Proof.
  intros w1 w2 w3 H12 H23.
  unfold compare_vote_weight in *.
  destruct (Z.compare (vote_tier w1) (vote_tier w2)) eqn:Evt12;
  destruct (Z.compare (vote_tier w2) (vote_tier w3)) eqn:Evt23;
    try discriminate.
  - (* Eq/Eq *)
    assert (Hvt13 : Z.compare (vote_tier w1) (vote_tier w3) = Eq).
    { apply Z.compare_eq in Evt12. apply Z.compare_eq in Evt23.
      rewrite Evt12, Evt23. apply Z.compare_refl. }
    rewrite Hvt13. simpl.
    destruct w1, w2, w3; simpl in *; try discriminate;
      [ eapply compare_vote_key_trans; eassumption
      | eapply compare_vote_key_trans; eassumption ].
  - (* Eq/Lt *)
    apply Z.compare_eq in Evt12 as Heq12.
    assert (Hvt13 : Z.compare (vote_tier w1) (vote_tier w3) = Lt)
      by (rewrite Heq12; exact Evt23).
    rewrite Hvt13. reflexivity.
  - (* Lt/Eq *)
    apply Z.compare_eq in Evt23 as Heq23.
    assert (Hvt13 : Z.compare (vote_tier w1) (vote_tier w3) = Lt)
      by (rewrite <- Heq23; exact Evt12).
    rewrite Hvt13. reflexivity.
  - (* Lt/Lt *)
    assert (Hvt13 : Z.compare (vote_tier w1) (vote_tier w3) = Lt).
    { apply Z.compare_lt_iff. apply Z.compare_lt_iff in Evt12.
      apply Z.compare_lt_iff in Evt23. exact (Z.lt_trans _ _ _ Evt12 Evt23). }
    rewrite Hvt13. reflexivity.
Qed.

Lemma compare_vote_weight_trans_gt : forall w1 w2 w3,
    compare_vote_weight w1 w2 = Gt ->
    compare_vote_weight w2 w3 = Gt ->
    compare_vote_weight w1 w3 = Gt.
Proof.
  intros w1 w2 w3 H12 H23.
  rewrite compare_vote_weight_antisym in H12.
  destruct (compare_vote_weight w2 w1) eqn:E21; simpl in H12; try discriminate.
  rewrite compare_vote_weight_antisym in H23.
  destruct (compare_vote_weight w3 w2) eqn:E32; simpl in H23; try discriminate.
  rewrite compare_vote_weight_antisym.
  rewrite (compare_vote_weight_trans w3 w2 w1 E32 E21). reflexivity.
Qed.

(* ══════════════════════════════════════════════════════════════════════════ *)
(*  §6. compare_anonymous_weight total order                                   *)
(* ══════════════════════════════════════════════════════════════════════════ *)

Lemma compare_anonymous_weight_refl : forall w,
    compare_anonymous_weight w w = Eq.
Proof.
  intros w. unfold compare_anonymous_weight. rewrite Z.compare_refl. simpl.
  destruct w; simpl;
    [ reflexivity | reflexivity | reflexivity | reflexivity | reflexivity
    | apply compare_round_infos_refl
    | unfold cmp_lexico; rewrite compare_round_infos_refl; simpl; apply cmp_list_Z_refl
    | unfold cmp_lexico; rewrite Z.compare_refl; simpl; apply Z.compare_refl
    | apply cmp_list_Z_refl
    | apply Z.compare_refl
    | apply cmp_list_Z_refl
    | apply cmp_list_Z_refl
    | reflexivity | reflexivity ].
Qed.

Lemma compare_anonymous_weight_antisym : forall w1 w2,
    compare_anonymous_weight w1 w2 = CompOpp (compare_anonymous_weight w2 w1).
Proof.
  intros w1 w2. unfold compare_anonymous_weight.
  rewrite Z.compare_antisym.
  destruct (Z.compare (anon_tier w2) (anon_tier w1)) eqn:Hat; simpl.
  - destruct w1, w2; simpl; try reflexivity;
      [ apply compare_round_infos_antisym
      | unfold cmp_lexico; rewrite compare_round_infos_antisym;
        destruct (compare_round_infos ri0 ri); simpl;
        [ apply cmp_list_Z_antisym | reflexivity | reflexivity ]
      | unfold cmp_lexico; rewrite Z.compare_antisym;
        destruct (Z.compare level0 level); simpl;
        [ apply Z.compare_antisym | reflexivity | reflexivity ]
      | apply cmp_list_Z_antisym
      | apply Z.compare_antisym
      | apply cmp_list_Z_antisym
      | apply cmp_list_Z_antisym ].
  - reflexivity.
  - reflexivity.
Qed.

(** Transitivity for double_baking detail: (round_infos, bh_hash). *)
Lemma compare_baking_detail_trans : forall ri1 h1 ri2 h2 ri3 h3,
    cmp_lexico (compare_round_infos ri1 ri2) (fun _ => cmp_list_Z h1 h2) = Lt ->
    cmp_lexico (compare_round_infos ri2 ri3) (fun _ => cmp_list_Z h2 h3) = Lt ->
    cmp_lexico (compare_round_infos ri1 ri3) (fun _ => cmp_list_Z h1 h3) = Lt.
Proof.
  intros ri1 h1 ri2 h2 ri3 h3 H12 H23.
  unfold cmp_lexico in *.
  destruct (compare_round_infos ri1 ri2) eqn:Hr12;
  destruct (compare_round_infos ri2 ri3) eqn:Hr23; try discriminate.
  - rewrite (round_infos_eq_trans _ ri2 _ Hr12 Hr23). simpl.
    apply cmp_list_Z_trans with h2; assumption.
  - rewrite (compare_round_infos_eq_lt _ ri2 _ Hr12 Hr23). reflexivity.
  - rewrite (compare_round_infos_lt_eq _ ri2 _ Hr12 Hr23). reflexivity.
  - rewrite (compare_round_infos_trans ri1 ri2 ri3 Hr12 Hr23). reflexivity.
Qed.

(** Transitivity for dal_entrapment detail: (level, dal_weight). *)
Lemma compare_dal_detail_trans : forall l1 d1 l2 d2 l3 d3,
    cmp_lexico (Z.compare l1 l2) (fun _ => Z.compare d1 d2) = Lt ->
    cmp_lexico (Z.compare l2 l3) (fun _ => Z.compare d2 d3) = Lt ->
    cmp_lexico (Z.compare l1 l3) (fun _ => Z.compare d1 d3) = Lt.
Proof.
  intros l1 d1 l2 d2 l3 d3 H12 H23.
  unfold cmp_lexico in *.
  destruct (Z.compare l1 l2) eqn:Hl12; destruct (Z.compare l2 l3) eqn:Hl23;
    try discriminate.
  - apply Z.compare_eq in Hl12. apply Z.compare_eq in Hl23. subst.
    rewrite Z.compare_refl. simpl.
    destruct (Z.compare d1 d2) eqn:Hd12; destruct (Z.compare d2 d3) eqn:Hd23;
      try discriminate.
    (* only Lt/Lt survives *)
    apply Z.compare_lt_iff in Hd12. apply Z.compare_lt_iff in Hd23.
    apply Z.compare_lt_iff. exact (Z.lt_trans _ _ _ Hd12 Hd23).
  - apply Z.compare_eq in Hl12. subst. rewrite Hl23. reflexivity.
  - apply Z.compare_eq in Hl23. subst. rewrite Hl12. reflexivity.
  - apply Z.compare_lt_iff in Hl12. apply Z.compare_lt_iff in Hl23.
    assert (l1 < l3) as Hlt by exact (Z.lt_trans _ _ _ Hl12 Hl23).
    rewrite <- Z.compare_lt_iff in Hlt. rewrite Hlt. reflexivity.
Qed.

Lemma compare_anonymous_weight_trans : forall w1 w2 w3,
    compare_anonymous_weight w1 w2 = Lt ->
    compare_anonymous_weight w2 w3 = Lt ->
    compare_anonymous_weight w1 w3 = Lt.
Proof.
  intros w1 w2 w3 H12 H23.
  unfold compare_anonymous_weight in *.
  destruct (Z.compare (anon_tier w1) (anon_tier w2)) eqn:Eat12;
  destruct (Z.compare (anon_tier w2) (anon_tier w3)) eqn:Eat23;
    try discriminate.
  - (* Eq/Eq *)
    assert (Hat13 : Z.compare (anon_tier w1) (anon_tier w3) = Eq).
    { apply Z.compare_eq in Eat12. apply Z.compare_eq in Eat23.
      rewrite Eat12, Eat23. apply Z.compare_refl. }
    rewrite Hat13. simpl.
    destruct w1, w2, w3; simpl in *; try discriminate;
      [ eapply compare_round_infos_trans; eassumption
      | eapply compare_baking_detail_trans; eassumption
      | eapply compare_dal_detail_trans; eassumption
      | eapply cmp_list_Z_trans; eassumption
      | apply Z.compare_lt_iff; apply Z.compare_lt_iff in H12;
        apply Z.compare_lt_iff in H23; exact (Z.lt_trans _ _ _ H12 H23)
      | eapply cmp_list_Z_trans; eassumption
      | eapply cmp_list_Z_trans; eassumption ].
  - (* Eq/Lt *)
    apply Z.compare_eq in Eat12 as Heq12.
    assert (Hat13 : Z.compare (anon_tier w1) (anon_tier w3) = Lt)
      by (rewrite Heq12; exact Eat23).
    rewrite Hat13. reflexivity.
  - (* Lt/Eq *)
    apply Z.compare_eq in Eat23 as Heq23.
    assert (Hat13 : Z.compare (anon_tier w1) (anon_tier w3) = Lt)
      by (rewrite <- Heq23; exact Eat12).
    rewrite Hat13. reflexivity.
  - (* Lt/Lt *)
    assert (Hat13 : Z.compare (anon_tier w1) (anon_tier w3) = Lt).
    { apply Z.compare_lt_iff. apply Z.compare_lt_iff in Eat12.
      apply Z.compare_lt_iff in Eat23. exact (Z.lt_trans _ _ _ Eat12 Eat23). }
    rewrite Hat13. reflexivity.
Qed.

Lemma compare_anonymous_weight_trans_gt : forall w1 w2 w3,
    compare_anonymous_weight w1 w2 = Gt ->
    compare_anonymous_weight w2 w3 = Gt ->
    compare_anonymous_weight w1 w3 = Gt.
Proof.
  intros w1 w2 w3 H12 H23.
  rewrite compare_anonymous_weight_antisym in H12.
  destruct (compare_anonymous_weight w2 w1) eqn:E21; simpl in H12; try discriminate.
  rewrite compare_anonymous_weight_antisym in H23.
  destruct (compare_anonymous_weight w3 w2) eqn:E32; simpl in H23; try discriminate.
  rewrite compare_anonymous_weight_antisym.
  rewrite (compare_anonymous_weight_trans w3 w2 w1 E32 E21). reflexivity.
Qed.

(* ══════════════════════════════════════════════════════════════════════════ *)
(*  §7. compare_manager_weight total order                                     *)
(* ══════════════════════════════════════════════════════════════════════════ *)

(** Gas positivity for well-formed manager weights. *)
Definition manager_gas_pos (w : weight) : Prop :=
  match w with W_manager _ g _ => g > 0 | _ => True end.

Lemma compare_manager_weight_refl : forall w,
    compare_manager_weight w w = Eq.
Proof.
  intros w. unfold compare_manager_weight.
  destruct w; simpl; try reflexivity.
  unfold cmp_lexico.
  rewrite Z.compare_refl. simpl. apply cmp_list_Z_refl.
Qed.

Lemma compare_manager_weight_antisym : forall w1 w2,
    compare_manager_weight w1 w2 = CompOpp (compare_manager_weight w2 w1).
Proof.
  intros w1 w2. unfold compare_manager_weight.
  destruct w1, w2; simpl; try reflexivity.
  unfold cmp_lexico. rewrite Z.compare_antisym.
  destruct (Z.compare (fee0 * gas) (fee * gas0)); simpl;
    [ apply cmp_list_Z_antisym | reflexivity | reflexivity ].
Qed.

(** All three gas values must be positive for ratio-comparison transitivity. *)
Lemma compare_manager_weight_trans : forall w1 w2 w3,
    manager_gas_pos w1 ->
    manager_gas_pos w2 ->
    manager_gas_pos w3 ->
    compare_manager_weight w1 w2 = Lt ->
    compare_manager_weight w2 w3 = Lt ->
    compare_manager_weight w1 w3 = Lt.
Proof.
  intros w1 w2 w3 Hg1 Hg2 Hg3 H12 H23.
  unfold compare_manager_weight in *.
  destruct w1 as [| | | | | | | | | | | |f1 g1 s1|]; try discriminate.
  destruct w2 as [| | | | | | | | | | | |f2 g2 s2|]; try discriminate.
  destruct w3 as [| | | | | | | | | | | |f3 g3 s3|]; try discriminate.
  simpl in Hg1, Hg2, Hg3.
  assert (Hg1' : 0 < g1) by lia.
  assert (Hg2' : 0 < g2) by lia.
  assert (Hg3' : 0 < g3) by lia.
  unfold cmp_lexico in *.
  destruct (Z.compare (f1 * g2) (f2 * g1)) eqn:Hcmp12;
  destruct (Z.compare (f2 * g3) (f3 * g2)) eqn:Hcmp23; try discriminate.
  - (* Eq/Eq: equal ratios, fall through to source list *)
    apply Z.compare_eq in Hcmp12. apply Z.compare_eq in Hcmp23.
    assert (Hg2ne : g2 <> 0) by lia.
    assert (H1 : f1 * g2 * g3 = f3 * g2 * g1).
    { rewrite Hcmp12. rewrite <- Hcmp23. ring. }
    assert (Hprod13 : f1 * g3 = f3 * g1).
    { apply (proj1 (Z.mul_cancel_l (f1 * g3) (f3 * g1) g2 Hg2ne)).
      replace (g2 * (f1 * g3)) with (f1 * g2 * g3) by ring.
      replace (g2 * (f3 * g1)) with (f3 * g2 * g1) by ring.
      exact H1. }
    rewrite Hprod13. rewrite Z.compare_refl. simpl.
    apply cmp_list_Z_trans with s2; assumption.
  - (* Eq/Lt: f1*g2=f2*g1 and f2*g3<f3*g2 *)
    apply Z.compare_eq in Hcmp12. apply Z.compare_lt_iff in Hcmp23.
    assert (Z.compare (f1 * g3) (f3 * g1) = Lt).
    { apply Z.compare_lt_iff.
      apply (Z.mul_lt_mono_pos_r g2 (f1 * g3) (f3 * g1) Hg2').
      assert (HA : f1 * g3 * g2 = f1 * g2 * g3) by ring.
      assert (HB : f1 * g2 * g3 = f2 * g1 * g3) by (rewrite Hcmp12; ring).
      assert (HC : f2 * g1 * g3 = g1 * (f2 * g3)) by ring.
      apply (Z.mul_lt_mono_pos_l g1 (f2 * g3) (f3 * g2) Hg1') in Hcmp23.
      assert (HD : g1 * (f3 * g2) = f3 * g1 * g2) by ring.
      lia. }
    rewrite H. reflexivity.
  - (* Lt/Eq: f1*g2<f2*g1 and f2*g3=f3*g2 *)
    apply Z.compare_lt_iff in Hcmp12. apply Z.compare_eq in Hcmp23.
    assert (Z.compare (f1 * g3) (f3 * g1) = Lt).
    { apply Z.compare_lt_iff.
      apply (Z.mul_lt_mono_pos_r g2 (f1 * g3) (f3 * g1) Hg2').
      assert (HA : f1 * g3 * g2 = f1 * g2 * g3) by ring.
      apply (Z.mul_lt_mono_pos_r g3 (f1 * g2) (f2 * g1) Hg3') in Hcmp12.
      assert (HB : f2 * g1 * g3 = f3 * g1 * g2) by (nia).
      lia. }
    rewrite H. reflexivity.
  - (* Lt/Lt: f1*g2<f2*g1 and f2*g3<f3*g2 *)
    apply Z.compare_lt_iff in Hcmp12. apply Z.compare_lt_iff in Hcmp23.
    assert (Z.compare (f1 * g3) (f3 * g1) = Lt).
    { apply Z.compare_lt_iff.
      apply (Z.mul_lt_mono_pos_r g2 (f1 * g3) (f3 * g1) Hg2').
      assert (HA : f1 * g3 * g2 = f1 * g2 * g3) by ring.
      apply (Z.mul_lt_mono_pos_r g3 (f1 * g2) (f2 * g1) Hg3') in Hcmp12.
      assert (HB : f2 * g1 * g3 = g1 * (f2 * g3)) by ring.
      apply (Z.mul_lt_mono_pos_l g1 (f2 * g3) (f3 * g2) Hg1') in Hcmp23.
      assert (HC : g1 * (f3 * g2) = f3 * g1 * g2) by ring.
      lia. }
    rewrite H. reflexivity.
Qed.

Lemma compare_manager_weight_trans_gt : forall w1 w2 w3,
    manager_gas_pos w1 ->
    manager_gas_pos w2 ->
    manager_gas_pos w3 ->
    compare_manager_weight w1 w2 = Gt ->
    compare_manager_weight w2 w3 = Gt ->
    compare_manager_weight w1 w3 = Gt.
Proof.
  intros w1 w2 w3 Hg1 Hg2 Hg3 H12 H23.
  rewrite compare_manager_weight_antisym in H12.
  destruct (compare_manager_weight w2 w1) eqn:E21; simpl in H12; try discriminate.
  rewrite compare_manager_weight_antisym in H23.
  destruct (compare_manager_weight w3 w2) eqn:E32; simpl in H23; try discriminate.
  rewrite compare_manager_weight_antisym.
  rewrite (compare_manager_weight_trans w3 w2 w1 Hg3 Hg2 Hg1 E32 E21). reflexivity.
Qed.

(* ══════════════════════════════════════════════════════════════════════════ *)
(*  §8. compare_pass helpers                                                   *)
(* ══════════════════════════════════════════════════════════════════════════ *)

Lemma compare_pass_trans : forall p1 p2 p3,
    compare_pass p1 p2 = Lt ->
    compare_pass p2 p3 = Lt ->
    compare_pass p1 p3 = Lt.
Proof.
  intros p1 p2 p3 H12 H23. unfold compare_pass in *.
  apply Z.compare_lt_iff. apply Z.compare_lt_iff in H12.
  apply Z.compare_lt_iff in H23. exact (Z.lt_trans _ _ _ H12 H23).
Qed.

(* ══════════════════════════════════════════════════════════════════════════ *)
(*  §9. compare_operation_weight — top-level total order                       *)
(* ══════════════════════════════════════════════════════════════════════════ *)

(** Well-formed operation weight: manager weights must have gas > 0. *)
Definition wf_operation_weight (ow : operation_weight) : Prop :=
  match ow.(ow_pass) with
  | Manager => manager_gas_pos ow.(ow_weight)
  | _       => True
  end.

Theorem compare_operation_weight_refl : forall ow,
    compare_operation_weight ow ow = Eq.
Proof.
  intros [p w]. unfold compare_operation_weight. simpl.
  destruct p;
    [ apply compare_consensus_weight_refl
    | apply compare_vote_weight_refl
    | apply compare_anonymous_weight_refl
    | apply compare_manager_weight_refl
    | reflexivity ].
Qed.

Lemma compare_pass_antisym : forall p1 p2,
    compare_pass p1 p2 = CompOpp (compare_pass p2 p1).
Proof.
  intros p1 p2. unfold compare_pass. apply Z.compare_antisym.
Qed.

Theorem compare_operation_weight_antisym : forall ow1 ow2,
    compare_operation_weight ow1 ow2 = CompOpp (compare_operation_weight ow2 ow1).
Proof.
  intros [p1 w1] [p2 w2]. unfold compare_operation_weight. simpl.
  destruct p1, p2;
    [ apply compare_consensus_weight_antisym
    | apply compare_pass_antisym | apply compare_pass_antisym
    | apply compare_pass_antisym | apply compare_pass_antisym
    | apply compare_pass_antisym
    | apply compare_vote_weight_antisym
    | apply compare_pass_antisym | apply compare_pass_antisym
    | apply compare_pass_antisym | apply compare_pass_antisym
    | apply compare_pass_antisym
    | apply compare_anonymous_weight_antisym
    | apply compare_pass_antisym | apply compare_pass_antisym
    | apply compare_pass_antisym | apply compare_pass_antisym
    | apply compare_pass_antisym
    | apply compare_manager_weight_antisym
    | apply compare_pass_antisym | apply compare_pass_antisym
    | apply compare_pass_antisym | apply compare_pass_antisym
    | apply compare_pass_antisym | reflexivity ].
Qed.

Theorem compare_operation_weight_trans : forall ow1 ow2 ow3,
    wf_operation_weight ow1 ->
    wf_operation_weight ow2 ->
    wf_operation_weight ow3 ->
    compare_operation_weight ow1 ow2 = Lt ->
    compare_operation_weight ow2 ow3 = Lt ->
    compare_operation_weight ow1 ow3 = Lt.
Proof.
  intros [p1 w1] [p2 w2] [p3 w3] Hwf1 Hwf2 Hwf3 H12 H23.
  unfold compare_operation_weight, wf_operation_weight in *. simpl in *.
  destruct p1, p2, p3; simpl in *; try discriminate;
  try (apply compare_consensus_weight_trans with w2; assumption);
  try (apply compare_vote_weight_trans with w2; assumption);
  try (apply compare_anonymous_weight_trans with w2; assumption);
  try (apply (compare_manager_weight_trans w1 w2 w3 Hwf1 Hwf2 Hwf3); assumption);
  try exact H23;
  try exact H12;
  (unfold compare_pass in *; apply Z.compare_lt_iff;
   apply Z.compare_lt_iff in H12; apply Z.compare_lt_iff in H23; simpl in *; lia).
Qed.

Theorem compare_operation_weight_trans_gt : forall ow1 ow2 ow3,
    wf_operation_weight ow1 ->
    wf_operation_weight ow2 ->
    wf_operation_weight ow3 ->
    compare_operation_weight ow1 ow2 = Gt ->
    compare_operation_weight ow2 ow3 = Gt ->
    compare_operation_weight ow1 ow3 = Gt.
Proof.
  intros ow1 ow2 ow3 Hwf1 Hwf2 Hwf3 H12 H23.
  rewrite compare_operation_weight_antisym in H12.
  destruct (compare_operation_weight ow2 ow1) eqn:E21; simpl in H12; try discriminate.
  rewrite compare_operation_weight_antisym in H23.
  destruct (compare_operation_weight ow3 ow2) eqn:E32; simpl in H23; try discriminate.
  rewrite compare_operation_weight_antisym.
  rewrite (compare_operation_weight_trans ow3 ow2 ow1 Hwf3 Hwf2 Hwf1 E32 E21). reflexivity.
Qed.

Theorem compare_operation_weight_total : forall ow1 ow2,
    compare_operation_weight ow1 ow2 = Eq \/
    compare_operation_weight ow1 ow2 = Lt \/
    compare_operation_weight ow1 ow2 = Gt.
Proof.
  intros ow1 ow2.
  destruct (compare_operation_weight ow1 ow2) eqn:H.
  - left. reflexivity.
  - right. left. reflexivity.
  - right. right. reflexivity.
Qed.
