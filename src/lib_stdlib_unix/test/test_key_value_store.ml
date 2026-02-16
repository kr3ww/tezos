(*****************************************************************************)
(*                                                                           *)
(* Open Source License                                                       *)
(* Copyright (c) 2024 Nomadic Labs, <contact@nomadic-labs.com>               *)
(*                                                                           *)
(* Permission is hereby granted, free of charge, to any person obtaining a   *)
(* copy of this software and associated documentation files (the "Software"),*)
(* to deal in the Software without restriction, including without limitation *)
(* the rights to use, copy, modify, merge, publish, distribute, sublicense,  *)
(* and/or sell copies of the Software, and to permit persons to whom the     *)
(* Software is furnished to do so, subject to the following conditions:      *)
(*                                                                           *)
(* The above copyright notice and this permission notice shall be included   *)
(* in all copies or substantial portions of the Software.                    *)
(*                                                                           *)
(* THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR*)
(* IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,  *)
(* FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL   *)
(* THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER*)
(* LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING   *)
(* FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER       *)
(* DEALINGS IN THE SOFTWARE.                                                 *)
(*                                                                           *)
(*****************************************************************************)

(* Testing
   -------
   Component:    Key-value store
   Invocation:   dune exec src/lib_stdlib_unix/test/main.exe \
                  -- --file test_key_value_store.ml
   Subject:      Test the key-value store
*)

open Error_monad

let value_size = 1

let number_of_keys_per_file = 8

let file_layout ~root_dir file =
  let filepath = Filename.concat root_dir file in
  Key_value_store.layout
    ~encoding:(Data_encoding.Fixed.bytes value_size)
    ~filepath
    ~eq:Bytes.equal
    ~index_of:Fun.id
    ~number_of_keys_per_file
    ()

let unwrap_ok = function
  | Ok v -> v
  | Error errs -> Test.fail "Unexpected error: %a" pp_print_trace errs

let assert_missing = function
  | Error [Key_value_store.Missing_stored_kvs_data _] -> ()
  | Ok v ->
      Test.fail
        "Expected missing data error, got value: %a"
        Hex.pp
        (Hex.of_bytes v)
  | Error errs ->
      Test.fail "Expected missing data error, got: %a" pp_print_trace errs

(* Archive (gzip-compressed) KVS tests *)

(* Tests the basic write/read round-trip for archive mode.
   Writes a single value to a single key, then reads it back and
   checks that the returned bytes match the written value. *)
let test_archive_write_read () =
  let open Lwt_result_syntax in
  let root_dir =
    Format.asprintf "kvs-archive-write-read-%d" (Unix.getpid ())
    |> Filename.concat (Filename.get_temp_dir_name ())
  in
  let* kvs = Key_value_store.init_archive root_dir in
  let value = Bytes.of_string "A" in
  let* () = Key_value_store.write_value kvs file_layout "file_0" 0 value in
  let* got = Key_value_store.read_value kvs file_layout "file_0" 0 in
  if not (Bytes.equal got value) then
    Test.fail
      "Expected %a, got %a"
      Hex.pp
      (Hex.of_bytes value)
      Hex.pp
      (Hex.of_bytes got) ;
  let* () = Key_value_store.close kvs in
  return_unit

(* Tests writing and reading back all key slots within a single file.
   Fills every slot (0 to number_of_keys_per_file-1) with a distinct
   value, then reads each slot back and verifies correctness. This
   exercises the bitset and offset calculations across the full file. *)
let test_archive_multiple_keys () =
  let open Lwt_result_syntax in
  let root_dir =
    Format.asprintf "kvs-archive-multi-keys-%d" (Unix.getpid ())
    |> Filename.concat (Filename.get_temp_dir_name ())
  in
  let* kvs = Key_value_store.init_archive root_dir in
  let values =
    Stdlib.List.init number_of_keys_per_file (fun i ->
        Bytes.make value_size (Char.chr (i + 65)))
  in
  let indices = Stdlib.List.init number_of_keys_per_file Fun.id in
  let* () =
    List.iter_es
      (fun i ->
        Key_value_store.write_value
          kvs
          file_layout
          "file_0"
          i
          (Stdlib.List.nth values i))
      indices
  in
  let* () =
    List.iter_es
      (fun i ->
        let* got = Key_value_store.read_value kvs file_layout "file_0" i in
        let expected = Stdlib.List.nth values i in
        if not (Bytes.equal got expected) then
          Test.fail
            "Key %d: expected %a, got %a"
            i
            Hex.pp
            (Hex.of_bytes expected)
            Hex.pp
            (Hex.of_bytes got) ;
        return_unit)
      indices
  in
  let* () = Key_value_store.close kvs in
  return_unit

(* Tests that different virtual files are stored independently.
   Writes a value to file_0 and a different value to file_1,
   then reads both back and checks that each file returns its
   own value without cross-contamination between .gz files. *)
let test_archive_multiple_files () =
  let open Lwt_result_syntax in
  let root_dir =
    Format.asprintf "kvs-archive-multi-files-%d" (Unix.getpid ())
    |> Filename.concat (Filename.get_temp_dir_name ())
  in
  let* kvs = Key_value_store.init_archive root_dir in
  let* () =
    Key_value_store.write_value kvs file_layout "file_0" 0 (Bytes.of_string "A")
  in
  let* () =
    Key_value_store.write_value kvs file_layout "file_1" 0 (Bytes.of_string "B")
  in
  let* v0 = Key_value_store.read_value kvs file_layout "file_0" 0 in
  let* v1 = Key_value_store.read_value kvs file_layout "file_1" 0 in
  if not (Bytes.equal v0 (Bytes.of_string "A")) then
    Test.fail "file_0 key 0: expected A" ;
  if not (Bytes.equal v1 (Bytes.of_string "B")) then
    Test.fail "file_1 key 0: expected B" ;
  let* () = Key_value_store.close kvs in
  return_unit

(* Tests the [value_exists] function for archive mode.
   Checks three cases: a key in a file that does not yet exist on
   disk (returns false), a key that was just written (returns true),
   and a different key in the same file that was never written
   (returns false). *)
let test_archive_value_exists () =
  let open Lwt_result_syntax in
  let root_dir =
    Format.asprintf "kvs-archive-exists-%d" (Unix.getpid ())
    |> Filename.concat (Filename.get_temp_dir_name ())
  in
  let* kvs = Key_value_store.init_archive root_dir in
  let* exists_before =
    Key_value_store.value_exists kvs file_layout "file_0" 0
  in
  if exists_before then Test.fail "Key should not exist before write" ;
  let* () =
    Key_value_store.write_value kvs file_layout "file_0" 0 (Bytes.of_string "X")
  in
  let* exists_after = Key_value_store.value_exists kvs file_layout "file_0" 0 in
  if not exists_after then Test.fail "Key should exist after write" ;
  let* exists_other = Key_value_store.value_exists kvs file_layout "file_0" 1 in
  if exists_other then Test.fail "Unwritten key should not exist" ;
  let* () = Key_value_store.close kvs in
  return_unit

(* Tests the [count_values] function for archive mode.
   Checks that count is 0 for a file that does not exist on disk,
   then writes two values at non-contiguous indices (0 and 3) and
   verifies the count is 2. This exercises the bitset scanning
   logic in [archive_count_values]. *)
let test_archive_count_values () =
  let open Lwt_result_syntax in
  let root_dir =
    Format.asprintf "kvs-archive-count-%d" (Unix.getpid ())
    |> Filename.concat (Filename.get_temp_dir_name ())
  in
  let* kvs = Key_value_store.init_archive root_dir in
  let* count_empty = Key_value_store.count_values kvs file_layout "file_0" in
  if count_empty <> 0 then Test.fail "Expected 0 values, got %d" count_empty ;
  let* () =
    Key_value_store.write_value kvs file_layout "file_0" 0 (Bytes.of_string "A")
  in
  let* () =
    Key_value_store.write_value kvs file_layout "file_0" 3 (Bytes.of_string "B")
  in
  let* count_two = Key_value_store.count_values kvs file_layout "file_0" in
  if count_two <> 2 then Test.fail "Expected 2 values, got %d" count_two ;
  let* () = Key_value_store.close kvs in
  return_unit

(* Tests [remove_file] for archive mode.
   Writes a value, then removes the virtual file (which deletes the
   underlying .gz file). Verifies that a subsequent read returns
   [Missing_stored_kvs_data] and that [count_values] returns 0. *)
let test_archive_remove_file () =
  let open Lwt_result_syntax in
  let root_dir =
    Format.asprintf "kvs-archive-remove-%d" (Unix.getpid ())
    |> Filename.concat (Filename.get_temp_dir_name ())
  in
  let* kvs = Key_value_store.init_archive root_dir in
  let* () =
    Key_value_store.write_value kvs file_layout "file_0" 0 (Bytes.of_string "A")
  in
  let* () = Key_value_store.remove_file kvs file_layout "file_0" in
  let*! read_result = Key_value_store.read_value kvs file_layout "file_0" 0 in
  assert_missing read_result ;
  let* count_after = Key_value_store.count_values kvs file_layout "file_0" in
  if count_after <> 0 then
    Test.fail "Expected 0 values after remove, got %d" count_after ;
  let* () = Key_value_store.close kvs in
  return_unit

(* Tests the [~override] flag on [write_value] for archive mode.
   Writes "A" to a key, then writes "B" with [~override:false] and
   checks the value is still "A" (no-op when key already exists).
   Then writes "C" with [~override:true] and checks the value is
   now "C". *)
let test_archive_override () =
  let open Lwt_result_syntax in
  let root_dir =
    Format.asprintf "kvs-archive-override-%d" (Unix.getpid ())
    |> Filename.concat (Filename.get_temp_dir_name ())
  in
  let* kvs = Key_value_store.init_archive root_dir in
  let* () =
    Key_value_store.write_value kvs file_layout "file_0" 0 (Bytes.of_string "A")
  in
  (* Write without override: value should remain "A" *)
  let* () =
    Key_value_store.write_value
      ~override:false
      kvs
      file_layout
      "file_0"
      0
      (Bytes.of_string "B")
  in
  let* v1 = Key_value_store.read_value kvs file_layout "file_0" 0 in
  if not (Bytes.equal v1 (Bytes.of_string "A")) then
    Test.fail
      "Value should still be A without override, got %a"
      Hex.pp
      (Hex.of_bytes v1) ;
  (* Write with override: value should become "C" *)
  let* () =
    Key_value_store.write_value
      ~override:true
      kvs
      file_layout
      "file_0"
      0
      (Bytes.of_string "C")
  in
  let* v2 = Key_value_store.read_value kvs file_layout "file_0" 0 in
  if not (Bytes.equal v2 (Bytes.of_string "C")) then
    Test.fail
      "Value should be C after override, got %a"
      Hex.pp
      (Hex.of_bytes v2) ;
  let* () = Key_value_store.close kvs in
  return_unit

(* Tests that reading non-existent keys returns the expected error.
   First reads from a file that has no .gz file on disk at all,
   then writes one key and reads a different key from the same file.
   Both cases must return [Missing_stored_kvs_data]. *)
let test_archive_read_missing () =
  let open Lwt_result_syntax in
  let root_dir =
    Format.asprintf "kvs-archive-missing-%d" (Unix.getpid ())
    |> Filename.concat (Filename.get_temp_dir_name ())
  in
  let* kvs = Key_value_store.init_archive root_dir in
  (* Read from non-existent file *)
  let*! r = Key_value_store.read_value kvs file_layout "file_0" 0 in
  assert_missing r ;
  (* Write one key, read a different key from the same file *)
  let* () =
    Key_value_store.write_value kvs file_layout "file_0" 0 (Bytes.of_string "A")
  in
  let*! r2 = Key_value_store.read_value kvs file_layout "file_0" 1 in
  assert_missing r2 ;
  let* () = Key_value_store.close kvs in
  return_unit

(* Tests that data survives a close/reopen cycle.
   Writes two values at different indices, closes the store, reopens
   it with [init_archive], and verifies both values and the count
   are still correct. This ensures the gzip files are properly
   flushed and readable across store instances. *)
let test_archive_persistence () =
  let open Lwt_result_syntax in
  let root_dir =
    Format.asprintf "kvs-archive-persist-%d" (Unix.getpid ())
    |> Filename.concat (Filename.get_temp_dir_name ())
  in
  (* Write data and close *)
  let* kvs = Key_value_store.init_archive root_dir in
  let* () =
    Key_value_store.write_value kvs file_layout "file_0" 0 (Bytes.of_string "P")
  in
  let* () =
    Key_value_store.write_value kvs file_layout "file_0" 2 (Bytes.of_string "Q")
  in
  let* () = Key_value_store.close kvs in
  (* Reopen and verify data persisted *)
  let* kvs2 = Key_value_store.init_archive root_dir in
  let* v0 = Key_value_store.read_value kvs2 file_layout "file_0" 0 in
  if not (Bytes.equal v0 (Bytes.of_string "P")) then
    Test.fail "After reopen: key 0 expected P" ;
  let* v2 = Key_value_store.read_value kvs2 file_layout "file_0" 2 in
  if not (Bytes.equal v2 (Bytes.of_string "Q")) then
    Test.fail "After reopen: key 2 expected Q" ;
  let* count = Key_value_store.count_values kvs2 file_layout "file_0" in
  if count <> 2 then Test.fail "After reopen: expected 2 values, got %d" count ;
  let* () = Key_value_store.close kvs2 in
  return_unit

(* Tests the [View] module for archive mode.
   Archive mode does not maintain persistent file handles or an LRU
   cache, so both [opened_files] and [ongoing_actions] must return 0. *)
let test_archive_view () =
  let open Lwt_result_syntax in
  let root_dir =
    Format.asprintf "kvs-archive-view-%d" (Unix.getpid ())
    |> Filename.concat (Filename.get_temp_dir_name ())
  in
  let* kvs = Key_value_store.init_archive root_dir in
  let opened = Key_value_store.View.opened_files kvs in
  let ongoing = Key_value_store.View.ongoing_actions kvs in
  if opened <> 0 then
    Test.fail "Archive opened_files should be 0, got %d" opened ;
  if ongoing <> 0 then
    Test.fail "Archive ongoing_actions should be 0, got %d" ongoing ;
  let* () = Key_value_store.close kvs in
  return_unit

let test_lockfile_unique_process () =
  let open Lwt_syntax in
  let dir_path =
    Format.asprintf "key-value-store-test-key-1-%d" (Unix.getpid ())
    |> Filename.concat (Filename.get_temp_dir_name ())
  in
  let root_dir = dir_path in
  let* r1 = Key_value_store.init ~lru_size:10 ~root_dir in
  let kws1 =
    match r1 with
    | Ok kws1 -> kws1
    | Error errs ->
        Test.fail "Unable to initialize key value store: %a" pp_print_trace errs
  in
  let* r2 = Key_value_store.init ~lru_size:10 ~root_dir in
  let kws2 =
    match r2 with
    | Ok kws2 -> kws2
    | Error errs ->
        Test.fail
          "Unable to initialize key value store2 : %a"
          pp_print_trace
          errs
  in
  let* _ = Key_value_store.close kws1 in
  let* _ = Key_value_store.close kws2 in
  Lwt.return_unit

let test_lockfile_unique_process_double_close () =
  let open Lwt_syntax in
  let dir_path =
    Format.asprintf "key-value-store-test-key-2-%d" (Unix.getpid ())
    |> Filename.concat (Filename.get_temp_dir_name ())
  in
  let root_dir = dir_path in
  let* r = Key_value_store.init ~lru_size:10 ~root_dir in
  match r with
  | Ok kvs -> (
      let* r =
        let open Lwt_result_syntax in
        let* () = Key_value_store.close kvs in
        let* () = Key_value_store.close kvs in
        return_unit
      in
      match r with
      | Ok () -> Lwt.return_unit
      | Error errs ->
          Test.fail "Close is not idempotent: %a" pp_print_trace errs)
  | Error _ -> Test.fail "Failed to initialize key value store"

let child ppid count root_dir chan_p2c_in chan_c2p_out =
  let open Lwt_result_syntax in
  Format.eprintf
    "Child[%d-%d]: trying to initialize store %s\n%!"
    ppid
    count
    root_dir ;
  let*! r = Key_value_store.init ~lru_size:10 ~root_dir in
  let* () =
    match r with
    | Ok kws -> (
        let*! () = Lwt_io.write_line chan_c2p_out "Initialized" in
        let*! string = Lwt_io.read_line chan_p2c_in in
        match string with
        | "Bye" ->
            Format.eprintf
              "Child[%d-%d]: got bye, releasing store\n%!"
              ppid
              count ;
            let* () = Key_value_store.close kws in
            return_unit
        | msg ->
            let msg =
              String.escaped
              @@ Format.asprintf "Error: Unexpected message: %s" msg
            in
            let*! () = Lwt_io.write_line chan_c2p_out msg in
            return_unit)
    | Error errs ->
        let msg =
          String.escaped
          @@ Format.asprintf
               "Child[%d-%d] : Cannot initialize store: %a"
               ppid
               count
               pp_print_trace
               errs
        in
        let*! () = Lwt_io.write_line chan_c2p_out msg in
        return_unit
  in
  return_unit

let count = ref 0

let test_lockfile_multiple_process () =
  let ppid = Unix.getpid () in
  let root_dir = Format.asprintf "key-value-store-test-key-%d-3" ppid in
  Lwt_utils_unix.with_tempdir root_dir @@ fun root_dir ->
  incr count ;
  let chan_c2p_in, chan_c2p_out = Lwt_unix.pipe ~cloexec:true () in
  let chan_p2c_in, chan_p2c_out = Lwt_unix.pipe ~cloexec:true () in
  let chan_c2p_in = Lwt_io.of_fd ~mode:Input chan_c2p_in in
  let chan_p2c_in = Lwt_io.of_fd ~mode:Input chan_p2c_in in
  let chan_c2p_out = Lwt_io.of_fd ~mode:Output chan_c2p_out in
  let chan_p2c_out = Lwt_io.of_fd ~mode:Output chan_p2c_out in
  let open Lwt_syntax in
  let* () =
    match Lwt_unix.fork () with
    | -1 -> Test.fail "Failed to fork"
    | 0 ->
        let* _ = child ppid !count root_dir chan_p2c_in chan_c2p_out in
        Format.eprintf "Child[%d-%d] Exit\n%!" ppid !count ;
        exit 0
    | _cpid -> (
        Format.eprintf
          "Parent[%d-%d]: waiting for child to be ready\n%!"
          ppid
          !count ;
        let* string = Lwt_io.read_line chan_c2p_in in
        Format.eprintf "Parent[%d-%d]: got '%s'\n%!" ppid !count string ;
        match string with
        | "Initialized" -> (
            Format.eprintf "Parent[%d-%d]: initializing...\n%!" ppid !count ;
            let* r1 = Key_value_store.init ~lru_size:10 ~root_dir in
            match r1 with
            | Ok kws ->
                let* () = Lwt_io.write_line chan_p2c_out "Bye" in
                let* _ = Key_value_store.close kws in
                let* _ = Lwt_unix.waitpid [] _cpid in
                Test.fail
                  "Unexpected success: should not be able to open the store"
            | Error [Lwt_utils_unix.Io_error {action = `Lock; _}] ->
                let* () = Lwt_io.write_line chan_p2c_out "Bye" in
                let* _ = Lwt_unix.waitpid [] _cpid in
                Lwt.return_unit
            | Error errs ->
                let* () = Lwt_io.write_line chan_p2c_out "Bye" in
                let* _ = Lwt_unix.waitpid [] _cpid in
                Test.fail
                  "Unexpected failure: should fail with \
                   Could_not_acquire_lockfile, got %a"
                  pp_print_trace
                  errs)
        | msg ->
            let* () = Lwt_io.write_line chan_p2c_out "Bye" in
            let* _ = Lwt_unix.waitpid [] _cpid in
            Test.fail "Unexpected message from child: %s" msg)
  in
  let* () = Lwt_io.close chan_c2p_in in
  let* () = Lwt_io.close chan_c2p_out in
  let* () = Lwt_io.close chan_p2c_in in
  let* () = Lwt_io.close chan_p2c_out in
  Lwt.return_unit

let wrap_archive_test f () =
  let open Lwt_syntax in
  let* r = f () in
  match r with
  | Ok () -> Lwt.return_unit
  | Error errs -> Test.fail "Archive test failed: %a" pp_print_trace errs

let () =
  ( Tezt_core.Test.register
      ~__FILE__
      ~title:"test_kws_lockfile_unique_process"
      ~tags:["kws"]
  @@ fun () -> test_lockfile_unique_process () ) ;
  ( Tezt_core.Test.register
      ~__FILE__
      ~title:"test_kws_lockfile_unique_process_double_close"
      ~tags:["kws"]
  @@ fun () -> test_lockfile_unique_process_double_close () ) ;
  ( Tezt_core.Test.register
      ~__FILE__
      ~title:"test_kws_lockfile_multiple_process"
      ~tags:["kws"]
  @@ fun () -> test_lockfile_multiple_process () ) ;
  Tezt_core.Test.register
    ~__FILE__
    ~title:"test_kws_archive_write_read"
    ~tags:["kws"; "archive"]
  @@ wrap_archive_test test_archive_write_read ;
  Tezt_core.Test.register
    ~__FILE__
    ~title:"test_kws_archive_multiple_keys"
    ~tags:["kws"; "archive"]
  @@ wrap_archive_test test_archive_multiple_keys ;
  Tezt_core.Test.register
    ~__FILE__
    ~title:"test_kws_archive_multiple_files"
    ~tags:["kws"; "archive"]
  @@ wrap_archive_test test_archive_multiple_files ;
  Tezt_core.Test.register
    ~__FILE__
    ~title:"test_kws_archive_value_exists"
    ~tags:["kws"; "archive"]
  @@ wrap_archive_test test_archive_value_exists ;
  Tezt_core.Test.register
    ~__FILE__
    ~title:"test_kws_archive_count_values"
    ~tags:["kws"; "archive"]
  @@ wrap_archive_test test_archive_count_values ;
  Tezt_core.Test.register
    ~__FILE__
    ~title:"test_kws_archive_remove_file"
    ~tags:["kws"; "archive"]
  @@ wrap_archive_test test_archive_remove_file ;
  Tezt_core.Test.register
    ~__FILE__
    ~title:"test_kws_archive_override"
    ~tags:["kws"; "archive"]
  @@ wrap_archive_test test_archive_override ;
  Tezt_core.Test.register
    ~__FILE__
    ~title:"test_kws_archive_read_missing"
    ~tags:["kws"; "archive"]
  @@ wrap_archive_test test_archive_read_missing ;
  Tezt_core.Test.register
    ~__FILE__
    ~title:"test_kws_archive_persistence"
    ~tags:["kws"; "archive"]
  @@ wrap_archive_test test_archive_persistence ;
  Tezt_core.Test.register
    ~__FILE__
    ~title:"test_kws_archive_view"
    ~tags:["kws"; "archive"]
  @@ wrap_archive_test test_archive_view
