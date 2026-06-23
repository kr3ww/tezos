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
