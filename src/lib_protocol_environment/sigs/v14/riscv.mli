(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2024 TriliTech <contact@trilitech.com>                      *)
(*                                                                           *)
(*****************************************************************************)

(* TODO: Use octez_riscv_pvm types & functions *)

type state = {
  payload : string;
  level : Int32.t Option.t;
  message_counter : Z.t;
  tick : Z.t;
}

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

val bytes_to_proof : bytes -> (proof, string) result

val install_boot_sector : state -> string -> state

val verify_proof : input option -> proof -> input_request option

val output_of_output_proof : output_proof -> output

val state_of_output_proof : output_proof -> hash

val verify_output_proof : output_proof -> output option

val output_proof_to_bytes : output_proof -> bytes

val bytes_to_output_proof : bytes -> (output_proof, string) result

val get_current_level : state -> int32 option
