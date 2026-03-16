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

let with_temp_db f =
  let path = Filename.temp_file "test_sqlite_zstd_" ".db" in
  Fun.protect
    ~finally:(fun () -> try Sys.remove path with _ -> ())
    (fun () -> f path)

let exec_sql conn sql =
  Sqlite.with_connection conn @@ fun conn ->
  Sqlite.Db.exec
    conn
    (Sqlite.Request.(Caqti_type.unit ->. Caqti_type.unit) ~oneshot:true @@ sql)
    ()

let insert_row conn id data =
  Sqlite.with_connection conn @@ fun conn ->
  Sqlite.Db.exec
    conn
    (Sqlite.Request.(Caqti_type.(t2 int string) ->. Caqti_type.unit)
       ~oneshot:true
    @@ "INSERT INTO test (id, data) VALUES (?, ?)")
    (id, data)

let find_data conn id =
  Sqlite.with_connection conn @@ fun conn ->
  Sqlite.Db.find
    conn
    (Sqlite.Request.(Caqti_type.int ->! Caqti_type.string) ~oneshot:true
    @@ "SELECT data FROM test WHERE id = ?")
    id

let test_enable_transparent () =
  with_temp_db @@ fun path ->
  let open Lwt_result_syntax in
  let result =
    Lwt_main.run
    @@ let* store =
         Sqlite.init
           ~path
           ~perm:Read_write
           ~register:Sqlite_zstd.register
           (fun conn ->
             exec_sql
               conn
               "CREATE TABLE test (id INTEGER PRIMARY KEY, data TEXT)")
       in
       Sqlite.use store @@ fun conn ->
       let* () =
         Sqlite_zstd.enable_transparent
           conn
           {
             table = "test";
             column = "data";
             compression_level = 3;
             dict_chooser = No_dict;
             incremental_compression_step_bytes = None;
           }
       in
       (* Insert data through the transparent view *)
       let* () = insert_row conn 1 "hello world" in
       (* Read back *)
       let* data = find_data conn 1 in
       assert (data = "hello world") ;
       return_unit
  in
  match result with
  | Ok () -> ()
  | Error errs ->
      Alcotest.fail
        (Format.asprintf "enable_transparent failed: %a" pp_print_trace errs)

let test_incremental_maintenance () =
  with_temp_db @@ fun path ->
  let open Lwt_result_syntax in
  let result =
    Lwt_main.run
    @@ let* store =
         Sqlite.init
           ~path
           ~perm:Read_write
           ~register:Sqlite_zstd.register
           (fun conn ->
             exec_sql
               conn
               "CREATE TABLE test (id INTEGER PRIMARY KEY, data TEXT)")
       in
       Sqlite.use store @@ fun conn ->
       let* () =
         Sqlite_zstd.enable_transparent
           conn
           {
             table = "test";
             column = "data";
             compression_level = 3;
             dict_chooser = No_dict;
             incremental_compression_step_bytes = None;
           }
       in
       (* Insert several rows *)
       let* () =
         List.iter_es
           (fun i ->
             insert_row conn i (String.make 100 (Char.chr (65 + (i mod 26)))))
           (Stdlib.List.init 50 Fun.id)
       in
       (* Run maintenance to completion *)
       let* result =
         Sqlite_zstd.incremental_maintenance
           conn
           ~duration:Run_to_completion
           ~db_load:1.0
       in
       (match result with
       | Sqlite_zstd.Done -> ()
       | Sqlite_zstd.More_work_remains ->
           Alcotest.fail
             "incremental_maintenance returned More_work_remains after \
              Run_to_completion") ;
       (* Verify data is still readable *)
       let* data = find_data conn 0 in
       assert (data = String.make 100 'A') ;
       return_unit
  in
  match result with
  | Ok () -> ()
  | Error errs ->
      Alcotest.fail
        (Format.asprintf
           "incremental_maintenance failed: %a"
           pp_print_trace
           errs)

let () =
  Alcotest.run
    ~__FILE__
    "sqlite_zstd"
    [
      ( "register",
        [
          Alcotest.test_case "zstd extension registers" `Quick test_zstd_register;
        ] );
      ( "helpers",
        [
          Alcotest.test_case "enable_transparent" `Quick test_enable_transparent;
          Alcotest.test_case
            "incremental_maintenance"
            `Quick
            test_incremental_maintenance;
        ] );
    ]
