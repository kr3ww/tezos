(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(*****************************************************************************)

open Octez_riscv_pvm

let test_advance_dummy_kernel () =
  let open Lwt_syntax in
  let state = Storage.empty () in
  let* kernel = Utils.read_riscv_dummy_kernel () in
  let* state = Backend.install_boot_sector state kernel in
  let state = Backend.Mutable_state.from_imm state in

  (* This relies on the kernel being able to step at least `sum(step_count)` steps
   * without requiring input *)
  let step_counts = [1L; 2L; 10L; 100L; 1000L] in
  Lwt_list.iter_s
    (fun max_steps ->
      let* steps = Backend.Mutable_state.compute_step_many ~max_steps state in
      assert (steps = max_steps) ;
      return_unit)
    step_counts

let test_jstz_proof_regression () =
  let hex_dump_bytes bytes = Hex.hexdump_s (Hex.of_bytes bytes) in

  let open Lwt_syntax in
  let state = Storage.empty () in
  let* kernel = Utils.read_riscv_jstz_kernel () in
  let* state = Backend.install_boot_sector state kernel in

  (* Print initial_proof_hash *)
  print_string ">>  Initial state hash computation on ocaml using library: \n" ;
  let _initial_hash_initial = Backend.state_hash state in

  match Backend.produce_proof None state with
  | Some proof ->
      let proof_bytes = Backend.serialise_proof proof in
      let expected_proof_string =
        Utils.read_riscv_jstz_proof_first_step () |> String.trim
      in
      let expected_proof_bytes =
        Hex.to_bytes_exn (`Hex expected_proof_string)
      in

      let _ =
        let open Result_syntax in
        print_string
          ">>  FROM DESEERIALISED PROOF\n\
          \ Initial state hash computation on ocaml using library: \n" ;
        let* _expected_proof_deser =
          Backend.deserialise_proof expected_proof_bytes
        in
        (* let _initial_proof_hash_expected = *)
        (* print_string ">> Proof start state from expected proof file: \n" ; *)
        (* Backend.proof_start_state expected_proof_deser *)
        (* in *)
        print_string "\n" ;
        return_unit
      in

      print_string @@ "Lengths "
      ^ Int.to_string (Bytes.length proof_bytes)
      ^ "  expected: "
      ^ Int.to_string (Bytes.length expected_proof_bytes)
      ^ "\n" ;

      print_string " >> Hashes From library produced state & proof:\n" ;

      let initial_proof_hash = Backend.proof_start_state proof in
      let final_proof_hash = Backend.proof_stop_state proof in

      print_string " >> Hashes from manually advancing state:\n" ;

      let initial_hash = Backend.state_hash state in
      let* state = Backend.compute_step state in
      let final_hash = Backend.state_hash state in

      assert (initial_hash = initial_proof_hash) ;
      assert (final_hash = final_proof_hash) ;

      assert (Bytes.length proof_bytes = Bytes.length expected_proof_bytes) ;

      (* Print the two byte arrays *)
      print_string @@ "Proof bytes: " ^ hex_dump_bytes proof_bytes ^ "\n" ;
      print_string @@ "Expected proof bytes: "
      ^ hex_dump_bytes expected_proof_bytes
      ^ "\n" ;

      assert (proof_bytes = expected_proof_bytes) ;

      return_unit
  | None -> Lwt.fail_with "Could not produce proof"
