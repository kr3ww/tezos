(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Comparison functions for the operation-weight model.
    Each function is a direct transcription of the corresponding helper
    in [operation_repr.ml]. *)

From Stdlib Require Import ZArith List.
Require Import OpCmpTypes.
Import ListNotations.
Open Scope Z_scope.

(* ── 1. Lexicographic helpers ────────────────────────────────────────────── *)

(** Use [c] as the primary comparison; fall through to [f ()] when [c = Eq]. *)
Definition cmp_lexico (c : comparison) (f : unit -> comparison) : comparison :=
  match c with Eq => f tt | _ => c end.

(** Lexicographic comparison of integer lists (models byte-sequence comparison). *)
Fixpoint cmp_list_Z (l1 l2 : list Z) : comparison :=
  match l1, l2 with
  | [], []         => Eq
  | [], _          => Lt
  | _, []          => Gt
  | h1::t1, h2::t2 => cmp_lexico (Z.compare h1 h2) (fun _ => cmp_list_Z t1 t2)
  end.

(* ── 2. Pass comparison ──────────────────────────────────────────────────── *)

(** Compare passes by numeric rank. *)
Definition compare_pass (p1 p2 : pass) : comparison :=
  Z.compare (pass_rank p1) (pass_rank p2).

(* ── 3. Round-infos comparison ───────────────────────────────────────────── *)

(** Lexicographic (level, round): higher level wins; equal level → higher round wins.
    Transcription of [compare_round_infos] in [operation_repr.ml]. *)
Definition compare_round_infos (r1 r2 : round_infos) : comparison :=
  cmp_lexico (Z.compare r1.(ri_level) r2.(ri_level))
             (fun _ => Z.compare r1.(ri_round) r2.(ri_round)).

(* ── 4. Consensus-pass comparison ───────────────────────────────────────── *)

(** Compare two consensus weights.
    Primary key: round_infos; secondary: tier (aggregate > attestation > preattestation);
    tertiary (same kind): detail fields.

    Transcription of [compare_consensus_weight] in [operation_repr.ml]. *)
Definition compare_consensus_weight (w1 w2 : weight) : comparison :=
  let cr := compare_round_infos (consensus_round w1) (consensus_round w2) in
  match cr with
  | Eq =>
      let ct := Z.compare (consensus_tier w1) (consensus_tier w2) in
      match ct with
      | Eq =>
          match (w1, w2) with
          | (W_attestation _ s1 d1, W_attestation _ s2 d2) =>
              (* slot: smaller slot is better → reverse; dal: more is better → normal *)
              cmp_lexico (Z.compare s2 s1) (fun _ => Z.compare d1 d2)
          | (W_preattestation _ s1, W_preattestation _ s2) =>
              Z.compare s2 s1
          | (W_aggregate _ c1, W_aggregate _ c2) =>
              cmp_list_Z c1 c2
          | _ => Eq  (* unreachable: same tier implies same constructor *)
          end
      | _ => ct
      end
  | _ => cr
  end.

(* ── 5. Voting-pass comparison ───────────────────────────────────────────── *)

(** Compare two voting weights.
    Proposals > Ballot; within same kind compare by (period, source).

    Transcription of [compare_vote_weight] in [operation_repr.ml]. *)
Definition compare_vote_weight (w1 w2 : weight) : comparison :=
  let vt := Z.compare (vote_tier w1) (vote_tier w2) in
  match vt with
  | Eq =>
      match (w1, w2) with
      | (W_proposals p1 s1, W_proposals p2 s2)
      | (W_ballot p1 s1, W_ballot p2 s2) =>
          cmp_lexico (Z.compare p1 p2) (fun _ => cmp_list_Z s1 s2)
      | _ => Eq
      end
  | _ => vt
  end.

(* ── 6. Anonymous-pass comparison ───────────────────────────────────────── *)

(** Compare two anonymous weights.
    Order by tier first; within same tier compare detail fields.

    Tier order (higher = preferred):
      double_consensus(6) > double_baking(5) > dal_entrapment(4)
      > vdf(3) > seed_nonce(2) > activate(1) > drain_delegate(0).

    Transcription of [compare_anonymous_weight] in [operation_repr.ml]. *)
Definition compare_anonymous_weight (w1 w2 : weight) : comparison :=
  let at_ := Z.compare (anon_tier w1) (anon_tier w2) in
  match at_ with
  | Eq =>
      match (w1, w2) with
      | (W_double_consensus ri1, W_double_consensus ri2) =>
          compare_round_infos ri1 ri2
      | (W_double_baking ri1 h1, W_double_baking ri2 h2) =>
          cmp_lexico (compare_round_infos ri1 ri2) (fun _ => cmp_list_Z h1 h2)
      | (W_dal_entrapment l1 d1, W_dal_entrapment l2 d2) =>
          cmp_lexico (Z.compare l1 l2) (fun _ => Z.compare d1 d2)
      | (W_vdf r1, W_vdf r2) =>
          cmp_list_Z r1 r2
      | (W_seed_nonce l1, W_seed_nonce l2) =>
          Z.compare l1 l2
      | (W_activate p1, W_activate p2) =>
          cmp_list_Z p1 p2
      | (W_drain_delegate p1, W_drain_delegate p2) =>
          cmp_list_Z p1 p2
      | _ => Eq  (* unreachable: same tier implies same constructor *)
      end
  | _ => at_
  end.

(* ── 7. Manager-pass comparison ─────────────────────────────────────────── *)

(** Compare two manager weights by fee/gas ratio (cross-multiplication),
    then by source as tie-breaker.

    Precondition (from protocol): [gas > 0] for both weights.

    Transcription of [compare_manager_weight] in [operation_repr.ml]. *)
Definition compare_manager_weight (w1 w2 : weight) : comparison :=
  match (w1, w2) with
  | (W_manager f1 g1 s1, W_manager f2 g2 s2) =>
      (* f1/g1  vs  f2/g2   <=>   f1*g2  vs  f2*g1   (when g1,g2 > 0) *)
      cmp_lexico (Z.compare (f1 * g2) (f2 * g1)) (fun _ => cmp_list_Z s1 s2)
  | _ => Eq
  end.

(* ── 8. Top-level operation-weight comparison ────────────────────────────── *)

(** Compare two [operation_weight] values.
    Different passes: compare by pass rank (Consensus is highest).
    Same pass: dispatch to the per-pass comparator.

    Transcription of [compare_operation_weight] in [operation_repr.ml]. *)
Definition compare_operation_weight (ow1 ow2 : operation_weight) : comparison :=
  match (ow1.(ow_pass), ow2.(ow_pass)) with
  | (Consensus, Consensus) => compare_consensus_weight ow1.(ow_weight) ow2.(ow_weight)
  | (Voting,    Voting)    => compare_vote_weight      ow1.(ow_weight) ow2.(ow_weight)
  | (Anonymous, Anonymous) => compare_anonymous_weight ow1.(ow_weight) ow2.(ow_weight)
  | (Manager,   Manager)   => compare_manager_weight   ow1.(ow_weight) ow2.(ow_weight)
  | (Noop,      Noop)      => Eq
  | (p1, p2)               => compare_pass p1 p2
  end.
