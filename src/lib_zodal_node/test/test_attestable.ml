(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(* Testing
   -------
   Component:    lib_zodal_node — attestable dimensions (proximity test)
   Invocation:   dune exec src/lib_zodal_node/test/main.exe
   Subject:      [Attestable.attestable_dimensions] runs the ZODA proximity test
                 (design §3) over the held lines: a dimension clears iff the
                 slot-global cross-check holds and every accountable line is held
                 and folds correctly against the proof vectors. The two
                 dimensions are independent; a missing or tampered line, or
                 mismatched proof vectors, must keep the dimension from clearing
                 (the planted-fault checks that presence alone could not catch). *)

module Cryptobox = Tezos_crypto_zodal.Cryptobox
module Attestable_event = Tezos_zodal_node_services.Types.Attestable_event

let params = Cryptobox.Internal_for_tests.parameters ()

let t =
  match Cryptobox.make params with Ok t -> t | Error (`Fail _) -> assert false

let number_of_rows = Cryptobox.number_of_rows t

let number_of_columns = Cryptobox.number_of_columns t

let all_rows = Stdlib.List.init number_of_rows Fun.id

let all_cols = Stdlib.List.init number_of_columns Fun.id

(* Encode a slot, returning the prover handle, the on-chain bundle and the proof
   vectors — everything the proximity test consumes. [seed] picks the slot. *)
let encode_slot ?(seed = 1) () =
  let state = Random.State.make [|seed|] in
  let slot = Cryptobox.Internal_for_tests.generate_slot t ~state in
  match Cryptobox.encode t slot with
  | Ok (encoding, pc, pv) -> (encoding, pc, pv)
  | Error _ -> assert false

let encoding, pc, pv = encode_slot ()

let extract ~kind ~index =
  match Cryptobox.extract_line encoding ~kind ~index with
  | Ok line -> line
  | Error (`Index_out_of_range s) -> Alcotest.failf "extract_line: %s" s

let slot_id : Store.slot_id = {published_level = 7l; slot_index = 1}

(* A fixed delegate for the trap checks (HLP step 11). *)
let pkh =
  Tezos_crypto.Signature.Public_key_hash.of_b58check_exn
    "tz1irJKkXS2DBWkU1NnmFQx1c1L7pbGg4yhk"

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

let check_dimensions ?(proof_vectors = pv) ?(traps_fraction = None) msg store
    ~row_indices ~col_indices ~expected_row ~expected_col =
  let open Lwt_result_syntax in
  let* dimensions =
    Attestable.attestable_dimensions
      store
      t
      pc
      proof_vectors
      slot_id
      ~row_indices
      ~col_indices
      ~pkh
      ~traps_fraction
  in
  let Attestable_event.{row; col} = dimensions in
  Alcotest.(check bool) (msg ^ " — row") expected_row row ;
  Alcotest.(check bool) (msg ^ " — col") expected_col col ;
  return_unit

(* An empty store can vouch for neither dimension (every accountable line is
   missing). *)
let test_empty () =
  with_temp_store (fun root_dir ->
      let open Lwt_result_syntax in
      let* store = Store.init ~root_dir in
      check_dimensions
        "empty store"
        store
        ~row_indices:all_rows
        ~col_indices:all_cols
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
        ~row_indices:all_rows
        ~col_indices:all_cols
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
        ~row_indices:all_rows
        ~col_indices:all_cols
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
        ~row_indices:all_rows
        ~col_indices:all_cols
        ~expected_row:true
        ~expected_col:true)
  |> ok

(* One row short ⇒ the row dimension does not clear: the proximity test requires
   the {e full} set of a dimension's accountable lines. *)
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
        ~row_indices:all_rows
        ~col_indices:all_cols
        ~expected_row:false
        ~expected_col:false)
  |> ok

(* Planted fault: every line is held, but one stored row has a tampered cell.
   Presence alone would clear the row dimension; the proximity fold must catch
   it (this is what the presence stub could not). *)
let test_tampered_line_rejected () =
  with_temp_store (fun root_dir ->
      let open Lwt_result_syntax in
      let* store = Store.init ~root_dir in
      let* () = save_lines store ~kind:Cryptobox.Row ~count:number_of_rows in
      let* () = save_lines store ~kind:Cryptobox.Col ~count:number_of_columns in
      (* Overwrite row 0 with a tampered copy (flip a byte of its cells). *)
      let line = extract ~kind:Cryptobox.Row ~index:0 in
      let cells, path = Cryptobox.Internal_for_tests.line_parts line in
      let bad = Bytes.copy cells in
      Bytes.set bad 0 (Char.chr ((Char.code (Bytes.get bad 0) + 1) land 0xff)) ;
      let tampered =
        Cryptobox.Internal_for_tests.make_line
          Cryptobox.Row
          ~index:0
          ~cells:bad
          ~path
      in
      let* () = Store.save store slot_id tampered in
      check_dimensions
        "tampered row line"
        store
        ~row_indices:all_rows
        ~col_indices:all_cols
        ~expected_row:false
        ~expected_col:true)
  |> ok

(* Mismatched proof vectors (from another slot) fail the slot-global cross-check,
   so neither dimension clears even with every line held. *)
let test_wrong_proof_vectors_rejected () =
  let _enc, _pc, pv_other = encode_slot ~seed:2 () in
  with_temp_store (fun root_dir ->
      let open Lwt_result_syntax in
      let* store = Store.init ~root_dir in
      let* () = save_lines store ~kind:Cryptobox.Row ~count:number_of_rows in
      let* () = save_lines store ~kind:Cryptobox.Col ~count:number_of_columns in
      check_dimensions
        ~proof_vectors:pv_other
        "foreign proof vectors"
        store
        ~row_indices:all_rows
        ~col_indices:all_cols
        ~expected_row:false
        ~expected_col:false)
  |> ok

(* An empty accountable set vouches for neither dimension (a delegate assigned no
   line cannot vouch), even with the whole square held. *)
let test_empty_assignment_vacuous () =
  with_temp_store (fun root_dir ->
      let open Lwt_result_syntax in
      let* store = Store.init ~root_dir in
      let* () = save_lines store ~kind:Cryptobox.Row ~count:number_of_rows in
      let* () = save_lines store ~kind:Cryptobox.Col ~count:number_of_columns in
      check_dimensions
        "empty assignment"
        store
        ~row_indices:[]
        ~col_indices:[]
        ~expected_row:false
        ~expected_col:false)
  |> ok

(* Traps (HLP step 11): with the trap check enabled, a held, folding line that is
   a trap for [pkh] makes its dimension abstain. [traps_fraction = Q.one] marks
   every line a trap (both dimensions drop even with the full square held);
   [Q.zero] marks none (identical to the gate being off). The two dimensions are
   checked independently. *)
let test_traps () =
  with_temp_store (fun root_dir ->
      let open Lwt_result_syntax in
      let* store = Store.init ~root_dir in
      let* () = save_lines store ~kind:Cryptobox.Row ~count:number_of_rows in
      let* () = save_lines store ~kind:Cryptobox.Col ~count:number_of_columns in
      let* () =
        check_dimensions
          ~traps_fraction:(Some Q.one)
          "every line is a trap"
          store
          ~row_indices:all_rows
          ~col_indices:all_cols
          ~expected_row:false
          ~expected_col:false
      in
      check_dimensions
        ~traps_fraction:(Some Q.zero)
        "no line is a trap"
        store
        ~row_indices:all_rows
        ~col_indices:all_cols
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
          Alcotest.test_case
            "tampered line rejected"
            `Quick
            test_tampered_line_rejected;
          Alcotest.test_case
            "wrong proof vectors rejected"
            `Quick
            test_wrong_proof_vectors_rejected;
          Alcotest.test_case
            "empty assignment is vacuous-false"
            `Quick
            test_empty_assignment_vacuous;
          Alcotest.test_case "traps make a dimension abstain" `Quick test_traps;
        ] );
    ]
