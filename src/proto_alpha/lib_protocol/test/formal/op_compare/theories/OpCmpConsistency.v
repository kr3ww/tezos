(** OpCmpConsistency — Ground-term test vectors for [compare_weight].

    Each [Example] states a concrete comparison result on fully-ground
    [operation_weight] values and is closed by [reflexivity]: Rocq's
    kernel evaluates both sides and checks they are definitionally equal.

    These tests document the expected behaviour of the comparison function
    and serve as a lightweight regression suite: if any [Example] fails to
    compile the spec has diverged from the intended semantics.

    Coverage:
      § 1  Cross-pass dominance (every pass pair)
      § 2  Within-consensus (preattestation, attestation, aggregate,
             and cross-kind ties resolved by the constant Gt/Lt)
      § 3  Within-voting (proposals vs ballot, period dominance)
      § 4  Within-anonymous (priority ladder + same-kind by fields)
      § 5  Within-manager (fee/gas ratio and source tiebreak) *)

From Stdlib Require Import ZArith List.
Import ListNotations.
From OpCmpSpec Require Import OpCmpTypes OpCmpFunction.

Open Scope Z_scope.

(** ================================================================= *)
(** § 1  Cross-pass dominance                                         *)
(** ================================================================= *)

(** Consensus (pass 0) beats every other pass. *)
Example ex_consensus_Gt_voting :
    compare_weight (OW_preattestation 1 0 0) (OW_proposals 0 []) = Gt.
Proof. reflexivity. Qed.

Example ex_consensus_Gt_anonymous :
    compare_weight (OW_attestation 2 1 0 0) (OW_double_baking 2 1 []) = Gt.
Proof. reflexivity. Qed.

Example ex_consensus_Gt_manager :
    compare_weight (OW_aggregate 1 0 ([] : list nat)) (OW_manager 1000 1 []) = Gt.
Proof. reflexivity. Qed.

Example ex_consensus_Gt_noop :
    compare_weight (OW_preattestation 0 0 0) OW_noop = Gt.
Proof. reflexivity. Qed.

(** Voting (pass 1) beats anonymous, manager, noop. *)
Example ex_voting_Gt_anonymous :
    compare_weight (OW_ballot 3 []) (OW_seed_nonce 3) = Gt.
Proof. reflexivity. Qed.

Example ex_voting_Gt_manager :
    compare_weight (OW_proposals 1 []) (OW_manager 999 1 []) = Gt.
Proof. reflexivity. Qed.

Example ex_voting_Gt_noop :
    compare_weight (OW_ballot 0 []) OW_noop = Gt.
Proof. reflexivity. Qed.

(** Anonymous (pass 2) beats manager and noop. *)
Example ex_anonymous_Gt_manager :
    compare_weight (OW_drain_delegate [1]) (OW_manager 500 1 []) = Gt.
Proof. reflexivity. Qed.

Example ex_anonymous_Gt_noop :
    compare_weight (OW_activate_account [42]) OW_noop = Gt.
Proof. reflexivity. Qed.

(** Manager (pass 3) beats noop. *)
Example ex_manager_Gt_noop :
    compare_weight (OW_manager 1 1 []) OW_noop = Gt.
Proof. reflexivity. Qed.

(** Lower priority in the other direction. *)
Example ex_manager_Lt_consensus :
    compare_weight (OW_manager 1000 1 []) (OW_preattestation 0 0 0) = Lt.
Proof. reflexivity. Qed.

(** ================================================================= *)
(** § 2  Within-consensus                                             *)
(** ================================================================= *)

(** Preattestation: farther level wins. *)
Example ex_preat_level :
    compare_weight (OW_preattestation 5 0 0) (OW_preattestation 4 0 0) = Gt.
Proof. reflexivity. Qed.

(** Preattestation: same level, farther round wins. *)
Example ex_preat_round :
    compare_weight (OW_preattestation 3 2 0) (OW_preattestation 3 1 0) = Gt.
Proof. reflexivity. Qed.

(** Preattestation: same (level, round), smaller slot wins. *)
Example ex_preat_slot :
    compare_weight (OW_preattestation 3 1 1) (OW_preattestation 3 1 2) = Gt.
Proof. reflexivity. Qed.

(** Preattestation: identical → Eq. *)
Example ex_preat_eq :
    compare_weight (OW_preattestation 3 1 0) (OW_preattestation 3 1 0) = Eq.
Proof. reflexivity. Qed.

(** Attestation: farther level wins. *)
Example ex_attest_level :
    compare_weight (OW_attestation 10 0 0 0) (OW_attestation 9 0 0 0) = Gt.
Proof. reflexivity. Qed.

(** Attestation: same (level, round, slot), higher DAL weight wins. *)
Example ex_attest_dal :
    compare_weight (OW_attestation 5 1 0 3) (OW_attestation 5 1 0 2) = Gt.
Proof. reflexivity. Qed.

(** Aggregate: farther round wins. *)
Example ex_agg_round :
    compare_weight (OW_aggregate 2 3 [0%nat; 1%nat]) (OW_aggregate 2 2 [0%nat; 1%nat]) = Gt.
Proof. reflexivity. Qed.

(** Aggregate: same (level, round), larger committee lex wins. *)
Example ex_agg_committee :
    compare_weight (OW_aggregate 2 1 [0%nat; 2%nat]) (OW_aggregate 2 1 [0%nat; 1%nat]) = Gt.
Proof. reflexivity. Qed.

(** Cross-kind: attestation vs preattestation, same (level, round) → attest wins. *)
Example ex_attest_vs_preat_eq_round :
    compare_weight (OW_attestation 3 1 0 0) (OW_preattestation 3 1 0) = Gt.
Proof. reflexivity. Qed.

(** Cross-kind: preattestation vs attestation, same (level, round) → preat loses. *)
Example ex_preat_vs_attest_eq_round :
    compare_weight (OW_preattestation 3 1 0) (OW_attestation 3 1 0 0) = Lt.
Proof. reflexivity. Qed.

(** Cross-kind: aggregate vs attestation, farther round wins outright. *)
Example ex_agg_vs_attest_round :
    compare_weight (OW_aggregate 5 2 ([] : list nat)) (OW_attestation 5 1 0 0) = Gt.
Proof. reflexivity. Qed.

(** Cross-kind: attestation vs aggregate, same (level, round) → attest loses. *)
Example ex_attest_vs_agg_eq_round :
    compare_weight (OW_attestation 3 1 0 0) (OW_aggregate 3 1 ([] : list nat)) = Lt.
Proof. reflexivity. Qed.

(** ================================================================= *)
(** § 3  Within-voting                                                *)
(** ================================================================= *)

(** Proposals beats ballot unconditionally. *)
Example ex_proposals_Gt_ballot :
    compare_weight (OW_proposals 1 [1]) (OW_ballot 99 []) = Gt.
Proof. reflexivity. Qed.

(** Proposals: higher period wins. *)
Example ex_proposals_period :
    compare_weight (OW_proposals 4 []) (OW_proposals 3 []) = Gt.
Proof. reflexivity. Qed.

(** Ballot: lower period loses. *)
Example ex_ballot_period :
    compare_weight (OW_ballot 2 []) (OW_ballot 3 []) = Lt.
Proof. reflexivity. Qed.

(** ================================================================= *)
(** § 4  Within-anonymous                                             *)
(** ================================================================= *)

(** double_consensus beats double_baking. *)
Example ex_dc_Gt_db :
    compare_weight (OW_double_consensus 1 0) (OW_double_baking 10 5 []) = Gt.
Proof. reflexivity. Qed.

(** double_baking beats dal_entrapment. *)
Example ex_db_Gt_dal :
    compare_weight (OW_double_baking 3 0 []) (OW_dal_entrapment 3 10) = Gt.
Proof. reflexivity. Qed.

(** dal_entrapment beats vdf_revelation. *)
Example ex_dal_Gt_vdf :
    compare_weight (OW_dal_entrapment 1 0) (OW_vdf_revelation []) = Gt.
Proof. reflexivity. Qed.

(** vdf_revelation beats seed_nonce. *)
Example ex_vdf_Gt_seed :
    compare_weight (OW_vdf_revelation [1]) (OW_seed_nonce 100) = Gt.
Proof. reflexivity. Qed.

(** seed_nonce beats activate_account. *)
Example ex_seed_Gt_activate :
    compare_weight (OW_seed_nonce 1) (OW_activate_account [99]) = Gt.
Proof. reflexivity. Qed.

(** activate_account beats drain_delegate. *)
Example ex_activate_Gt_drain :
    compare_weight (OW_activate_account [1]) (OW_drain_delegate [1]) = Gt.
Proof. reflexivity. Qed.

(** double_consensus same-kind: farther (level, round) wins. *)
Example ex_dc_round :
    compare_weight (OW_double_consensus 4 1) (OW_double_consensus 4 0) = Gt.
Proof. reflexivity. Qed.

(** seed_nonce same-kind: higher level wins. *)
Example ex_seed_level :
    compare_weight (OW_seed_nonce 5) (OW_seed_nonce 4) = Gt.
Proof. reflexivity. Qed.

(** ================================================================= *)
(** § 5  Within-manager                                               *)
(** ================================================================= *)

(** Higher fee/gas ratio wins: 3/1 > 2/1. *)
Example ex_manager_ratio :
    compare_weight (OW_manager 3 1 []) (OW_manager 2 1 []) = Gt.
Proof. reflexivity. Qed.

(** Same ratio (2/2 = 1/1), source tiebreak wins. *)
Example ex_manager_ratio_eq_src :
    compare_weight (OW_manager 2 2 [2]) (OW_manager 1 1 [1]) = Gt.
Proof. reflexivity. Qed.

(** gas = 0 treated as gas = 1: 5/0 = 5/1. *)
Example ex_manager_gas_zero :
    compare_weight (OW_manager 5 0 []) (OW_manager 5 1 []) = Eq.
Proof. reflexivity. Qed.

(** Higher ratio on the right → Lt. *)
Example ex_manager_ratio_Lt :
    compare_weight (OW_manager 1 2 []) (OW_manager 1 1 []) = Lt.
Proof. reflexivity. Qed.

(** Identical manager operations → Eq. *)
Example ex_manager_eq :
    compare_weight (OW_manager 10 3 [0; 1]) (OW_manager 10 3 [0; 1]) = Eq.
Proof. reflexivity. Qed.
