(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2025 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

module Shell_profilers = Shell_profilers
module RPC_profilers = RPC_profilers
module Baking_profilers = Baking_profilers
module Environment_profilers = Environment_profilers

(** Plug a profiler given its name and Profiler instance option. *)
val activate :
  string ->
  Profiler.profiler ->
  (name:string -> Profiler.instance option) ->
  unit

(** Creates a function to reset the block section *)
val create_reset_block_section :
  Profiler.profiler -> Block_hash.t * Profiler.metadata -> unit
