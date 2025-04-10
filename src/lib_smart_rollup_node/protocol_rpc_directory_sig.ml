(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Functori <contact@functori.com>                        *)
(*                                                                           *)
(*****************************************************************************)

(** Protocol specific RPC directory, used as a dynamic directory in the protocol
    agnostic rollup node. *)
module type S = sig
  val protocol : Protocol_hash.t

  (** The RPC directory, specific to blocks of the protocol, for this rollup
      node. *)
  val block_directory :
    Interpreter_process.t ->
    (unit * Rollup_node_services.Arg.block_id) Tezos_rpc.Directory.t
end
