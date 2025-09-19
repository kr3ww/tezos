(*****************************************************************************)
(*                                                                           *)
(* Open Source License                                                       *)
(* Copyright (c) 2021 Nomadic Labs <contact@nomadic-labs.com>                *)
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

(** The operation worker is responsible for listening to the node's mempool
    and collecting incoming operations in an accessible operation pool. Upon
    request, it can monitor the (pre)quorum status for a given payload and
    report its completion through the provided quorum stream.

    Only one payload quorum or prequorum can be monitored at a time; new
    monitoring requests override the previous one.
*)

open Protocol
open Alpha_context

type packed_consensus_operation =
  | Consensus_op : 'a Kind.consensus operation -> packed_consensus_operation

(** {1 Datatypes}*)

type t

type candidate = {
  hash : Block_hash.t;
  level_watched : Int32.t;
  round_watched : Round.t;
  payload_hash_watched : Block_payload_hash.t;
  branch_watched : Block_hash.t option;
}

val candidate_encoding : candidate Data_encoding.t

type attesting_power = int64

type level = Raw_level.t

type round = Round.t

type payload_hash = Block_payload_hash.t

type fast = TFast

type slow = TSlow

type 'speed fast_or_slow = Fast : fast fast_or_slow | Slow : slow fast_or_slow

type 'speed payload_cert = {
  payload_hash : payload_hash;
  round : round;
  fast_or_slow : 'speed fast_or_slow;
}

type any_payload_cert = Any : 'speed payload_cert -> any_payload_cert

type 'speed bottom_cert = {round : round; fast_or_slow : 'speed fast_or_slow}

type payload = TPayload

type bottom = TBottom

type ('speed, 'target) cert =
  | CertP : 'speed payload_cert -> ('speed, payload) cert
  | CertB : 'speed bottom_cert -> ('speed, bottom) cert

(* n-f-p Final(k,x) or n-p Vote(k,x) *)
type 'speed commit = {
  level : level;
  round : round;
  fast_or_slow : 'speed fast_or_slow;
  payload_hash : payload_hash;
}

type commit_or_cert =
  | Commit : 'speed commit -> commit_or_cert
  | Cert : ('speed, 'target) cert -> commit_or_cert

(** {1 Constructors}*)

(** [run ?monitor_node_operations cctxt] spawns an operation worker.

    @param monitor_node_operations monitor operations on the node (defaults:
   [true]).  Set [monitor_node_operations] to [false] to only consider
   externally provided (non-node) operations.  *)
val run :
  ?monitor_node_operations:bool -> #Protocol_client_context.full -> t Lwt.t

(** {1 Utilities} *)

val retrieve_pending_operations :
  #Protocol_client_context.full -> t -> unit tzresult Lwt.t

(** {1 Accessors}*)

val get_current_operations : t -> Operation_pool.pool

val get_wakeup_stream : t -> unit Lwt_stream.t

val get_commits_and_certs : t -> commit_or_cert list

(** {1 Observers} *)

val monitor_commits_and_certs :
  t ->
  level ->
  round ->
  get_slot_attesting_power:(Slot.t -> attesting_power option) ->
  consensus_committee_size:attesting_power ->
  consensus_committee_f:attesting_power ->
  consensus_committee_p:attesting_power ->
  unit Lwt.t

(** [cancel_monitoring state] removes current monitored payload.
    Does nothing if no payload is being monitored.
*)
val cancel_monitoring : t -> unit

(** [shutdown_worker state] closes the monitor_operations stream and
    removes current monitored payload.
*)
val shutdown_worker : t -> (unit, exn list) result Lwt.t
