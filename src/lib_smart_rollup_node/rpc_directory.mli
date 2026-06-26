(*****************************************************************************)
(*                                                                           *)
(* Open Source License                                                       *)
(* Copyright (c) 2023 Functori, <contact@functori.com>                       *)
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

(** The RPC top level directory (without the block directory) for this rollup
    node. *)
val top_directory : Node_context.rw -> unit Tezos_rpc.Directory.t

(** The full RPC directory for the protocol agnostic rollup node. *)
val directory : Node_context.rw -> unit Tezos_rpc.Directory.t

(** [sandbox_directory ~inject ~forge] is the directory for the sandbox-only
    RPCs. [inject] buffers the given messages and returns the new number of
    pending messages; [forge] forges the next block from an optional explicit
    timestamp. *)
val sandbox_directory :
  inject:(Rollup_node_services.Sandbox.message list -> int tzresult Lwt.t) ->
  forge:
    (Time.Protocol.t option ->
    Rollup_node_services.Sandbox.forged_block tzresult Lwt.t) ->
  unit Tezos_rpc.Directory.t

(** Generate the OpenAPI description for the RPC API of the node. If [protocol]
    is not specified, the API will be generated for the newest protocol. *)
val generate_openapi :
  ?protocol:Protocol_hash.t ->
  #Client_context.full ->
  Ezjsonm.value tzresult Lwt.t

val build_block_subdirectory :
  Node_context.rw ->
  (unit * Rollup_node_services.Arg.block_id) Tezos_rpc.Directory.t

(** {2 Exported directories for protocol plugins} *)

module Make_block_directory (X : sig end) :
  Rpc_directory_helpers.SUBDIRECTORY
    with type prefix := unit * Rollup_node_services.Arg.block_id
     and type context := Node_context.rw
     and type subcontext := Node_context.ro * Block_hash.t

module Make_block_helpers_directory (X : sig end) :
  Rpc_directory_helpers.SUBDIRECTORY
    with type prefix := unit * Rollup_node_services.Arg.block_id
     and type context := Node_context.rw
     and type subcontext := Node_context.rw * Block_hash.t
