(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Functori <contact@functori.com>              *)
(*                                                                           *)
(*****************************************************************************)

(** Mock Layer 1 chain for the sandbox mode of the rollup node.

    The mock chain is linear, baked on demand, and persisted in its own
    SQLite database ([mock_l1.sqlite]) in the data directory: chain-defining
    parameters (rollup, kind, boot sector, protocol, constants), the shell
    header of every block, the operations included in blocks with their
    receipts, and a mempool of operations waiting for the next block. The rest
    of the node sees it through {!Mock_l1_rpc} (Layer 1 RPCs served over HTTP)
    and {!Mock_l1_plugin} (protocol plugin wrapper). *)

(** {2 Operations} *)

(** An inbox message to include in a block. *)
type message =
  | External of string
      (** A raw external message payload, serialized by the protocol plugin
          when the inbox is built. *)
  | Serialized of string
      (** An already serialized inbox message, included as is. *)

val message_encoding : message Data_encoding.t

(** What an operation does: either one of the operations the rollup node
    injects on Layer 1, or, for the sandbox only, inbox messages given in their
    serialized form. *)
type content = L1 of L1_operation.t | Serialized_messages of string list

(** The name of the kind of a content, as stored in the [kind] columns. *)
val kind_of_content : content -> string

(** An operation of the mock chain. [branch] is the head at injection time and
    [seq] a sequence number never reused by the chain, so that two injections
    of the same content are distinct operations. *)
type operation = {branch : Block_hash.t; seq : int64; content : content}

val operation_encoding : operation Data_encoding.t

(** The hash of the wire bytes (binary encoding) of an operation. *)
val hash_operation : operation -> Operation_hash.t

(** Result of applying an operation in a block. Encoded as an object with a
    [status] field, so that receipts can gain fields later. *)
type receipt = Applied | Failed of string

val receipt_encoding : receipt Data_encoding.t

(** An operation waiting in the mempool. *)
type pending_operation = {hash : Operation_hash.t; operation : operation}

val pending_operation_encoding : pending_operation Data_encoding.t

(** An operation included in a block. *)
type included_operation = {
  hash : Operation_hash.t;
  operation : operation;
  receipt : receipt;
}

val included_operation_encoding : included_operation Data_encoding.t

(** {2 Chain} *)

(** Chain-defining parameters, fixed when the chain is created. *)
type params = {
  rollup_address : Address.t;
  kind : Kind.t;
  boot_sector : string;  (** Parsed boot sector of the rollup. *)
  protocol : Protocol_hash.t;
  proto_level : int;
  origination_level : int32;  (** Level of the (virtual) origination. *)
  genesis_commitment : Commitment.t;
  constants : Rollup_constants.protocol_constants;
  chain_id : Chain_id.t;
}

(** Parameters needed to create a chain in an empty data directory. *)
type genesis_params = {
  address : Address.t;
  pvm_kind : Kind.t;
  boot_sector_file : string;  (** Only used in error messages. *)
  boot_sector_content : string;
      (** Content of the boot sector file, parsed with the PVM plugin. *)
  proto : Protocol_hash.t;
  proto_constants : Rollup_constants.protocol_constants;
  genesis_timestamp : Time.Protocol.t;
}

(** A block of the mock chain; see {!operations} for its content. *)
type block = {hash : Block_hash.t; header : Block_header.shell_header}

(** Result of baking a block. *)
type baked = {level : int32; block_hash : Block_hash.t; num_messages : int}

val baked_encoding : baked Data_encoding.t

type t

(** Protocol constants used when none are given: no DAL, commitment period
    20, challenge window 40. *)
val default_constants : Rollup_constants.protocol_constants

(** Level at which the rollup is originated on a freshly created chain. *)
val origination_level : int32

(** Timestamp of the genesis block when none is given. Fixed, so that a chain
    created twice with the same parameters has the same block hashes. *)
val default_genesis_timestamp : Time.Protocol.t

(** [read_params ~data_dir] returns the parameters of the mock chain stored in
    [data_dir], or [None] if there is none yet. *)
val read_params : data_dir:string -> params option tzresult Lwt.t

(** [init ~data_dir ~block_time ?genesis ()] opens the mock chain stored in
    [data_dir], creating it from [genesis] when there is none (an error is
    returned if the data directory is empty and [genesis] is absent). When the
    chain already exists, [genesis] is ignored with a warning. [block_time] is
    the number of seconds between the timestamps of consecutive blocks. *)
val init :
  data_dir:string ->
  block_time:int64 ->
  ?genesis:genesis_params ->
  unit ->
  t tzresult Lwt.t

(** Stops the auto-bake loop, if any, and closes the database. *)
val close : t -> unit Lwt.t

val params : t -> params

(** Current head of the chain. *)
val head : t -> block

val genesis_info : t -> Node_context.genesis_info

(** Last cemented commitment: the genesis commitment, until the follow-up
    that routes the injector through the mock. *)
val lcc : t -> Node_context.lcc

val find_block_by_hash : t -> Block_hash.t -> block option tzresult Lwt.t

val find_block_by_level : t -> int32 -> block option tzresult Lwt.t

(** Like {!find_block_by_hash} but errors when the block is unknown. *)
val block_by_hash : t -> Block_hash.t -> block tzresult Lwt.t

(** Like {!find_block_by_level} but errors when the level is unknown. *)
val block_by_level : t -> int32 -> block tzresult Lwt.t

(** [hashes_from_level t ~level ~length] returns the hashes of the blocks at
    levels [level], [level - 1], ..., at most [length] of them. *)
val hashes_from_level :
  t -> level:int32 -> length:int -> Block_hash.t list tzresult Lwt.t

(** The operations included in a block, in order. Errors when the block is
    unknown. *)
val operations : t -> Block_hash.t -> included_operation list tzresult Lwt.t

(** The level of the block including an operation, and the operation. *)
val find_operation :
  t -> Operation_hash.t -> (int32 * included_operation) option tzresult Lwt.t

(** The operations waiting for the next block, in injection order. *)
val mempool : t -> pending_operation list tzresult Lwt.t

(** A stream of heads starting with the current one, followed by every block
    baked afterwards, with its stopper. *)
val heads_stream :
  t -> (Block_hash.t * Block_header.t) Lwt_stream.t * Lwt_watcher.stopper

(** [inject_messages t messages] adds [messages] to the mempool, as one
    operation per run of messages of the same kind, and returns the hashes of
    the operations added and the number of messages now pending. Messages the
    protocol would refuse are rejected here rather than at baking time: an
    [External] payload is checked with the protocol's own serialization, a
    [Serialized] one only against the protocol's size limit. *)
val inject_messages :
  t -> message list -> (Operation_hash.t list * int) tzresult Lwt.t

(** [bake ?timestamp t] bakes the next block with the whole mempool. Its
    timestamp is the predecessor's plus the block time, unless [timestamp] is
    given, in which case it must be later than the predecessor's. *)
val bake : ?timestamp:Time.Protocol.t -> t -> baked tzresult Lwt.t

(** Bake a block every block time until {!close}. Errors are logged, with a
    growing delay when they repeat. *)
val start_auto_bake : t -> unit
