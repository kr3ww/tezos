(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2023 TriliTech <contact@trili.tech>                         *)
(*                                                                           *)
(*****************************************************************************)

(** [get_round_end_time ctx curr_header] gets the time at which the 
    current round ends which is the time at which the next round starts. 
    Useful to get an estimate of when the next block should arrive.
*)
val get_round_end_time :
  Tezos_protocol_environment.Context.t ->
  curr_header:Block_header.shell_header ->
  Time.System.t option Lwt.t
