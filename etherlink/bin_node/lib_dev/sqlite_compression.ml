(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(* SPDX-FileCopyrightText: 2026 Functori <contact@functori.com>              *)
(*                                                                           *)
(*****************************************************************************)

let dict_chooser_of_string = function
  | "global" -> Sqlite_zstd.Global_dict
  | "none" -> Sqlite_zstd.No_dict
  | s -> Sqlite_zstd.Shared_dict s

let config_to_transparent (c : Configuration.sqlite_compression_column_config) :
    Sqlite_zstd.transparent_config =
  {
    table = c.table;
    column = c.column;
    compression_level = c.compression_level;
    dict_chooser = dict_chooser_of_string c.dictionary;
    incremental_compression_step_bytes = None;
  }

let configs_differ (desired : Sqlite_zstd.transparent_config)
    (current : Sqlite_zstd.transparent_config) =
  desired.compression_level <> current.compression_level
  || desired.dict_chooser <> current.dict_chooser

let time_since t0 = Ptime.diff (Ptime_clock.now ()) t0

let db_size path =
  try Int64.to_float (Unix.LargeFile.stat path).st_size
  with Unix.Unix_error _ -> 0.

let check_not_compressed conn =
  let open Lwt_result_syntax in
  let* existing = Sqlite_zstd.get_configs conn in
  match existing with
  | [] -> return_unit
  | _ ->
      let*! () = Sqlite_compression_events.(emit not_enabled_error) () in
      failwith
        "Database has compressed columns but sqlite_compression feature flag \
         is not enabled."

let find_existing existing table column =
  List.find_opt
    (fun (c : Sqlite_zstd.transparent_config) ->
      String.equal c.table table && String.equal c.column column)
    existing

(* Enable compression on new columns, update configs on existing ones *)
let enable_compression conn columns =
  let open Lwt_result_syntax in
  let desired = List.map config_to_transparent columns in
  (* Get current state *)
  let* existing = Sqlite_zstd.get_configs conn in
  List.iter_es
    (fun (c : Sqlite_zstd.transparent_config) ->
      match find_existing existing c.table c.column with
      | None ->
          let*! () =
            Sqlite_compression_events.(emit setup_column) (c.table, c.column)
          in
          Sqlite_zstd.enable_transparent conn c
      | Some current when configs_differ c current ->
          let* () =
            Sqlite_zstd.update_config
              conn
              ~table:c.table
              ~column:c.column
              ~compression_level:c.compression_level
              ~dict_chooser:c.dict_chooser
              ()
          in
          let*! () =
            Sqlite_compression_events.(emit config_updated) (c.table, c.column)
          in
          return_unit
      | Some _ -> return_unit)
    desired

let all_fully_compressed progress =
  List.for_all (fun (_, pct) -> pct >= 1.0) progress

let vacuum ~data_dir store conn db_path reopen =
  let open Lwt_result_syntax in
  let*! () = Sqlite_compression_events.(emit vacuum_start) () in
  let t_vacuum_start = Ptime_clock.now () in
  Lwt_utils_unix.with_tempdir ~temp_dir:data_dir "vacuum" @@ fun tmp_dir ->
  let vacuum_file = Filename.concat tmp_dir "store.sqlite" in
  let* () = Sqlite.vacuum ~conn ~output_db_file:vacuum_file in
  let*! () = Sqlite.close store in
  let*! () = Lwt_unix.rename vacuum_file db_path in
  let remove_if_exists path =
    Lwt.catch (fun () -> Lwt_unix.unlink path) (fun _exn -> Lwt.return_unit)
  in
  let*! () = remove_if_exists (db_path ^ "-wal") in
  let*! () = remove_if_exists (db_path ^ "-shm") in
  let* store = reopen () in
  let vacuum_elapsed = time_since t_vacuum_start in
  let*! () = Sqlite_compression_events.(emit vacuum_done) vacuum_elapsed in
  return store

let setup_and_compress store ~data_dir ~reopen columns =
  let open Lwt_result_syntax in
  let t_start = Ptime_clock.now () in
  let db_path = Filename.concat data_dir "store.sqlite" in
  let size_before = db_size db_path in
  Sqlite.use store @@ fun conn ->
  let* () = enable_compression conn columns in
  let* progress = Sqlite_zstd.db_compression_progress conn in
  if all_fully_compressed progress then
    let*! () = Sqlite_compression_events.(emit skipped) () in
    return store
  else
    let*! () = Sqlite_compression_events.(emit compression_start) () in
    let t_compress_start = Ptime_clock.now () in
    let rec loop () =
      let* result =
        Sqlite_zstd.incremental_maintenance
          conn
          ~duration:(Duration_seconds 60.)
          ~db_load:1.0
      in
      let elapsed = time_since t_compress_start in
      let* progress = Sqlite_zstd.db_compression_progress conn in
      let*! () =
        Sqlite_compression_events.(emit progress) (elapsed, progress)
      in
      match result with Done -> return_unit | More_work_remains -> loop ()
    in
    let* () = loop () in
    let compress_elapsed = time_since t_compress_start in
    let*! () = Sqlite_compression_events.(emit loop_done) compress_elapsed in
    let* store = vacuum ~data_dir store conn db_path reopen in
    let total_elapsed = time_since t_start in
    let size_after = db_size db_path in
    let size_diff = size_after -. size_before in
    let*! () =
      Sqlite_compression_events.(emit migration_done) (total_elapsed, size_diff)
    in
    return store

let maybe_apply store ~data_dir ~read_only ~reopen config =
  let open Lwt_result_syntax in
  match config with
  | None ->
      let* () = Sqlite.use store @@ fun conn -> check_not_compressed conn in
      return store
  | Some config ->
      if read_only then return store
      else
        setup_and_compress store ~data_dir ~reopen config.Configuration.columns
