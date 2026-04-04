(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Abstract types for the operation-comparison formal model.
    Transcription of the [pass], [weight], and [operation_weight] types
    from [operation_repr.ml]. *)

From Stdlib Require Import ZArith List.
Import ListNotations.
Open Scope Z_scope.

(* ── 1. Validation pass ──────────────────────────────────────────────────── *)

(** The five validation passes, in decreasing priority order. *)
Inductive pass :=
  | Consensus
  | Voting
  | Anonymous
  | Manager
  | Noop.

(** Numeric rank: higher rank means higher priority. *)
Definition pass_rank (p : pass) : Z :=
  match p with
  | Consensus => 4
  | Voting    => 3
  | Anonymous => 2
  | Manager   => 1
  | Noop      => 0
  end.

(* ── 2. Round-infos ──────────────────────────────────────────────────────── *)

(** A (level, round) pair.  Both fields are [Z]; by convention
    [ri_round = -1] when the protocol round fails to convert. *)
Record round_infos := { ri_level : Z ; ri_round : Z }.

(* ── 3. Flat weight inductive ────────────────────────────────────────────── *)

(** Abstract weight for one operation.  The protocol uses a GADT
    ['pass weight] tied to the pass type; we flatten it to a single
    inductive to keep the Rocq encoding simple.

    Type abstractions applied:
    - [Z]        for any integer field (levels, rounds, slots, dal_weight)
    - [list Z]   for byte-sequence fields (public-key hashes, block hashes,
                 vdf result bytes — all compared byte-by-byte lexicographically)

    Important modelling note for [W_manager]: [fee] and [gas] are the
    accumulated fee (in mutez) and gas limit of the batch.  The model
    compares fee/gas ratios via cross-multiplication.  By protocol
    convention [gas = 0] is treated as [gas = 1] at weight-construction
    time, so all well-formed [W_manager] weights satisfy [gas > 0].

    Important modelling note for [W_vdf]: [result_bytes] models only
    the result component of [vdf_solution]; [compare_vdf_solution]
    ignores the proof component (see [seed_repr.ml]). *)
Inductive weight :=
  (* Consensus pass *)
  | W_attestation      (ri : round_infos) (slot : Z) (dal : Z)
  | W_preattestation   (ri : round_infos) (slot : Z)
  | W_aggregate        (ri : round_infos) (committee : list Z)
  (* Voting pass *)
  | W_proposals        (period : Z) (source : list Z)
  | W_ballot           (period : Z) (source : list Z)
  (* Anonymous pass — listed in decreasing priority tier *)
  | W_double_consensus (ri : round_infos)
  | W_double_baking    (ri : round_infos) (bh_hash : list Z)
  | W_dal_entrapment   (level : Z) (dal_weight : Z)
  | W_vdf              (result_bytes : list Z)
  | W_seed_nonce       (level : Z)
  | W_activate         (pkh : list Z)
  | W_drain_delegate   (pkh : list Z)
  (* Manager pass *)
  | W_manager          (fee : Z) (gas : Z) (source : list Z)
  (* Noop pass *)
  | W_noop.

(* ── 4. Operation weight ─────────────────────────────────────────────────── *)

(** Bundles a pass with its weight. *)
Record operation_weight := { ow_pass : pass ; ow_weight : weight }.

(* ── 5. Membership predicates ────────────────────────────────────────────── *)

Definition is_consensus_weight (w : weight) : Prop :=
  match w with
  | W_attestation _ _ _ | W_preattestation _ _ | W_aggregate _ _ => True
  | _ => False
  end.

Definition is_voting_weight (w : weight) : Prop :=
  match w with W_proposals _ _ | W_ballot _ _ => True | _ => False end.

Definition is_anonymous_weight (w : weight) : Prop :=
  match w with
  | W_double_consensus _ | W_double_baking _ _ | W_dal_entrapment _ _
  | W_vdf _ | W_seed_nonce _ | W_activate _ | W_drain_delegate _ => True
  | _ => False
  end.

Definition is_manager_weight (w : weight) : Prop :=
  match w with W_manager _ _ _ => True | _ => False end.

(* ── 6. Sub-pass tier functions ──────────────────────────────────────────── *)

(** Tier rank within the consensus pass (higher = preferred). *)
Definition consensus_tier (w : weight) : Z :=
  match w with
  | W_aggregate _ _      => 2
  | W_attestation _ _ _  => 1
  | W_preattestation _ _ => 0
  | _                    => -1
  end.

(** Tier rank within the anonymous pass (higher = preferred). *)
Definition anon_tier (w : weight) : Z :=
  match w with
  | W_double_consensus _ => 6
  | W_double_baking _ _  => 5
  | W_dal_entrapment _ _ => 4
  | W_vdf _              => 3
  | W_seed_nonce _       => 2
  | W_activate _         => 1
  | W_drain_delegate _   => 0
  | _                    => -1
  end.

(** Tier rank within the voting pass (higher = preferred). *)
Definition vote_tier (w : weight) : Z :=
  match w with
  | W_proposals _ _ => 1
  | W_ballot _ _    => 0
  | _               => -1
  end.

(** Extract round_infos from a consensus weight (used in cross-kind comparisons). *)
Definition consensus_round (w : weight) : round_infos :=
  match w with
  | W_attestation ri _ _ | W_preattestation ri _ | W_aggregate ri _ => ri
  | _ => {| ri_level := 0 ; ri_round := 0 |}
  end.
