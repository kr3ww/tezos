(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Functori <contact@functori.com>              *)
(*                                                                           *)
(*****************************************************************************)

(** Testing
    -------
    Component:    lib_sqlite_zstd
    Invocation:   dune exec src/lib_sqlite_zstd/test/main.exe
    Subject:      Test that sqlite-zstd extension registers correctly
*)

let test_zstd_register () =
  let db = Sqlite3.db_open ":memory:" in
  (* Register the zstd extension *)
  Sqlite_zstd.register db ;
  (* Create a test table *)
  let rc =
    Sqlite3.exec db "CREATE TABLE test (id INTEGER PRIMARY KEY, data TEXT)"
  in
  assert (rc = Sqlite3.Rc.OK) ;
  (* Verify zstd_enable_transparent is callable — if the function
     is not registered, SQLite returns "no such function" error *)
  let rc =
    Sqlite3.exec
      db
      "SELECT zstd_enable_transparent('{\"table\": \"test\", \"column\": \
       \"data\", \"compression_level\": 3, \"dict_chooser\": \"[nodict]\"}')"
  in
  (match rc with
  | Sqlite3.Rc.OK -> ()
  | Sqlite3.Rc.ERROR ->
      let msg = Sqlite3.errmsg db in
      if String.length msg >= 16 && String.sub msg 0 16 = "no such function"
      then Alcotest.fail "zstd_enable_transparent not registered"
      else
        (* Other errors are acceptable — e.g. the function exists but
           may return an error for this particular config *)
        ()
  | _ -> ()) ;
  ignore (Sqlite3.db_close db)

let () =
  Alcotest.run
    ~__FILE__
    "sqlite_zstd"
    [
      ( "register",
        [
          Alcotest.test_case "zstd extension registers" `Quick test_zstd_register;
        ] );
    ]
