(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Functori <contact@functori.com>                        *)
(* Copyright (c) 2025 Nomadic Labs, <contact@nomadic-labs.com>               *)
(*                                                                           *)
(*****************************************************************************)

type simple_kind =
  | Internal_process
      (** Run the PVM interpreter internally, in the same process as the rollup
          node. *)
  | External_process  (** Run the PVM interpreter in an external process. *)

(** Signature for interpreter processes, either internal or external. *)
module type IMPL = sig
  (** Close the interpreter process (no-op for the internal process). *)
  val close : unit -> unit Lwt.t

  (** Restart the interpreter process (no-op for the internal process). *)
  val restart : unit -> unit tzresult Lwt.t

  val kind : simple_kind

  (** Node context which this interpreter process instance uses. *)
  val node_ctxt :
    < context : Store_sigs.ro ; store : Store_sigs.rw > Node_context.t

  (** Runs the PVM interpreter process for a block. *)
  val process_block :
    (module Protocol_plugin_sig.PARTIAL) ->
    predecessor:Layer1.head ->
    Layer1.head ->
    Inbox.t * string list ->
    (Context.ro * Smart_rollup_context_hash.t * int * int64 * Z.t) tzresult
    Lwt.t

  (** Start a context GC. *)
  val context_gc : Smart_rollup_context_hash.t -> unit tzresult Lwt.t

  (** Stops any currently ongoing GC. It returns [true] if a GC was canceled. *)
  val cancel_context_gc : unit -> bool tzresult Lwt.t

  (** Returns true if a GC is finished (or idle) and false if a GC is running for
    the opened index. *)
  val is_finished_context_gc : unit -> bool tzresult Lwt.t

  val wait_context_gc_terminated : unit -> unit Lwt.t

  (** Split the context. *)
  val split_context : unit -> unit tzresult Lwt.t

  (** Produce an output proof for a given level and message index. *)
  val produce_serialized_output_proof :
    (module Pvm_plugin_sig.S) ->
    Smart_rollup_context_hash.t ->
    Context.pvmstate ->
    outbox_level:int32 ->
    message_index:int ->
    string tzresult Lwt.t

  (** Reconfigure the logging system (no-op for the internal process). *)
  val reconfigure_event_logging : Internal_event_config.t -> unit tzresult Lwt.t

  (** The interpreter process is in charge of playing refutation games.
      See the module {!Refutation_player} for the documentation.

      TODO: move the logic of refutation games in the main rollup node process
      (or in other external processes for efficiency) and just keep the proof
      production function in the interpreter process. *)
  module Refutation : sig
    val init_and_play :
      self:Signature.public_key_hash ->
      conflict:Game.conflict ->
      game:Game.t option ->
      level:int32 ->
      unit tzresult Lwt.t

    val play :
      Signature.public_key_hash -> Game.t -> level:int32 -> unit tzresult Lwt.t

    val shutdown : Signature.public_key_hash -> unit tzresult Lwt.t

    val current_games : unit -> Signature.public_key_hash list tzresult Lwt.t
  end
end

(** Type of interpreter processes *)
type t = (module IMPL)

(** Helper function to wrap a node context in an internal process. Used for
    tests. *)
val mk_internal : Node_context.rw -> t

(** Start an interpreter process. The first argument decides if it runs
    internally or in an external process. *)
val init :
  simple_kind ->
  #Client_context.full ->
  data_dir:string ->
  irmin_cache_size:int ->
  ?log_kernel_debug_file:string ->
  ?last_whitelist_update:Z.t * Int32.t ->
  Layer1.t ->
  Metadata.genesis_info ->
  lcc:Node_context.lcc ->
  lpc:Commitment.t option ->
  Kind.t ->
  Node_context.current_protocol ->
  Configuration.t ->
  t tzresult Lwt.t
