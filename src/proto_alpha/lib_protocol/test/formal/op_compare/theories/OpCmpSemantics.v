(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Semantic ordering theorems.

    These theorems explain *why* the comparison orders operations the way
    it does: consensus operations are always preferred over voting, which
    are preferred over anonymous, which are preferred over manager.

    Within each pass, additional semantic lemmas describe the ordering
    of sub-kinds. *)

From Stdlib Require Import ZArith List Lia.
Require Import OpCmpTypes OpCmpFunction OpCmpTotalOrder.
Import ListNotations.
Open Scope Z_scope.

(* ── 1. Cross-pass ordering ──────────────────────────────────────────────── *)

(** Any consensus operation outranks any operation of a lesser pass. *)
Theorem consensus_gt_voting : forall wc wv,
    compare_operation_weight {| ow_pass := Consensus; ow_weight := wc |}
                             {| ow_pass := Voting;    ow_weight := wv |} = Gt.
Proof. intros. unfold compare_operation_weight, compare_pass. reflexivity. Qed.

Theorem consensus_gt_anonymous : forall wc wa,
    compare_operation_weight {| ow_pass := Consensus; ow_weight := wc |}
                             {| ow_pass := Anonymous; ow_weight := wa |} = Gt.
Proof. intros. unfold compare_operation_weight, compare_pass. reflexivity. Qed.

Theorem consensus_gt_manager : forall wc wm,
    compare_operation_weight {| ow_pass := Consensus; ow_weight := wc |}
                             {| ow_pass := Manager;   ow_weight := wm |} = Gt.
Proof. intros. unfold compare_operation_weight, compare_pass. reflexivity. Qed.

Theorem consensus_gt_noop : forall wc,
    compare_operation_weight {| ow_pass := Consensus; ow_weight := wc |}
                             {| ow_pass := Noop;      ow_weight := W_noop |} = Gt.
Proof. intros. unfold compare_operation_weight, compare_pass. reflexivity. Qed.

Theorem voting_gt_anonymous : forall wv wa,
    compare_operation_weight {| ow_pass := Voting;    ow_weight := wv |}
                             {| ow_pass := Anonymous; ow_weight := wa |} = Gt.
Proof. intros. unfold compare_operation_weight, compare_pass. reflexivity. Qed.

Theorem voting_gt_manager : forall wv wm,
    compare_operation_weight {| ow_pass := Voting;  ow_weight := wv |}
                             {| ow_pass := Manager; ow_weight := wm |} = Gt.
Proof. intros. unfold compare_operation_weight, compare_pass. reflexivity. Qed.

Theorem voting_gt_noop : forall wv,
    compare_operation_weight {| ow_pass := Voting;  ow_weight := wv |}
                             {| ow_pass := Noop;    ow_weight := W_noop |} = Gt.
Proof. intros. unfold compare_operation_weight, compare_pass. reflexivity. Qed.

Theorem anonymous_gt_manager : forall wa wm,
    compare_operation_weight {| ow_pass := Anonymous; ow_weight := wa |}
                             {| ow_pass := Manager;   ow_weight := wm |} = Gt.
Proof. intros. unfold compare_operation_weight, compare_pass. reflexivity. Qed.

Theorem anonymous_gt_noop : forall wa,
    compare_operation_weight {| ow_pass := Anonymous; ow_weight := wa |}
                             {| ow_pass := Noop;      ow_weight := W_noop |} = Gt.
Proof. intros. unfold compare_operation_weight, compare_pass. reflexivity. Qed.

Theorem manager_gt_noop : forall wm,
    compare_operation_weight {| ow_pass := Manager; ow_weight := wm |}
                             {| ow_pass := Noop;    ow_weight := W_noop |} = Gt.
Proof. intros. unfold compare_operation_weight, compare_pass. reflexivity. Qed.

(* ── 2. Within-consensus semantics ──────────────────────────────────────── *)

(** An aggregate attestation outranks a plain attestation at the same round. *)
Theorem aggregate_gt_attestation_same_round : forall ri c s d,
    compare_consensus_weight (W_aggregate ri c) (W_attestation ri s d) = Gt.
Proof.
  intros. unfold compare_consensus_weight.
  rewrite compare_round_infos_refl. simpl.
  (* consensus_tier (W_aggregate) = 2, consensus_tier (W_attestation) = 1 *)
  reflexivity.
Qed.

(** An aggregate attestation outranks a preattestation at the same round. *)
Theorem aggregate_gt_preattestation_same_round : forall ri c s,
    compare_consensus_weight (W_aggregate ri c) (W_preattestation ri s) = Gt.
Proof.
  intros. unfold compare_consensus_weight.
  rewrite compare_round_infos_refl. simpl. reflexivity.
Qed.

(** A plain attestation outranks a preattestation at the same round. *)
Theorem attestation_gt_preattestation_same_round : forall ri s1 d s2,
    compare_consensus_weight (W_attestation ri s1 d) (W_preattestation ri s2) = Gt.
Proof.
  intros. unfold compare_consensus_weight.
  rewrite compare_round_infos_refl. simpl. reflexivity.
Qed.

(** Higher level wins within the same consensus kind (attestation example). *)
Theorem attestation_higher_level_wins : forall l1 l2 r s d,
    l1 > l2 ->
    compare_consensus_weight
      (W_attestation {| ri_level := l1; ri_round := r |} s d)
      (W_attestation {| ri_level := l2; ri_round := r |} s d) = Gt.
Proof.
  intros l1 l2 r s d Hgt.
  unfold compare_consensus_weight, compare_round_infos, cmp_lexico. simpl.
  assert (Z.compare l1 l2 = Gt) by (apply Z.compare_gt_iff; lia).
  rewrite H. reflexivity.
Qed.

(** Higher round wins within the same consensus kind (attestation example). *)
Theorem attestation_higher_round_wins : forall l r1 r2 s d,
    r1 > r2 ->
    compare_consensus_weight
      (W_attestation {| ri_level := l; ri_round := r1 |} s d)
      (W_attestation {| ri_level := l; ri_round := r2 |} s d) = Gt.
Proof.
  intros l r1 r2 s d Hgt.
  unfold compare_consensus_weight, compare_round_infos, cmp_lexico. simpl.
  rewrite Z.compare_refl. simpl.
  assert (Z.compare r1 r2 = Gt) by (apply Z.compare_gt_iff; lia).
  rewrite H. reflexivity.
Qed.

(* ── 3. Within-voting semantics ──────────────────────────────────────────── *)

(** Proposals outrank ballots at the same (period, source). *)
Theorem proposals_gt_ballot : forall p s,
    compare_vote_weight (W_proposals p s) (W_ballot p s) = Gt.
Proof.
  intros. unfold compare_vote_weight. reflexivity.
Qed.

(* ── 4. Within-anonymous semantics ──────────────────────────────────────── *)

(** Double-consensus evidence outranks double-baking evidence unconditionally. *)
Theorem double_consensus_gt_double_baking : forall ri1 ri2 h,
    compare_anonymous_weight (W_double_consensus ri1) (W_double_baking ri2 h) = Gt.
Proof.
  intros. unfold compare_anonymous_weight. reflexivity.
Qed.

(** Double-baking evidence outranks DAL entrapment evidence unconditionally. *)
Theorem double_baking_gt_dal_entrapment : forall ri h l d,
    compare_anonymous_weight (W_double_baking ri h) (W_dal_entrapment l d) = Gt.
Proof.
  intros. unfold compare_anonymous_weight. reflexivity.
Qed.

(** DAL entrapment evidence outranks VDF revelation unconditionally. *)
Theorem dal_entrapment_gt_vdf : forall l d r,
    compare_anonymous_weight (W_dal_entrapment l d) (W_vdf r) = Gt.
Proof.
  intros. unfold compare_anonymous_weight. reflexivity.
Qed.

(** VDF revelation outranks seed-nonce revelation unconditionally. *)
Theorem vdf_gt_seed_nonce : forall r l,
    compare_anonymous_weight (W_vdf r) (W_seed_nonce l) = Gt.
Proof.
  intros. unfold compare_anonymous_weight. reflexivity.
Qed.

(** Seed-nonce revelation outranks activate-account unconditionally. *)
Theorem seed_nonce_gt_activate : forall l p,
    compare_anonymous_weight (W_seed_nonce l) (W_activate p) = Gt.
Proof.
  intros. unfold compare_anonymous_weight. reflexivity.
Qed.

(** Activate-account outranks drain-delegate unconditionally. *)
Theorem activate_gt_drain_delegate : forall p1 p2,
    compare_anonymous_weight (W_activate p1) (W_drain_delegate p2) = Gt.
Proof.
  intros. unfold compare_anonymous_weight. reflexivity.
Qed.

(* ── 5. Within-manager semantics ─────────────────────────────────────────── *)

(** Higher fee-to-gas ratio wins (cross-multiplication form). *)
Theorem manager_higher_ratio_wins : forall f1 g1 s1 f2 g2 s2,
    g1 > 0 -> g2 > 0 ->
    f1 * g2 > f2 * g1 ->
    compare_manager_weight (W_manager f1 g1 s1) (W_manager f2 g2 s2) = Gt.
Proof.
  intros f1 g1 s1 f2 g2 s2 Hg1 Hg2 Hratio.
  unfold compare_manager_weight, cmp_lexico.
  assert (Z.compare (f1 * g2) (f2 * g1) = Gt) by (apply Z.compare_gt_iff; lia).
  rewrite H. reflexivity.
Qed.

(** With equal ratios, larger source wins lexicographically. *)
Theorem manager_equal_ratio_source_decides : forall f1 g1 s1 f2 g2 s2,
    g1 > 0 -> g2 > 0 ->
    f1 * g2 = f2 * g1 ->
    cmp_list_Z s1 s2 = Gt ->
    compare_manager_weight (W_manager f1 g1 s1) (W_manager f2 g2 s2) = Gt.
Proof.
  intros f1 g1 s1 f2 g2 s2 Hg1 Hg2 Heq Hsrc.
  unfold compare_manager_weight, cmp_lexico.
  assert (Z.compare (f1 * g2) (f2 * g1) = Eq) by (rewrite Heq; apply Z.compare_refl).
  rewrite H. simpl. exact Hsrc.
Qed.
