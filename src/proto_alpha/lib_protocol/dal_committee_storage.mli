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
    delegate's per-cycle virtual topic indices — the assignment stored at the
    cycle boundary by the stateful min-churn rebalance
    ({!Dal_committee_repr.rebalance_topics}, run from
    {!Delegate_sampler.select_distribution_for_cycle}), read back here. Empty if
    none is stored. *)
val topic_assignment :
  Raw_context.t ->
  level:Level_repr.t ->
  (Raw_context.t * (Signature.Public_key_hash.t * int list) list) tzresult Lwt.t

(** [line_assignment ctxt ~level ~slot_index] returns, for the slot published at
    [(level, slot_index)], each delegate's physical line indices — the topic set
    mapped through {!Dal_committee_repr.topic_permutation}. [level] is the
    publication level; the topic set is the committee's assignment at the slot's
    committee level [published_level + attestation_lag - 1], so it agrees with the
    per-dimension attestation accounting across a cycle boundary. Empty if no slot
    is published there. *)
val line_assignment :
  Raw_context.t ->
  level:Level_repr.t ->
  slot_index:int ->
  (Raw_context.t * (Signature.Public_key_hash.t * int list) list) tzresult Lwt.t

(** [delegate_to_line_count ctxt ~level] maps each delegate of the cycle of
    [level] to the number of lines it is assigned {e per dimension}
    ([topics_count * lines_per_topic]). By the symmetric committee assignment
    this count is the same for the row and the column dimensions; it is the
    per-delegate weight used by the per-dimension attestation accountability
    (HLP step 10). Delegates with no assigned line are omitted. *)
val delegate_to_line_count :
  Raw_context.t ->
  level:Level_repr.t ->
  (Raw_context.t * int Implicit_account_repr.Map.t) tzresult Lwt.t
