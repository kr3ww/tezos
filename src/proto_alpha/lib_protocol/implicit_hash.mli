(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2026 Nomadic Labs, <contact@nomadic-labs.com>               *)
(*                                                                           *)
(*****************************************************************************)

include module type of Tezos_protocol_environment_alpha.Implicit_hash

type t

module Index : Storage_description.INDEX with type t = t

val rpc_arg : t RPC_arg.arg

val in_memory_size : t -> Cache_memory_helpers.sint
