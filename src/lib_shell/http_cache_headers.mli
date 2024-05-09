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
