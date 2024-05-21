(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2024 TriliTech <contact@trili.tech>                         *)
(*                                                                           *)
(*****************************************************************************)

(**  Expose helper functions used for Http cache header middleware. *)

(** [get_estimated_time_to_next_level chain_alias node] gets the estimated time 
    to the next level of the chain given by [chain_alias]. *)
val get_estimated_time_to_next_level :
  chain_alias:string -> Node.t -> Ptime.span option Lwt.t

(** [get_block_hash chain_alias block_alias node] gets the block hash for [block_alias]
    in the chain given by [chain_alias]. [block_alias] is the raw form of Block_services.block.
*)
val get_block_hash :
  chain_alias:string ->
  block_alias:string ->
  Node.t ->
  Block_hash.t option Lwt.t
