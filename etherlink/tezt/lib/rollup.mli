(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2025 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Michelson type to use when originating the EVM rollup. *)
val evm_type : string

(** [next_rollup_node_level ~sc_rollup_node ~client] bakes 3 L1
    blocks using [client] and waits for [sc_rollup_node] to have
    processed the first one. Three bakes are required because the
    rollup node follows finalized heads by default: the first bake
    becomes finalized only after the two subsequent bakes. *)
val next_rollup_node_level :
  sc_rollup_node:Sc_rollup_node.t -> client:Client.t -> int Lwt.t
