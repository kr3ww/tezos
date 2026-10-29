(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(* Testing
   -------
   Component:    lib_zodal_node — line store
   Invocation:   dune exec src/lib_zodal_node/test/main.exe
   Subject:      a received ZODA line is persisted under [(slot_id, kind, index)]
                 and read back equal; existence/count accounting; durability
                 across reopening the store. *)

module Cryptobox = Tezos_crypto_zodal.Cryptobox

let params = Cryptobox.Internal_for_tests.parameters ()

let t =
  match Cryptobox.make params with Ok t -> t | Error (`Fail _) -> assert false

(* A real encoder handle, so the lines we store are genuine rows/columns of a
   ZODA square (not fabricated bytes). *)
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

let line_bytes = Data_encoding.Binary.to_bytes_exn Cryptobox.line_encoding

let line_eq a b = Bytes.equal (line_bytes a) (line_bytes b)

let slot_id : Store.slot_id = {published_level = 42l; slot_index = 3}

(* Run an [Lwt + result] body against a fresh temporary store directory, then
   clean it up. *)
let with_temp_store f =
  let root_dir = Filename.temp_file "zodal_line_store" "" in
  Sys.remove root_dir ;
  Fun.protect
    ~finally:(fun () ->
      try Lwt_main.run (Lwt_utils_unix.remove_dir root_dir) with _ -> ())
    (fun () -> Lwt_main.run (f root_dir))

let ok = function
  | Ok x -> x
  | Error err -> Alcotest.failf "%a" Error_monad.pp_print_trace err

let test_save_find () =
  with_temp_store (fun root_dir ->
      let open Lwt_result_syntax in
      let* store = Store.init ~root_dir in
      let row = extract ~kind:Cryptobox.Row ~index:0 in
      let col = extract ~kind:Cryptobox.Col ~index:1 in
      let* () = Store.save store slot_id row in
      let* () = Store.save store slot_id col in
      let* found_row = Store.find store slot_id ~kind:Cryptobox.Row ~index:0 in
      let* found_col = Store.find store slot_id ~kind:Cryptobox.Col ~index:1 in
      let () =
        match found_row with
        | Some l ->
            Alcotest.(check bool) "row read back equal" true (line_eq l row)
        | None -> Alcotest.fail "row not found"
      in
      let () =
        match found_col with
        | Some l ->
            Alcotest.(check bool) "col read back equal" true (line_eq l col)
        | None -> Alcotest.fail "col not found"
      in
      return_unit)
  |> ok

let test_find_absent () =
  with_temp_store (fun root_dir ->
      let open Lwt_result_syntax in
      let* store = Store.init ~root_dir in
      let* found = Store.find store slot_id ~kind:Cryptobox.Row ~index:99 in
      match found with
      | None -> return_unit
      | Some _ -> Alcotest.fail "expected no line at an unsaved key")
  |> ok

let test_overwrite () =
  with_temp_store (fun root_dir ->
      let open Lwt_result_syntax in
      let* store = Store.init ~root_dir in
      let row = extract ~kind:Cryptobox.Row ~index:0 in
      let* () = Store.save store slot_id row in
      let* () = Store.save store slot_id row in
      let* n = Store.count store slot_id ~kind:Cryptobox.Row in
      Alcotest.(check int) "re-saving the same key does not duplicate" 1 n ;
      return_unit)
  |> ok

let test_mem_and_count () =
  with_temp_store (fun root_dir ->
      let open Lwt_result_syntax in
      let* store = Store.init ~root_dir in
      let* () =
        Store.save store slot_id (extract ~kind:Cryptobox.Row ~index:0)
      in
      let* () =
        Store.save store slot_id (extract ~kind:Cryptobox.Row ~index:2)
      in
      let* () =
        Store.save store slot_id (extract ~kind:Cryptobox.Col ~index:0)
      in
      let*! has_row0 = Store.mem store slot_id ~kind:Cryptobox.Row ~index:0 in
      let*! has_row1 = Store.mem store slot_id ~kind:Cryptobox.Row ~index:1 in
      let* nrows = Store.count store slot_id ~kind:Cryptobox.Row in
      let* ncols = Store.count store slot_id ~kind:Cryptobox.Col in
      Alcotest.(check bool) "stored row is present" true has_row0 ;
      Alcotest.(check bool) "unstored row is absent" false has_row1 ;
      Alcotest.(check int) "row count" 2 nrows ;
      Alcotest.(check int) "col count" 1 ncols ;
      return_unit)
  |> ok

let test_persist_across_reopen () =
  with_temp_store (fun root_dir ->
      let open Lwt_result_syntax in
      let* store = Store.init ~root_dir in
      let row = extract ~kind:Cryptobox.Row ~index:0 in
      let* () = Store.save store slot_id row in
      (* A fresh handle over the same directory still sees the line. *)
      let* store' = Store.init ~root_dir in
      let* found = Store.find store' slot_id ~kind:Cryptobox.Row ~index:0 in
      match found with
      | Some l ->
          Alcotest.(check bool) "line survives reopen" true (line_eq l row) ;
          return_unit
      | None -> Alcotest.fail "line lost after reopen")
  |> ok

let test_gc () =
  with_temp_store (fun root_dir ->
      let open Lwt_result_syntax in
      let* store = Store.init ~root_dir in
      let row = extract ~kind:Cryptobox.Row ~index:0 in
      let sid published_level slot_index : Store.slot_id =
        {published_level; slot_index}
      in
      (* Populate slots across a span of published levels, with two slots at the
         same level to check whole-level removal. *)
      let* () = Store.save store (sid 10l 0) row in
      let* () = Store.save store (sid 10l 1) row in
      let* () = Store.save store (sid 20l 0) row in
      let* () = Store.save store (sid 30l 0) row in
      (* Floor strictly between the populated levels, so a proper subset is
         removed: the prune is observable, not a no-op that any floor satisfies.
         Levels 10 and 20 (< 25) go; level 30 (>= 25) stays. *)
      let* pruned, failures = Store.gc store ~below_level:25l in
      Alcotest.(check int) "prunes every slot dir below the floor" 3 pruned ;
      Alcotest.(check int) "no removal failed" 0 (List.length failures) ;
      let count sid = Store.count store sid ~kind:Cryptobox.Row in
      let* n10_0 = count (sid 10l 0) in
      let* n10_1 = count (sid 10l 1) in
      let* n20 = count (sid 20l 0) in
      let* n30 = count (sid 30l 0) in
      Alcotest.(check int) "level 10 slot 0 pruned" 0 n10_0 ;
      Alcotest.(check int) "level 10 slot 1 pruned" 0 n10_1 ;
      Alcotest.(check int) "level 20 pruned" 0 n20 ;
      Alcotest.(check int) "level 30 above floor is kept" 1 n30 ;
      (* Idempotent: a second pass at the same floor removes nothing. *)
      let* pruned_again, _ = Store.gc store ~below_level:25l in
      Alcotest.(check int) "re-running gc is a no-op" 0 pruned_again ;
      return_unit)
  |> ok

(* [gc] must never raise: a slot directory whose removal fails (here made
   unremovable by dropping write permission on it, so the unlink sweep hits
   [EACCES]) is reported in [failures] and skipped, while the removable ones are
   still pruned. This is Fix 1 — the guard that keeps a prune-vs-write race
   (an [ENOTEMPTY] from a concurrent [save]) non-fatal instead of aborting the
   daemon's head loop. Skipped when running as root (root ignores the mode). *)
let test_gc_reports_failure_without_raising () =
  if Unix.geteuid () = 0 then
    Printf.eprintf
      "skipping gc-failure test: running as root bypasses the directory mode\n"
  else
    with_temp_store (fun root_dir ->
        let open Lwt_result_syntax in
        let* store = Store.init ~root_dir in
        let row = extract ~kind:Cryptobox.Row ~index:0 in
        let sid published_level slot_index : Store.slot_id =
          {published_level; slot_index}
        in
        (* Two below-floor slots: one we lock so its removal fails, one that
           still prunes cleanly. *)
        let locked = sid 10l 0 in
        let removable = sid 11l 0 in
        let* () = Store.save store locked row in
        let* () = Store.save store removable row in
        let locked_dir = Filename.concat root_dir "10_0" in
        (* r-x, no write: readdir/opendir still work, but unlinking the contents
           raises [EACCES], so [remove_dir] raises mid-sweep. *)
        Unix.chmod locked_dir 0o500 ;
        let* pruned, failures = Store.gc store ~below_level:25l in
        (* Restore write so [with_temp_store] can clean up (only reached because
           [gc] did not raise — the property under test). *)
        Unix.chmod locked_dir 0o700 ;
        Alcotest.(check int) "the removable slot dir is still pruned" 1 pruned ;
        Alcotest.(check int)
          "the locked slot dir is reported as a failure, not raised"
          1
          (List.length failures) ;
        return_unit)
    |> ok

let () =
  Alcotest.run
    ~__FILE__
    "ZODA DAL node line store"
    [
      ( "line store",
        [
          Alcotest.test_case "save then find" `Quick test_save_find;
          Alcotest.test_case "find absent key" `Quick test_find_absent;
          Alcotest.test_case "overwrite is idempotent" `Quick test_overwrite;
          Alcotest.test_case "mem and count" `Quick test_mem_and_count;
          Alcotest.test_case
            "persist across reopen"
            `Quick
            test_persist_across_reopen;
          Alcotest.test_case "gc prunes below the floor" `Quick test_gc;
          Alcotest.test_case
            "gc reports a removal failure without raising"
            `Quick
            test_gc_reports_failure_without_raising;
        ] );
    ]
