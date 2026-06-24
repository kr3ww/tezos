(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(* Testing
   -------
   Component:    lib_zodal_node — attestable dimensions
   Invocation:   dune exec src/lib_zodal_node/test/main.exe
   Subject:      [Attestable.attestable_dimensions] reports a dimension as
                 attestable iff the store holds all of its lines (the step-8
                 presence stub), and the two dimensions are independent. *)

module Cryptobox = Tezos_crypto_zodal.Cryptobox
module Attestable_event = Tezos_zodal_node_services.Types.Attestable_event

let params = Cryptobox.Internal_for_tests.parameters ()

let t =
  match Cryptobox.make params with Ok t -> t | Error (`Fail _) -> assert false

let number_of_rows = Cryptobox.number_of_rows t

let number_of_columns = Cryptobox.number_of_columns t

(* A real encoder handle, so the lines we store are genuine rows/columns of a
   ZODA square. *)
let encoding =
  let state = Random.State.make [|1|] in
  let slot = Cryptobox.Internal_for_tests.generate_slot t ~state in
  match Cryptobox.encode t slot with
  | Ok (encoding, _pc, _pv) -> encoding
  | Error _ -> assert false

let extract ~kind ~index =
  match Cryptobox.extract_line encoding ~kind ~index with
  | Ok line -> line
  | Error (`Index_out_of_range s) -> Alcotest.failf "extract_line: %s" s

let slot_id : Store.slot_id = {published_level = 7l; slot_index = 1}

(* Run an [Lwt + result] body against a fresh temporary store directory, then
   clean it up. *)
let with_temp_store f =
  let root_dir = Filename.temp_file "zodal_attestable" "" in
  Sys.remove root_dir ;
  Fun.protect
    ~finally:(fun () ->
      try Lwt_main.run (Lwt_utils_unix.remove_dir root_dir) with _ -> ())
    (fun () -> Lwt_main.run (f root_dir))

let ok = function
  | Ok x -> x
  | Error err -> Alcotest.failf "%a" Error_monad.pp_print_trace err

(* Save the lines [0 .. count - 1] of [kind] of the slot into [store]. *)
let rec save_lines store ~kind ~count =
  let open Lwt_result_syntax in
  if count <= 0 then return_unit
  else
    let* () = Store.save store slot_id (extract ~kind ~index:(count - 1)) in
    save_lines store ~kind ~count:(count - 1)

let check_dimensions msg store ~expected_row ~expected_col =
  let open Lwt_result_syntax in
  let* dimensions = Attestable.attestable_dimensions store t slot_id in
  let Attestable_event.{row; col} = dimensions in
  Alcotest.(check bool) (msg ^ " — row") expected_row row ;
  Alcotest.(check bool) (msg ^ " — col") expected_col col ;
  return_unit

(* An empty store can vouch for neither dimension. *)
let test_empty () =
  with_temp_store (fun root_dir ->
      let open Lwt_result_syntax in
      let* store = Store.init ~root_dir in
      check_dimensions
        "empty store"
        store
        ~expected_row:false
        ~expected_col:false)
  |> ok

(* All rows but no column ⇒ the dimensions are independent: row clears, column
   does not. *)
let test_all_rows_only () =
  with_temp_store (fun root_dir ->
      let open Lwt_result_syntax in
      let* store = Store.init ~root_dir in
      let* () = save_lines store ~kind:Cryptobox.Row ~count:number_of_rows in
      check_dimensions
        "all rows, no columns"
        store
        ~expected_row:true
        ~expected_col:false)
  |> ok

let test_all_columns_only () =
  with_temp_store (fun root_dir ->
      let open Lwt_result_syntax in
      let* store = Store.init ~root_dir in
      let* () = save_lines store ~kind:Cryptobox.Col ~count:number_of_columns in
      check_dimensions
        "all columns, no rows"
        store
        ~expected_row:false
        ~expected_col:true)
  |> ok

(* The whole square ⇒ both dimensions clear: the happy-path {row; col} = {true;
   true} the e2e checks. *)
let test_all_lines () =
  with_temp_store (fun root_dir ->
      let open Lwt_result_syntax in
      let* store = Store.init ~root_dir in
      let* () = save_lines store ~kind:Cryptobox.Row ~count:number_of_rows in
      let* () = save_lines store ~kind:Cryptobox.Col ~count:number_of_columns in
      check_dimensions
        "all rows and columns"
        store
        ~expected_row:true
        ~expected_col:true)
  |> ok

(* One row short ⇒ the row dimension does not clear: presence requires the
   {e full} set of a dimension's lines. *)
let test_one_row_missing () =
  with_temp_store (fun root_dir ->
      let open Lwt_result_syntax in
      let* store = Store.init ~root_dir in
      let* () =
        save_lines store ~kind:Cryptobox.Row ~count:(number_of_rows - 1)
      in
      check_dimensions
        "one row short"
        store
        ~expected_row:false
        ~expected_col:false)
  |> ok

let () =
  Alcotest.run
    ~__FILE__
    "ZODA DAL node attestable dimensions"
    [
      ( "attestable_dimensions",
        [
          Alcotest.test_case "empty store" `Quick test_empty;
          Alcotest.test_case "all rows only" `Quick test_all_rows_only;
          Alcotest.test_case "all columns only" `Quick test_all_columns_only;
          Alcotest.test_case "all lines" `Quick test_all_lines;
          Alcotest.test_case "one row missing" `Quick test_one_row_missing;
        ] );
    ]
