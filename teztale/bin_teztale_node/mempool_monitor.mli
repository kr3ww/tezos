(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Per-protocol in-memory mempool monitor: decodes raw P2P operations into a
    protocol's typed operation and serves them on that protocol's
    [monitor_operations] stream with local arrival timing.  See the
    implementation for the rationale on why this feed carries no fabricated
    data. *)

module type PROTO = sig
  (** The protocol this monitor decodes operations for. *)
  val protocol_hash : Protocol_hash.t

  (** The protocol's block services, instantiated as in its client library
      ([Protocol_client_context.Alpha_block_services]).  Provides both the
      operation encoding used to decode raw P2P operations and the
      [monitor_operations] service value the archiver subscribes to. *)
  module Block_services : Tezos_shell_services.Block_services.S
end

type instance = {
  protocol_hash : Protocol_hash.t;
      (** Protocol this instance decodes and serves. *)
  add_raw : Operation.t -> unit;
      (** [add_raw op] decodes the raw P2P operation [op] with this protocol
          and, on success, records it and notifies stream subscribers.
          Operations that do not decode (e.g. for another protocol) are
          ignored. *)
  flush : unit -> unit;
      (** [flush ()] discards the current operation view and ends every open
          [monitor_operations] stream.  Call this on each new head, mirroring a
          node flushing its mempool: the archiver accumulates a stream until it
          ends, then dumps the level's operations and re-subscribes. *)
  register : unit Tezos_rpc.Directory.t -> unit Tezos_rpc.Directory.t;
      (** [register dir] adds [GET /chains/<chain>/mempool/monitor_operations]
          to [dir], served from this protocol's in-memory view. *)
}

module Make (_ : PROTO) : sig
  val instance : instance
end
