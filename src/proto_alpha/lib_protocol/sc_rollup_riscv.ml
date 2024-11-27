(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2023 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(*****************************************************************************)

type error += RISCV_proof_verification_failed

type error += RISCV_output_proof_verification_failed

type error += RISCV_proof_production_failed

type error += RISCV_output_proof_production_failed

let () =
  let open Data_encoding in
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
    (fun () -> RISCV_output_proof_verification_failed) ;
  let msg =
    "Proof production failed. The protocol should not and is not able to \
     produce proofs"
  in
  register_error_kind
    `Permanent
    ~id:"smart_rollup_riscv_proof_production_failed"
    ~title:msg
    ~pp:(fun fmt () -> Format.fprintf fmt "%s" msg)
    ~description:msg
    unit
    (function RISCV_proof_production_failed -> Some () | _ -> None)
    (fun () -> RISCV_proof_production_failed) ;
  let msg = "Output proof production failed" in
  register_error_kind
    `Permanent
    ~id:"smart_rollup_riscv_output_proof_production_failed"
    ~title:msg
    ~pp:(fun fmt () -> Format.fprintf fmt "%s" msg)
    ~description:msg
    unit
    (function RISCV_output_proof_production_failed -> Some () | _ -> None)
    (fun () -> RISCV_output_proof_production_failed)

module PS = Sc_rollup_PVM_sig

type state = Riscv.state

type proof = Riscv.proof

let make_empty_state = Riscv.empty_state

module type S = sig
  include PS.S

  val parse_boot_sector : string -> string option

  val pp_boot_sector : Format.formatter -> string -> unit
end

(* TODO: RV-319 Implement from protocol environment types to protocol types *)
let from_riscv_input_request : Riscv.input_request -> PS.input_request =
 fun _input_request -> assert false

let to_riscv_input : PS.input -> Riscv.input = fun _input -> assert false

let from_riscv_output : Riscv.output -> PS.output = fun _output -> assert false

let to_riscv_output : PS.output -> Riscv.output = fun _output -> assert false

module Protocol_implementation :
  S
    with type context = unit
     and type state = Riscv.state
     and type proof = Riscv.proof = struct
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
    conv Riscv.proof_to_bytes Riscv.bytes_to_proof bytes_encoding

  let proof_start_state state = Riscv.proof_start_state state

  let proof_stop_state state = Riscv.proof_stop_state state

  let state_hash state = Lwt.return @@ Riscv.state_hash state

  let initial_state ~empty = Lwt.return @@ Riscv.initial_state ~empty

  let install_boot_sector state boot_sector =
    Lwt.return @@ Riscv.install_boot_sector state boot_sector

  let is_input_state ~is_reveal_enabled:_ state =
    Lwt.return @@ from_riscv_input_request @@ Riscv.is_input_state state

  let set_input input state =
    Lwt.return @@ Riscv.set_input (to_riscv_input input) state

  let eval state = Lwt.return @@ Riscv.eval state

  let verify_proof ~is_reveal_enabled:_ input proof =
    let open Lwt_result_syntax in
    match Riscv.verify_proof (Option.map to_riscv_input input) proof with
    | None -> tzfail RISCV_proof_verification_failed
    | Some input_request -> return @@ from_riscv_input_request input_request

  let produce_proof _context ~is_reveal_enabled:_ _state _step =
    tzfail RISCV_proof_production_failed

  let output_proof_encoding =
    let open Data_encoding in
    let bytes_encoding = bytes Hex in
    conv Riscv.output_proof_to_bytes Riscv.bytes_to_output_proof bytes_encoding

  let output_of_output_proof output_proof =
    from_riscv_output @@ Riscv.output_of_output_proof output_proof

  let state_of_output_proof output_proof =
    Riscv.state_of_output_proof output_proof

  let verify_output_proof output_proof =
    let open Lwt_result_syntax in
    match Riscv.verify_output_proof output_proof with
    | None -> tzfail RISCV_output_proof_verification_failed
    | Some output -> return @@ from_riscv_output output

  let produce_output_proof (_context : context) state output =
    (* TODO: Just fail directly *)
    let open Lwt_result_syntax in
    match Riscv.produce_output_proof state (to_riscv_output output) with
    | None -> fail RISCV_output_proof_production_failed
    | Some output_proof -> return output_proof

  let check_dissection ~default_number_of_sections:_ ~start_chunk:_
      ~stop_chunk:_ _dissection =
    (* Seems to be something that only applies to wasm, riscv can just ignore it (?) *)
    Result_syntax.return_unit

  let get_current_level state =
    Lwt.return
    (* exception can not be thrown since the environment call
       `Riscv.get_current_level` actually returns u32 *)
    @@ Option.map Raw_level_repr.of_int32_exn
    @@ Riscv.get_current_level state

  let parse_boot_sector s = Some s

  let pp_boot_sector fmt s = Format.fprintf fmt "%s" s

  module Internal_for_tests = struct
    let insert_failure _state = assert false
  end
end
