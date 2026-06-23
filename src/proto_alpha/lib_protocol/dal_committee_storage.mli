(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Context-level orchestration of the ZODA DAL committee assignment (step 9).
    See dal-pq-notes/step-9a-topic-assignment.md and step-9b-line-assignment.md. *)

(** [number_of_topics ctxt] is [number_of_rows / lines_per_topic] — the cryptobox
    square side [m] (derived from the cryptobox parameters) divided by the bucket
    size [B]. *)
val number_of_topics : Raw_context.t -> (Raw_context.t * int) tzresult

(** [topic_assignment ctxt ~level] returns, for the cycle of [level], each
    delegate's per-cycle virtual topic indices, computed by
    {!Dal_committee_repr.assign_topics} over the cycle's stake distribution. *)
val topic_assignment :
  Raw_context.t ->
  level:Level_repr.t ->
  (Raw_context.t * (Signature.Public_key_hash.t * int list) list) tzresult Lwt.t

(** [line_assignment ctxt ~level ~slot_index] returns, for the slot published at
    [(level, slot_index)], each delegate's physical line indices — the per-cycle
    topic set mapped through {!Dal_committee_repr.topic_permutation}. Empty if no
    slot is published there. *)
val line_assignment :
  Raw_context.t ->
  level:Level_repr.t ->
  slot_index:int ->
  (Raw_context.t * (Signature.Public_key_hash.t * int list) list) tzresult Lwt.t
