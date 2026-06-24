(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Pure core of the ZODA DAL committee assignment (step 9), over the
    topic-index space [\[0, number_of_topics)]. See
    dal-pq-notes/step-9a-topic-assignment.md and step-9b-line-assignment.md. *)

(** [assign_topics ~number_of_topics ~k ~total_stake_weight delegates] gives each
    delegate the [ceil (k * stake_weight / total_stake_weight * number_of_topics)]
    topic indices in [\[0, number_of_topics)] with the smallest
    [blake2b (pkh ‖ index)], in increasing order.

    - exact size, capped at [number_of_topics];
    - floor: any delegate with [stake_weight > 0] gets at least one topic;
    - stability: a delegate's set depends only on its [pkh] and size;
    - per-index mean coverage [>= k] (inflated by [< v / number_of_topics]). *)
val assign_topics :
  number_of_topics:int ->
  k:int ->
  total_stake_weight:int64 ->
  (Signature.Public_key_hash.t * int64) list ->
  (Signature.Public_key_hash.t * int list) list

(** [topics_count ~number_of_topics ~k ~total_stake_weight stake_weight] is the
    number of topic indices assigned to a delegate of the given [stake_weight]:
    [min (number_of_topics, ceil (k * stake_weight * number_of_topics /
    total_stake_weight))]. It is [>= 1] whenever [stake_weight > 0] and [0] for
    null stake. *)
val topics_count :
  number_of_topics:int -> k:int -> total_stake_weight:int64 -> int64 -> int

(** [topics_of_delegate ~number_of_topics ~count pkh] returns the [count] topic
    indices in [\[0, number_of_topics)] with the smallest [blake2b (pkh ‖ index)],
    in increasing order (the per-cycle assignment of step 9-a). *)
val topics_of_delegate :
  number_of_topics:int -> count:int -> Signature.Public_key_hash.t -> int list

(** [topic_permutation commitment ~number_of_topics] is the per-slot permutation
    [pi] of the topic-index space, as a function [topic index -> topic index]
    ([pi] ranks indices by [blake2b (commitment ‖ index)]). A bijection on
    [\[0, number_of_topics)] by construction, redrawn per slot. Out-of-range
    inputs map to themselves.

    At [lines_per_topic = 1] the topic index is the line index, so [pi] is the
    line permutation. Known debt: [pi = H(commitment)] is grindable by the
    producer (design.md §4). *)
val topic_permutation :
  Zodal_slot_repr.Commitment.t -> number_of_topics:int -> int -> int
