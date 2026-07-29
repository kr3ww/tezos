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
    ([pi] ranks indices by [blake2b (row_root ‖ col_root ‖ index)] — i.e. by the
    whole commitment, both roots). A bijection on
    [\[0, number_of_topics)] by construction, redrawn per slot. Out-of-range
    inputs map to themselves.

    At [lines_per_topic = 1] the topic index is the line index, so [pi] is the
    line permutation. Known debt: [pi = H(commitment)] is grindable by the
    producer (design.md §4). *)
val topic_permutation :
  Zodal_slot_repr.Commitment.t -> number_of_topics:int -> int -> int

(** {2 Option B — stateful minimal-churn rebalance}

    An alternative to {!assign_topics}: every topic is owned by *exactly* [k]
    distinct delegates (exact coverage — no holes for any [k]), each delegate
    owns a stake-proportional apportionment of the [k * number_of_topics]
    owner-slots (floor [1], cap [number_of_topics]), and the per-cycle assignment
    is derived from the previous cycle's with (near-)minimal churn. *)

(** Raised when the assignment cannot be computed for the given parameters and
    stake distribution. *)
type error += Dal_topic_rebalance_infeasible of {reason : string}

(** Encoding of a [(delegate, sorted topic indices) list] assignment (for the
    per-cycle storage). *)
val assignment_encoding :
  (Implicit_account_repr.t * int list) list Data_encoding.t

(** [target_sizes ~number_of_topics ~k ~total_stake_weight delegates] is the
    per-delegate owner-slot count [t_d]: a largest-remainder apportionment of the
    [k * number_of_topics] owner-slots by stake, with a floor of [1] and a cap of
    [number_of_topics]; the sizes sum to exactly [k * number_of_topics]. Returns
    [(delegate, size)] for every positive-stake delegate (input order).

    Fails with {!Dal_topic_rebalance_infeasible} when infeasible:
    [number_of_topics <= 0] or [k <= 0]; fewer positive-stake delegates than [k];
    or more than [k * number_of_topics] (the floor cannot be guaranteed). *)
val target_sizes :
  number_of_topics:int ->
  k:int ->
  total_stake_weight:int64 ->
  (Implicit_account_repr.t * int64) list ->
  (Implicit_account_repr.t * int) list tzresult

(** [rebalance_topics ~number_of_topics ~k ~prev delegates] computes the new
    per-cycle assignment from the previous one [prev] and the new stake
    distribution, moving a (near-)minimal number of [(index, delegate)] bindings:
    keep best-ranked previously-owned indices, greedily fill freed slots, then a
    successive-shortest-path min-cost repair.

    On success every index is owned by exactly [k] distinct delegates, each
    delegate owns its {!target_sizes} count, and the index lists are sorted,
    distinct and in [\[0, number_of_topics)]. The result is independent of the
    input [delegates] order (they are sorted canonically), so it is
    bit-identical across nodes. Pass [~prev:\[\]] to seed from scratch.

    Fails with {!Dal_topic_rebalance_infeasible} on the {!target_sizes}
    preconditions (a parameter/stake condition the caller may legitimately hit).
    An internal invariant violation — which cannot occur for inputs that pass
    those preconditions — yields a distinct, non-recoverable error instead. *)
val rebalance_topics :
  number_of_topics:int ->
  k:int ->
  prev:(Implicit_account_repr.t * int list) list ->
  (Implicit_account_repr.t * int64) list ->
  (Implicit_account_repr.t * int list) list tzresult
