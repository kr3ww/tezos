(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(*****************************************************************************)

open Tezlink_imports

module type S = sig
  val current_level :
    [> `Main] ->
    [> `Head of 'a] ->
    offset:int32 ->
    Tezos_types.level tzresult Lwt.t

  val constants :
    [> `Main] -> [> `Head of 'a] -> Tezlink_constants.t tzresult Lwt.t

  val header :
    [> `Main] ->
    [> `Head of 'a] ->
    (Block_services.block_header, tztrace) result Lwt.t

  val monitor_heads :
    unit -> 'a -> 'b -> (Block_hash.t * Block_header.t) Tezos_rpc.Answer.t Lwt.t
end
