(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2023 Nomadic Labs <contact@nomadic-labs.com>                *)
(* Copyright (c) 2024 TriliTech, <contact@trili.tech>                        *)
(*                                                                           *)
(*****************************************************************************)

type error += RISCV_proof_production_failed

type error += RISCV_proof_verification_failed

type error += RISCV_output_proof_verification_failed

let () =
  let open Data_encoding in
  let msg = "Proof production failed" in
  register_error_kind
    `Permanent
    ~id:"smart_rollup_riscv_proof_production_failed"
    ~title:msg
    ~pp:(fun fmt () -> Format.fprintf fmt "%s" msg)
    ~description:msg
    unit
    (function RISCV_proof_production_failed -> Some () | _ -> None)
    (fun () -> RISCV_proof_production_failed) ;
  let msg = "Proof verification failed" in
  register_error_kind
    `Permanent
    ~id:"smart_rollup_riscv_proof_verification_failed"
    ~title:msg
    ~pp:(fun fmt () -> Format.fprintf fmt "%s" msg)
    ~description:msg
    unit
    (function RISCV_proof_verification_failed -> Some () | _ -> None)
    (fun () -> RISCV_proof_verification_failed) ;
  let msg = "Output proof verification failed" in
  register_error_kind
    `Permanent
    ~id:"smart_rollup_riscv_output_proof_verification_failed"
    ~title:msg
    ~pp:(fun fmt () -> Format.fprintf fmt "%s" msg)
    ~description:msg
    unit
    (function RISCV_output_proof_verification_failed -> Some () | _ -> None)
    (fun () -> RISCV_output_proof_verification_failed)

module PS = Sc_rollup_PVM_sig

type state = Riscv.state

type proof = Riscv.proof

let make_empty_state = Riscv.empty_state

(* TODO: Implement conversion functions after RV-319 will introduce the protocol environment
   modules & types for RISCV *)
let from_riscv_input_request : Riscv.input_request -> PS.input_request =
 fun _input_request -> assert false

let to_riscv_input : PS.input -> Riscv.input = fun _input -> assert false

let from_riscv_output : Riscv.output -> PS.output = fun _output -> assert false

module Protocol_implementation :
  Sc_rollup_PVM_sig.PROTO_VERIFICATION
    with type context = unit
     and type state = Riscv.state
     and type proof = Riscv.proof = struct
  let parse_boot_sector s = Some s

  let pp _state =
    Lwt.return @@ fun fmt () -> Format.pp_print_string fmt "<Riscv-state>"

  type output_proof = Riscv.output_proof

  type state = Riscv.state

  type context = unit

  type hash = Smart_rollup.State_hash.t

  type proof = Riscv.proof

  let proof_encoding : proof Data_encoding.t =
    let open Data_encoding in
    let bytes_encoding = bytes Hex in
    conv_with_guard Riscv.proof_to_bytes Riscv.bytes_to_proof bytes_encoding

  let proof_start_state state = Riscv.proof_start_state state

  let proof_stop_state state = Riscv.proof_stop_state state

  let state_hash state = Lwt.return @@ Riscv.state_hash state

  let initial_state ~empty = Lwt.return empty

  let install_boot_sector state boot_sector =
    Lwt.return @@ Riscv.install_boot_sector state boot_sector

  let verify_proof ~is_reveal_enabled:_ input proof =
    let open Lwt_result_syntax in
    match Riscv.verify_proof (Option.map to_riscv_input input) proof with
    | None -> tzfail RISCV_proof_verification_failed
    | Some input_request -> return @@ from_riscv_input_request input_request

  let output_proof_encoding =
    let open Data_encoding in
    let bytes_encoding = bytes Hex in
    conv_with_guard
      Riscv.output_proof_to_bytes
      Riscv.bytes_to_output_proof
      bytes_encoding

  let output_of_output_proof output_proof =
    from_riscv_output @@ Riscv.output_of_output_proof output_proof

  let state_of_output_proof output_proof =
    Riscv.state_of_output_proof output_proof

  let verify_output_proof output_proof =
    let open Lwt_result_syntax in
    match Riscv.verify_output_proof output_proof with
    | None -> tzfail RISCV_output_proof_verification_failed
    | Some output -> return @@ from_riscv_output output

  let check_dissection ~default_number_of_sections ~start_chunk ~stop_chunk
      dissection =
    let open Sc_rollup_dissection_chunk_repr in
    let dist = Sc_rollup_tick_repr.distance start_chunk.tick stop_chunk.tick in
    let section_maximum_size = Z.div dist (Z.of_int 2) in
    Sc_rollup_dissection_chunk_repr.(
      default_check
        ~section_maximum_size
        ~check_sections_number:default_check_sections_number
        ~default_number_of_sections
        ~start_chunk
        ~stop_chunk
        dissection)

  let get_current_level state =
    Lwt.return
    (* exception can not be thrown since the environment call
       `Riscv.get_current_level` actually returns u32 *)
    @@ Option.map Raw_level_repr.of_int32_exn
    @@ Riscv.get_current_level state
end
