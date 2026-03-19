(** OpCmpSemantics — Semantic ordering theorems for [compare_weight].

    Two families of results:

    1. Cross-pass dominance: any operation with a strictly lower pass rank
       beats any operation with a strictly higher pass rank (returns Gt).
       Corollaries cover every cross-pass pair
       (consensus/voting/anonymous/manager/noop).

    2. Within-pass ordering: what makes one operation beat another within
       the same pass — round dominance, slot preference, DAL weight,
       fee/gas ratio, etc.  Each theorem states one semantic dimension
       in isolation (the comparison returns Gt when that dimension
       strictly dominates). *)

From Stdlib Require Import ZArith List Lia.
From OpCmpSpec Require Import OpCmpTypes OpCmpFunction OpCmpTotalOrder.

Open Scope Z_scope.

(** ================================================================= *)
(** 1. Cross-pass dominance                                           *)
(** ================================================================= *)

(** General lemma: lower pass rank → higher priority (Gt). *)
Lemma compare_weight_lower_pass_Gt : forall w1 w2,
    (pass_of w1 < pass_of w2)%nat ->
    compare_weight w1 w2 = Gt.
Proof.
  intros w1 w2 H.
  unfold compare_weight.
  assert (Hc : cmp_nat (pass_of w1) (pass_of w2) = Lt).
  { unfold cmp_nat. rewrite Nat.compare_lt_iff. exact H. }
  rewrite Hc. reflexivity.
Qed.

(** General lemma: higher pass rank → lower priority (Lt). *)
Lemma compare_weight_higher_pass_Lt : forall w1 w2,
    (pass_of w2 < pass_of w1)%nat ->
    compare_weight w1 w2 = Lt.
Proof.
  intros w1 w2 H.
  unfold compare_weight.
  assert (Hc : cmp_nat (pass_of w1) (pass_of w2) = Gt).
  { unfold cmp_nat. rewrite Nat.compare_gt_iff. exact H. }
  rewrite Hc. reflexivity.
Qed.

(** ── Per-pair corollaries ──────────────────────────────────────── *)

Lemma consensus_Gt_voting : forall w1 w2,
    is_consensus w1 -> is_voting w2 -> compare_weight w1 w2 = Gt.
Proof.
  intros w1 w2 H1 H2. apply compare_weight_lower_pass_Gt.
  unfold is_consensus, is_voting, pass_consensus, pass_voting in *. lia.
Qed.

Lemma consensus_Gt_anonymous : forall w1 w2,
    is_consensus w1 -> is_anonymous w2 -> compare_weight w1 w2 = Gt.
Proof.
  intros w1 w2 H1 H2. apply compare_weight_lower_pass_Gt.
  unfold is_consensus, is_anonymous, pass_consensus, pass_anonymous in *. lia.
Qed.

Lemma consensus_Gt_manager : forall w1 w2,
    is_consensus w1 -> is_manager w2 -> compare_weight w1 w2 = Gt.
Proof.
  intros w1 w2 H1 H2. apply compare_weight_lower_pass_Gt.
  unfold is_consensus, is_manager, pass_consensus, pass_manager in *. lia.
Qed.

Lemma consensus_Gt_noop : forall w1 w2,
    is_consensus w1 -> is_noop w2 -> compare_weight w1 w2 = Gt.
Proof.
  intros w1 w2 H1 H2. apply compare_weight_lower_pass_Gt.
  unfold is_consensus, is_noop, pass_consensus, pass_noop in *. lia.
Qed.

Lemma voting_Gt_anonymous : forall w1 w2,
    is_voting w1 -> is_anonymous w2 -> compare_weight w1 w2 = Gt.
Proof.
  intros w1 w2 H1 H2. apply compare_weight_lower_pass_Gt.
  unfold is_voting, is_anonymous, pass_voting, pass_anonymous in *. lia.
Qed.

Lemma voting_Gt_manager : forall w1 w2,
    is_voting w1 -> is_manager w2 -> compare_weight w1 w2 = Gt.
Proof.
  intros w1 w2 H1 H2. apply compare_weight_lower_pass_Gt.
  unfold is_voting, is_manager, pass_voting, pass_manager in *. lia.
Qed.

Lemma voting_Gt_noop : forall w1 w2,
    is_voting w1 -> is_noop w2 -> compare_weight w1 w2 = Gt.
Proof.
  intros w1 w2 H1 H2. apply compare_weight_lower_pass_Gt.
  unfold is_voting, is_noop, pass_voting, pass_noop in *. lia.
Qed.

Lemma anonymous_Gt_manager : forall w1 w2,
    is_anonymous w1 -> is_manager w2 -> compare_weight w1 w2 = Gt.
Proof.
  intros w1 w2 H1 H2. apply compare_weight_lower_pass_Gt.
  unfold is_anonymous, is_manager, pass_anonymous, pass_manager in *. lia.
Qed.

Lemma anonymous_Gt_noop : forall w1 w2,
    is_anonymous w1 -> is_noop w2 -> compare_weight w1 w2 = Gt.
Proof.
  intros w1 w2 H1 H2. apply compare_weight_lower_pass_Gt.
  unfold is_anonymous, is_noop, pass_anonymous, pass_noop in *. lia.
Qed.

Lemma manager_Gt_noop : forall w1 w2,
    is_manager w1 -> is_noop w2 -> compare_weight w1 w2 = Gt.
Proof.
  intros w1 w2 H1 H2. apply compare_weight_lower_pass_Gt.
  unfold is_manager, is_noop, pass_manager, pass_noop in *. lia.
Qed.

(** ================================================================= *)
(** 2. Within-consensus ordering                                      *)
(** ================================================================= *)

(** Farther (level, round) → preattestation wins. *)
Lemma preattestation_round_Gt : forall l1 r1 s1 l2 r2 s2,
    cmp_round_infos l1 r1 l2 r2 = Gt ->
    compare_weight (OW_preattestation l1 r1 s1) (OW_preattestation l2 r2 s2) = Gt.
Proof.
  intros l1 r1 s1 l2 r2 s2 Hr.
  unfold compare_weight, compare_consensus_weight. simpl.
  (* goal: match cmp_round_infos l1 r1 l2 r2 with Eq => ... | c => c end = Gt *)
  rewrite Hr. reflexivity.
Qed.

(** Same (level, round), smaller slot → preattestation wins. *)
Lemma preattestation_slot_Gt : forall l r s1 s2,
    (s1 < s2)%nat ->
    compare_weight (OW_preattestation l r s1) (OW_preattestation l r s2) = Gt.
Proof.
  intros l r s1 s2 Hs.
  unfold compare_weight, compare_consensus_weight. simpl.
  (* goal: match cmp_round_infos l r l r with Eq => cmp_reverse (cmp_nat s1 s2) | c => c end = Gt *)
  rewrite cmp_round_infos_refl. simpl.
  (* goal: cmp_reverse (cmp_nat s1 s2) = Gt *)
  assert (Hs12 : cmp_nat s1 s2 = Lt).
  { unfold cmp_nat. rewrite Nat.compare_lt_iff. exact Hs. }
  unfold cmp_reverse. rewrite Hs12. reflexivity.
Qed.

(** Farther (level, round) → attestation wins. *)
Lemma attestation_round_Gt : forall l1 r1 s1 d1 l2 r2 s2 d2,
    cmp_round_infos l1 r1 l2 r2 = Gt ->
    compare_weight (OW_attestation l1 r1 s1 d1) (OW_attestation l2 r2 s2 d2) = Gt.
Proof.
  intros l1 r1 s1 d1 l2 r2 s2 d2 Hr.
  unfold compare_weight, compare_consensus_weight. simpl.
  (* goal: match (match cmp_round_infos l1 r1 l2 r2 with Eq => ... | c => c end) with ... end = Gt *)
  rewrite Hr. reflexivity.
Qed.

(** Same (level, round), smaller slot → attestation wins. *)
Lemma attestation_slot_Gt : forall l r s1 d1 s2 d2,
    (s1 < s2)%nat ->
    compare_weight (OW_attestation l r s1 d1) (OW_attestation l r s2 d2) = Gt.
Proof.
  intros l r s1 d1 s2 d2 Hs.
  unfold compare_weight, compare_consensus_weight. simpl.
  rewrite cmp_round_infos_refl. simpl.
  (* goal: match cmp_reverse (cmp_nat s1 s2) with Eq => cmp_nat d1 d2 | c => c end = Gt *)
  assert (Hs12 : cmp_nat s1 s2 = Lt).
  { unfold cmp_nat. rewrite Nat.compare_lt_iff. exact Hs. }
  unfold cmp_reverse. rewrite Hs12. reflexivity.
Qed.

(** Same (level, round, slot), higher DAL weight → attestation wins. *)
Lemma attestation_dal_Gt : forall l r s d1 d2,
    (d1 > d2)%nat ->
    compare_weight (OW_attestation l r s d1) (OW_attestation l r s d2) = Gt.
Proof.
  intros l r s d1 d2 Hd.
  unfold compare_weight, compare_consensus_weight. simpl.
  rewrite cmp_round_infos_refl. simpl.
  rewrite cmp_reverse_nat_refl. simpl.
  (* goal: cmp_nat d1 d2 = Gt *)
  unfold cmp_nat. rewrite Nat.compare_gt_iff. exact Hd.
Qed.

(** Farther (level, round) → aggregate wins. *)
Lemma aggregate_round_Gt : forall l1 r1 c1 l2 r2 c2,
    cmp_round_infos l1 r1 l2 r2 = Gt ->
    compare_weight (OW_aggregate l1 r1 c1) (OW_aggregate l2 r2 c2) = Gt.
Proof.
  intros l1 r1 c1 l2 r2 c2 Hr.
  unfold compare_weight, compare_consensus_weight. simpl.
  rewrite Hr. reflexivity.
Qed.

(** ================================================================= *)
(** 3. Within-voting ordering                                         *)
(** ================================================================= *)

(** Proposals always beats Ballot (regardless of fields). *)
Lemma proposals_Gt_ballot : forall p1 s1 p2 s2,
    compare_weight (OW_proposals p1 s1) (OW_ballot p2 s2) = Gt.
Proof.
  intros p1 s1 p2 s2.
  unfold compare_weight, compare_vote_weight. simpl. reflexivity.
Qed.

(** Higher period → proposals wins. *)
Lemma proposals_period_Gt : forall p1 s1 p2 s2,
    p1 > p2 ->
    compare_weight (OW_proposals p1 s1) (OW_proposals p2 s2) = Gt.
Proof.
  intros p1 s1 p2 s2 Hp.
  unfold compare_weight, compare_vote_weight. simpl.
  (* goal: match cmp_Z p1 p2 with Eq => cmp_list_Z s1 s2 | c => c end = Gt *)
  assert (Hc : cmp_Z p1 p2 = Gt).
  { unfold cmp_Z. rewrite Z.compare_gt_iff. lia. }
  rewrite Hc. reflexivity.
Qed.

(** Higher period → ballot wins. *)
Lemma ballot_period_Gt : forall p1 s1 p2 s2,
    p1 > p2 ->
    compare_weight (OW_ballot p1 s1) (OW_ballot p2 s2) = Gt.
Proof.
  intros p1 s1 p2 s2 Hp.
  unfold compare_weight, compare_vote_weight. simpl.
  assert (Hc : cmp_Z p1 p2 = Gt).
  { unfold cmp_Z. rewrite Z.compare_gt_iff. lia. }
  rewrite Hc. reflexivity.
Qed.

(** ================================================================= *)
(** 4. Within-anonymous ordering                                      *)
(** ================================================================= *)

(** double_consensus beats double_baking (regardless of fields). *)
Lemma double_consensus_Gt_double_baking : forall l1 r1 l2 r2 h2,
    compare_weight (OW_double_consensus l1 r1) (OW_double_baking l2 r2 h2) = Gt.
Proof.
  intros. unfold compare_weight, compare_anonymous_weight. simpl. reflexivity.
Qed.

(** double_consensus beats dal_entrapment. *)
Lemma double_consensus_Gt_dal_entrapment : forall l1 r1 l2 d2,
    compare_weight (OW_double_consensus l1 r1) (OW_dal_entrapment l2 d2) = Gt.
Proof.
  intros. unfold compare_weight, compare_anonymous_weight. simpl. reflexivity.
Qed.

(** double_baking beats dal_entrapment. *)
Lemma double_baking_Gt_dal_entrapment : forall l1 r1 h1 l2 d2,
    compare_weight (OW_double_baking l1 r1 h1) (OW_dal_entrapment l2 d2) = Gt.
Proof.
  intros. unfold compare_weight, compare_anonymous_weight. simpl. reflexivity.
Qed.

(** seed_nonce beats activate_account. *)
Lemma seed_nonce_Gt_activate_account : forall l1 p2,
    compare_weight (OW_seed_nonce l1) (OW_activate_account p2) = Gt.
Proof.
  intros. unfold compare_weight, compare_anonymous_weight. simpl. reflexivity.
Qed.

(** activate_account beats drain_delegate. *)
Lemma activate_account_Gt_drain_delegate : forall p1 p2,
    compare_weight (OW_activate_account p1) (OW_drain_delegate p2) = Gt.
Proof.
  intros. unfold compare_weight, compare_anonymous_weight. simpl. reflexivity.
Qed.

(** ================================================================= *)
(** 5. Within-manager ordering                                        *)
(** ================================================================= *)

(** Higher fee/gas ratio → manager wins.
    Stated via cross-multiplication to avoid rationals:
    fee1/gas1 > fee2/gas2  iff  fee1 * eff(gas2) > fee2 * eff(gas1). *)
Lemma manager_ratio_Gt : forall fee1 gas1 src1 fee2 gas2 src2,
    let g1 := effective_gas gas1 in
    let g2 := effective_gas gas2 in
    fee1 * g2 > fee2 * g1 ->
    compare_weight (OW_manager fee1 gas1 src1) (OW_manager fee2 gas2 src2) = Gt.
Proof.
  intros fee1 gas1 src1 fee2 gas2 src2 g1 g2 Hratio.
  unfold compare_weight, compare_manager_weight. simpl.
  (* goal has effective_gas gas1 / gas2 literally after simpl *)
  assert (Hc : cmp_Z (fee1 * effective_gas gas2) (fee2 * effective_gas gas1) = Gt).
  { unfold cmp_Z. rewrite Z.compare_gt_iff. lia. }
  rewrite Hc. reflexivity.
Qed.

(** Same fee/gas ratio, lexicographically greater source bytes → manager wins. *)
Lemma manager_same_ratio_src_Gt : forall fee1 gas1 src1 fee2 gas2 src2,
    let g1 := effective_gas gas1 in
    let g2 := effective_gas gas2 in
    fee1 * g2 = fee2 * g1 ->
    cmp_list_Z src1 src2 = Gt ->
    compare_weight (OW_manager fee1 gas1 src1) (OW_manager fee2 gas2 src2) = Gt.
Proof.
  intros fee1 gas1 src1 fee2 gas2 src2 g1 g2 Hratio Hsrc.
  unfold compare_weight, compare_manager_weight. simpl.
  assert (Hc : cmp_Z (fee1 * effective_gas gas2) (fee2 * effective_gas gas1) = Eq).
  { unfold cmp_Z. rewrite Z.compare_eq_iff. lia. }
  rewrite Hc. simpl. exact Hsrc.
Qed.
