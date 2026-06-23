(*****************************************************************************)
(*                                                                           *)
(* Open Source License                                                       *)
(* Copyright (c) 2022 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(* Permission is hereby granted, free of charge, to any person obtaining a   *)
(* copy of this software and associated documentation files (the "Software"),*)
(* to deal in the Software without restriction, including without limitation *)
(* the rights to use, copy, modify, merge, publish, distribute, sublicense,  *)
(* and/or sell copies of the Software, and to permit persons to whom the     *)
(* Software is furnished to do so, subject to the following conditions:      *)
(*                                                                           *)
(* The above copyright notice and this permission notice shall be included   *)
(* in all copies or substantial portions of the Software.                    *)
(*                                                                           *)
(* THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR*)
(* IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,  *)
(* FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL   *)
(* THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER*)
(* LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING   *)
(* FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER       *)
(* DEALINGS IN THE SOFTWARE.                                                 *)
(*                                                                           *)
(*****************************************************************************)

open Protocol
open Environment
open Error_monad

(** [shards ctxt ~level] returns the DAL committee as a mapping from the public
    key hash of members of the committee to the list of shard indexes associated
    to that member. *)
val shards :
  Alpha_context.t ->
  level:Alpha_context.Level.t ->
  (Alpha_context.t * int list Implicit_account_repr.Map.t) tzresult Lwt.t

(** [assign_topics ~nb_topics ~k ~total_stake_weight delegates] is the pure core
    of the per-cycle ZODA line-topic assignment (step 9-a). Each delegate is
    given the [ceil (k * stake_weight / total_stake_weight * nb_topics)] virtual
    topic indices in [0, nb_topics) with the smallest [blake2b (pkh ‖ index)],
    returned in increasing order.

    Properties (see dal-pq-notes/step-9a-topic-assignment.md):
    - exact size [ceil (k * stake_fraction * nb_topics)], capped at [nb_topics];
    - floor: any delegate with [stake_weight > 0] gets at least one topic;
    - stability: a delegate's set depends only on its [pkh] and size, so another
      delegate's stake change never alters it;
    - per-index mean coverage is [>= k] (good for soundness), inflated above [k]
      only by the per-delegate ceiling (by [< v / nb_topics], vanishing when the
      number of delegates [v << nb_topics]); it is concentrated, not exact. *)
val assign_topics :
  nb_topics:int ->
  k:int ->
  total_stake_weight:int64 ->
  (Signature.Public_key_hash.t * int64) list ->
  (Signature.Public_key_hash.t * int list) list

(** [topic_assignment ctxt ~level] returns, for the cycle of [level], the
    per-delegate virtual line-topic assignment [(pkh, sorted topic indices)]
    computed by {!assign_topics} over the cycle's stake distribution. *)
val topic_assignment :
  Alpha_context.t ->
  level:Alpha_context.Level.t ->
  (Alpha_context.t * (Signature.Public_key_hash.t * int list) list) tzresult
  Lwt.t

(** [topic_permutation commitment ~nb_topics] is the per-slot permutation [pi]
    derived from the slot [commitment] ([pi] ranks topic indices by
    [blake2b (commitment || index)]).

    [pi] is a {b self-map of the topic-index space}: domain = codomain =
    [\[0, nb_topics)] (with [nb_topics = m/B] topics/buckets), a bijection by
    construction (the rank is the image). It is {b not} a map between a topics set
    and a differently-sized lines set.

    The full line assignment is the composition [epsilon (pi t)], where
    [epsilon : \[0, nb_topics) -> size-B subsets of \[0, m)] expands a bucket to
    its lines. With bucketing off ([B = 1], the default; design.md §4), [nb_topics
    = m], [epsilon] is the identity, and topic [t] carries line [pi t] — so [pi]
    {b is} the line permutation, and {!line_assignment} composes it with the
    implicit identity [epsilon]. Under bucketing ([B > 1]) [pi] permutes buckets
    and [epsilon] (not yet materialised) maps each to its [B] lines. [pi] is
    redrawn per slot, so the sampled set is unpredictable until the slot is
    committed (step 9-b). Out-of-range inputs map to themselves.

    Known debt: [pi = H(commitment)] is grindable by the producer, who chooses
    the commitment; closing this needs an L1 post-inclusion beacon (design.md
    section 4). *)
val topic_permutation :
  Alpha_context.Dal.Slot.Commitment.t -> nb_topics:int -> int -> int

(** [line_assignment ctxt ~level ~slot_index] returns, for the slot published at
    [(level, slot_index)], each delegate's physical line indices — the per-cycle
    topic set {!topic_assignment} mapped through the per-slot permutation
    {!topic_permutation} and then the bucket-expansion [epsilon]. With bucketing
    off ([B = 1], the default) [epsilon] is the identity, so the result is
    [{ pi(t) : t in T_A(pkh) }]. Returns the empty list if no slot is published
    at [(level, slot_index)]. *)
val line_assignment :
  Alpha_context.t ->
  level:Alpha_context.Level.t ->
  slot_index:int ->
  (Alpha_context.t * (Signature.Public_key_hash.t * int list) list) tzresult
  Lwt.t
