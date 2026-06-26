(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** State and helpers for the sandbox mode of the smart rollup node.

    In sandbox mode, the node does not follow a Layer 1 chain. Instead, inbox
    messages are injected through an RPC into an in-memory buffer, and Layer 1
    blocks are forged on demand (also through an RPC), each block consuming the
    currently buffered messages. This module holds the in-memory state shared
    between the RPC handlers and the daemon, and the helpers needed to fabricate
    the data normally read from Layer 1. *)

(** Parameters of a sandbox node, fixed at startup. *)
type params = {
  block_time : int64;
      (** Number of seconds added to the timestamp of each forged block. *)
  genesis_timestamp : Time.Protocol.t;
      (** Timestamp of the genesis (first) forged block. *)
  constants : Rollup_constants.protocol_constants;
      (** Protocol constants used throughout the run (no Layer 1 to read them
          from). *)
}

(** In-memory sandbox state. *)
type t

(** Default protocol constants for a sandbox run. DAL is disabled. *)
val default_constants : Rollup_constants.protocol_constants

(** [create ~data_dir params] creates a sandbox state with an empty message
    buffer. If a sandbox state file is present in [data_dir] (i.e. the node is
    resuming an existing sandbox data directory), the persisted timestamp of the
    last forged block is loaded. *)
val create : data_dir:string -> params -> t tzresult Lwt.t

(** [params t] returns the parameters [t] was created with. *)
val params : t -> params

(** [last_timestamp t] is the timestamp of the last block forged (or
    bootstrapped) so far, persisted across restarts. [None] before the genesis
    block has been produced. *)
val last_timestamp : t -> Time.Protocol.t option

(** [set_last_timestamp t timestamp] records [timestamp] as the last forged
    block's timestamp, both in memory and on disk (so it survives a restart). *)
val set_last_timestamp : t -> Time.Protocol.t -> unit tzresult Lwt.t

(** [add_messages t messages] appends the serialized external [messages] to the
    pending buffer (consumed by the next forged block). *)
val add_messages : t -> string list -> unit

(** [take_messages t] atomically drains and returns the pending messages, in
    insertion order. *)
val take_messages : t -> string list

(** [pending_count t] returns the number of messages currently buffered. *)
val pending_count : t -> int

(** [with_forge_lock t f] runs [f] with the forge mutex held, ensuring blocks
    are forged one at a time. *)
val with_forge_lock : t -> (unit -> 'a Lwt.t) -> 'a Lwt.t

(** [make_shell ~level ~proto_level ~predecessor ~timestamp] builds the shell
    header shared by all synthetic sandbox blocks. It is the single source of
    truth for the constant shell fields (notably [validation_passes]), so header
    construction and any later predecessor reconstruction stay in lockstep. *)
val make_shell :
  level:int32 ->
  proto_level:int ->
  predecessor:Block_hash.t ->
  timestamp:Time.Protocol.t ->
  Block_header.shell_header

(** [synthetic_header ~predecessor ~timestamp ~proto_level] builds the synthetic
    Layer 1 header of the block following [predecessor], with a deterministic
    (content-derived) block hash. *)
val synthetic_header :
  predecessor:Layer1.header ->
  timestamp:Time.Protocol.t ->
  proto_level:int ->
  Layer1.header

(** [genesis_header ~timestamp ~proto_level] builds the synthetic header of the
    sandbox genesis block (level 0, self/zero predecessor). *)
val genesis_header :
  timestamp:Time.Protocol.t -> proto_level:int -> Layer1.header
