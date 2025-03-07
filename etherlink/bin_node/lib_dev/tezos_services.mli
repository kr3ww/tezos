(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(*****************************************************************************)

(* place holder type *)
type level = int32

type cycle = int32

(* Query types *)
type level_query = {offset : int32}

(* Param types *)

type block = Tezos_shell_services.Block_services.block

type chain = Tezos_shell_services.Chain_services.chain

(** Container for the implementations necessary to answer tezos RPC requests. *)
type tezos_services_implementation = {
  current_level :
    chain ->
    block ->
    level_query ->
    (level * int32 * cycle * int32 * bool) tzresult Lwt.t;
}

(* THIS IS THE ENTRYPOINT *)
val register_tezlink_services :
  tezos_services_implementation ->
  unit Tezos_rpc.Directory.t ->
  unit Tezos_rpc.Directory.t
