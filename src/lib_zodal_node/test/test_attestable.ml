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

(* Save the lines at [indices] of [kind]. *)
let save_line_indices store ~kind indices =
  List.iter_es
    (fun index -> Store.save store slot_id (extract ~kind ~index))
    indices

let check_dimensions_for_lines msg store ~line_indices ~expected_row
    ~expected_col =
  let open Lwt_result_syntax in
  let* dimensions =
    Attestable.attestable_dimensions_for_lines store slot_id ~line_indices
  in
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

(* The verdict path used by a served attester (step 9-c): restricted to the
   delegate's assigned {e physical} line indices, not the full square. A few
   indices well inside the 64×64 test geometry. *)
let assigned = [1; 4; 9]

(* Holding exactly the assigned rows and columns clears both dimensions, even
   though the store holds far fewer than the full square. *)
let test_for_lines_assigned_held () =
  with_temp_store (fun root_dir ->
      let open Lwt_result_syntax in
      let* store = Store.init ~root_dir in
      let* () = save_line_indices store ~kind:Cryptobox.Row assigned in
      let* () = save_line_indices store ~kind:Cryptobox.Col assigned in
      check_dimensions_for_lines
        "assigned rows and columns held"
        store
        ~line_indices:assigned
        ~expected_row:true
        ~expected_col:true)
  |> ok

(* Missing a single assigned column ⇒ only the row dimension clears: the two
   dimensions are independent, and a dimension needs {e all} its assigned lines. *)
let test_for_lines_missing_one_col () =
  with_temp_store (fun root_dir ->
      let open Lwt_result_syntax in
      let* store = Store.init ~root_dir in
      let* () = save_line_indices store ~kind:Cryptobox.Row assigned in
      let* () = save_line_indices store ~kind:Cryptobox.Col [1; 4] in
      check_dimensions_for_lines
        "assigned column 9 missing"
        store
        ~line_indices:assigned
        ~expected_row:true
        ~expected_col:false)
  |> ok

(* Only the assigned lines matter: a non-assigned line does not clear a
   dimension, and holding extra (non-assigned) lines alongside the assigned ones
   does not break it. *)
let test_for_lines_only_assigned_matter () =
  with_temp_store (fun root_dir ->
      let open Lwt_result_syntax in
      let* store = Store.init ~root_dir in
      (* Hold rows {1; 4}; assigned {1; 4; 9} ⇒ row not cleared (9 missing). *)
      let* () = save_line_indices store ~kind:Cryptobox.Row [1; 4] in
      let* () =
        check_dimensions_for_lines
          "assigned row 9 missing"
          store
          ~line_indices:assigned
          ~expected_row:false
          ~expected_col:false
      in
      (* Now also hold rows {9; 11}: the assignment {1; 4; 9} is covered and the
         extra row 11 is ignored. *)
      let* () = save_line_indices store ~kind:Cryptobox.Row [9; 11] in
      check_dimensions_for_lines
        "assigned rows held, extra row 11 ignored"
        store
        ~line_indices:assigned
        ~expected_row:true
        ~expected_col:false)
  |> ok

(* An empty assignment clears both dimensions vacuously; callers handle the
   "no assignment" case separately (see [attestable.mli]). *)
let test_for_lines_empty () =
  with_temp_store (fun root_dir ->
      let open Lwt_result_syntax in
      let* store = Store.init ~root_dir in
      check_dimensions_for_lines
        "empty assignment"
        store
        ~line_indices:[]
        ~expected_row:true
        ~expected_col:true)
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
      ( "attestable_dimensions_for_lines",
        [
          Alcotest.test_case
            "assigned lines held"
            `Quick
            test_for_lines_assigned_held;
          Alcotest.test_case
            "one assigned column missing"
            `Quick
            test_for_lines_missing_one_col;
          Alcotest.test_case
            "only assigned lines matter"
            `Quick
            test_for_lines_only_assigned_matter;
          Alcotest.test_case "empty assignment" `Quick test_for_lines_empty;
        ] );
    ]
