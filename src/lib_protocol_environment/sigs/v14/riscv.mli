(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2024 TriliTech <contact@trilitech.com>                      *)
(*                                                                           *)
(*****************************************************************************)

(* TODO: Use octez_riscv_pvm types & functions *)

type state

type proof

type output

type output_proof

type hash = Smart_rollup.State_hash.t

type input

type input_request

val state_hash : state -> hash

val empty_state : unit -> state

val proof_start_state : proof -> hash

val proof_stop_state : proof -> hash

val proof_to_bytes : proof -> bytes

val bytes_to_proof : bytes -> proof

val initial_state : empty:state -> state

val install_boot_sector : state -> string -> state

val is_input_state : state -> input_request

val set_input : input -> state -> state

val eval : state -> state

val verify_proof : input option -> proof -> input_request option

val output_of_output_proof : output_proof -> output

val state_of_output_proof : output_proof -> hash

val verify_output_proof : output_proof -> output option

val produce_output_proof : state -> output -> output_proof option

val output_proof_to_bytes : output_proof -> bytes

val bytes_to_output_proof : bytes -> output_proof

val get_current_level : state -> int32 option
