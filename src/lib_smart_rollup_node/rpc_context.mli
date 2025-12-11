(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Functori <contact@functori.com>                        *)
(* Copyright (c) 2025 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(*****************************************************************************)

(** This module defines the RPC context for the smart rollup node. It is
    used by the RPC server to access the node's data. *)

(** The RPC context is a wrapper around the node context that provides access to
    the store and the context. The type parameter ['a] is a phantom type that
    specifies the access rights to the store and the context. Objects of this
    type also contain the reference to the current context state but always in
    read-only mode. This ensures that RPCs cannot modify the current state of
    the rollup node. *)
type 'a t
  constraint 'a = < store : 'store ; context : 'context >
  constraint 'store = [< `Read | `Write > `Read]
  constraint 'context = [< `Read | `Write > `Read]

(** A read-write RPC context. *)
type rw = < context : [`Read | `Write] ; store : [`Read | `Write] > t

(** A read-only RPC context. *)
type ro = < context : [`Read] ; store : [`Read] > t

(** [make node_ctxt context_state] creates a new RPC context from a node
    context and a reference to the current context state. *)
val make :
  'a Node_context.t ->
  (_, _ Node_context.context_state option) Reference.t ->
  'a t

(** [node_ctxt rpc_ctxt] returns the node context of the RPC context. *)
val node_ctxt : 'a t -> 'a Node_context.t

(** [readonly rpc_ctxt] returns a read-only version of the RPC context. *)
val readonly : _ t -> ro

(** [get_pvm_state rpc_ctxt block_hash] returns the read-only PVM state for the
    given block hash. *)
val get_pvm_state :
  _ t -> Block_hash.t -> Access_mode.ro Context.pvmstate tzresult Lwt.t
