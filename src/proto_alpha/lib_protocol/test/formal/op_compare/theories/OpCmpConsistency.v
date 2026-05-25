(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Concrete ground-term examples.

    All proofs are by [reflexivity] (kernel-level computation).
    These double as regression tests: any change to a comparison function
    that alters an ordering will break the corresponding example here. *)

From Stdlib Require Import ZArith List.
Require Import OpCmpTypes OpCmpFunction.
Import ListNotations.
Open Scope Z_scope.

(* Shorthand round_infos constructor *)
Definition ri (l r : Z) := {| ri_level := l ; ri_round := r |}.

(* ── Cross-pass: consensus > everything ─────────────────────────────────── *)

(** A consensus operation outranks a manager operation. *)
Example ex_consensus_gt_manager :
    compare_operation_weight
      {| ow_pass := Consensus; ow_weight := W_attestation (ri 5 0) 3 0 |}
      {| ow_pass := Manager;   ow_weight := W_manager 1000 1 [42] |}
    = Gt.
Proof. reflexivity. Qed.

(** A voting operation is below consensus but above anonymous. *)
Example ex_voting_between_consensus_and_anonymous :
    compare_operation_weight
      {| ow_pass := Voting;    ow_weight := W_proposals 7 [1;2;3] |}
      {| ow_pass := Anonymous; ow_weight := W_double_consensus (ri 5 2) |}
    = Gt.
Proof. reflexivity. Qed.

(* ── Within-consensus: tier ordering ────────────────────────────────────── *)

(** Attestation aggregate > attestation at the same round. *)
Example ex_aggregate_gt_attestation :
    compare_consensus_weight
      (W_aggregate (ri 10 1) [1; 2; 3])
      (W_attestation (ri 10 1) 0 5)
    = Gt.
Proof. reflexivity. Qed.

(** Attestation > preattestation at the same round. *)
Example ex_attestation_gt_preattestation :
    compare_consensus_weight
      (W_attestation (ri 10 1) 2 0)
      (W_preattestation (ri 10 1) 2)
    = Gt.
Proof. reflexivity. Qed.

(** Higher round wins within the same kind. *)
Example ex_higher_round_wins :
    compare_consensus_weight
      (W_attestation (ri 10 3) 1 0)
      (W_attestation (ri 10 1) 1 0)
    = Gt.
Proof. reflexivity. Qed.

(** Smaller slot wins (slot comparison is reversed). *)
Example ex_smaller_slot_wins :
    compare_consensus_weight
      (W_attestation (ri 10 1) 1 0)
      (W_attestation (ri 10 1) 5 0)
    = Gt.
Proof. reflexivity. Qed.

(** More DAL weight wins as tiebreaker. *)
Example ex_more_dal_wins :
    compare_consensus_weight
      (W_attestation (ri 10 1) 1 8)
      (W_attestation (ri 10 1) 1 3)
    = Gt.
Proof. reflexivity. Qed.

(* ── Within-anonymous: tier ordering ────────────────────────────────────── *)

(** Double consensus evidence > double baking evidence. *)
Example ex_double_consensus_gt_baking :
    compare_anonymous_weight
      (W_double_consensus (ri 5 2))
      (W_double_baking (ri 5 2) [0; 1; 2])
    = Gt.
Proof. reflexivity. Qed.

(** Dal entrapment > vdf revelation. *)
Example ex_dal_entrapment_gt_vdf :
    compare_anonymous_weight
      (W_dal_entrapment 10 5)
      (W_vdf [1; 2; 3])
    = Gt.
Proof. reflexivity. Qed.

(** Seed nonce > activate account. *)
Example ex_seed_nonce_gt_activate :
    compare_anonymous_weight
      (W_seed_nonce 42)
      (W_activate [1; 2; 3])
    = Gt.
Proof. reflexivity. Qed.

(* ── Within-manager: fee/gas ratio ordering ─────────────────────────────── *)

(** Higher fee/gas ratio wins: 10/1 > 5/1. *)
Example ex_higher_ratio_wins :
    compare_manager_weight
      (W_manager 10 1 [1])
      (W_manager 5  1 [1])
    = Gt.
Proof. reflexivity. Qed.

(** Same ratio (100/2 = 50/1), source decides. *)
Example ex_same_ratio_source_decides :
    compare_manager_weight
      (W_manager 100 2 [2])
      (W_manager 50  1 [1])
    = Gt.
Proof. reflexivity. Qed.

(* ── Reflexivity: equal weights compare as Eq ───────────────────────────── *)

Example ex_consensus_refl :
    compare_operation_weight
      {| ow_pass := Consensus; ow_weight := W_attestation (ri 3 0) 1 2 |}
      {| ow_pass := Consensus; ow_weight := W_attestation (ri 3 0) 1 2 |}
    = Eq.
Proof. reflexivity. Qed.

Example ex_manager_refl :
    compare_operation_weight
      {| ow_pass := Manager; ow_weight := W_manager 10 2 [5; 6] |}
      {| ow_pass := Manager; ow_weight := W_manager 10 2 [5; 6] |}
    = Eq.
Proof. reflexivity. Qed.

(* ── Print Assumptions audit ────────────────────────────────────────────── *)
Print Assumptions ex_consensus_gt_manager.
Print Assumptions ex_aggregate_gt_attestation.
Print Assumptions ex_double_consensus_gt_baking.
Print Assumptions ex_higher_ratio_wins.
Print Assumptions ex_consensus_refl.
