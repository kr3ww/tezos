(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Functori <contact@functori.com>                        *)
(*                                                                           *)
(*****************************************************************************)

type t = (module Protocol_rpc_directory_sig.S)

(** Register a protocol RPC directory plugin for a specific protocol to be used
    by the rollup node. *)
val register : t -> unit

(** Return the protocol RPC directory plugin for a given protocol (or an error
    if not supported). *)
val get : Protocol_hash.t -> t tzresult
