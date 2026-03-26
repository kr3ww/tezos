(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Functori <contact@functori.com>              *)
(*                                                                           *)
(*****************************************************************************)

module Log = struct
  type level = Off | Error | Warn | Info | Debug | Trace

  let set_level level =
    match Sys.getenv_opt "SQLITE_ZSTD_LOG" with
    | Some _ -> ()
    | None ->
        let s =
          match level with
          | Off -> "off"
          | Error -> "error"
          | Warn -> "warn"
          | Info -> "info"
          | Debug -> "debug"
          | Trace -> "trace"
        in
        Unix.putenv "SQLITE_ZSTD_LOG" s
end

external register : Sqlite3.db -> unit = "caml_sqlite3_register_zstd"

type dict_chooser =
  | No_dict
  | Global_dict
  | Shared_dict of string
  | Custom_chooser of string

type transparent_config = {
  table : string;
  column : string;
  compression_level : int;
  dict_chooser : dict_chooser;
  incremental_compression_step_bytes : int option;
}

let dict_chooser_to_sql = function
  | No_dict -> "'[nodict]'"
  | Global_dict -> "'a'"
  | Shared_dict s -> Format.sprintf "'%s'" s
  | Custom_chooser expr -> expr

type maintenance_duration = Run_to_completion | Duration_seconds of float

type maintenance_result = Done | More_work_remains

let enable_transparent_req =
  Sqlite.Request.(Caqti_type.string ->! Caqti_type.string)
    ~name:"zstd_enable_transparent"
  @@ "SELECT zstd_enable_transparent(?)"

let incremental_maintenance_req =
  Sqlite.Request.(Caqti_type.(t2 (option float) float) ->! Caqti_type.int)
    ~name:"zstd_incremental_maintenance"
  @@ "SELECT zstd_incremental_maintenance(?, ?)"

let config_to_json
    {
      table;
      column;
      compression_level;
      dict_chooser;
      incremental_compression_step_bytes;
    } =
  let step_bytes_field =
    match incremental_compression_step_bytes with
    | None -> ""
    | Some n -> Printf.sprintf {|, "incremental_compression_step_bytes": %d|} n
  in
  Printf.sprintf
    {|{"table": "%s", "column": "%s", "compression_level": %d, "dict_chooser": "%s"%s}|}
    table
    column
    compression_level
    (dict_chooser_to_sql dict_chooser)
    step_bytes_field

let enable_transparent conn config =
  let open Lwt_result_syntax in
  Sqlite.with_connection conn @@ fun conn ->
  let+ _msg =
    Sqlite.Db.find conn enable_transparent_req (config_to_json config)
  in
  ()

let dict_chooser_of_sql = function
  | "'[nodict]'" -> No_dict
  | "'a'" -> Global_dict
  | s when String.length s > 0 && s.[0] = '\'' ->
      Shared_dict (String.sub s 1 (String.length s - 2))
  | expr -> Custom_chooser expr

let configs_table_exists_req =
  Sqlite.Request.(Caqti_type.unit ->! Caqti_type.bool)
    ~name:"zstd_configs_table_exists"
  @@ {sql|SELECT EXISTS (SELECT 1 FROM sqlite_master
          WHERE type='table' AND name='_zstd_configs')|sql}

let get_config_req =
  Sqlite.Request.(
    Caqti_type.(t2 string string) ->? Caqti_type.(t3 int string (option int)))
    ~name:"zstd_get_config"
  @@ {sql|SELECT json_extract(config, '$.compression_level'),
                 json_extract(config, '$.dict_chooser'),
                 json_extract(config, '$.incremental_compression_step_bytes')
         FROM _zstd_configs
         WHERE json_extract(config, '$.table') = ?
           AND json_extract(config, '$.column') = ?|sql}

let get_config conn ~table ~column =
  let open Lwt_result_syntax in
  Sqlite.with_connection conn @@ fun conn ->
  let* exists = Sqlite.Db.find conn configs_table_exists_req () in
  if not exists then return_none
  else
    let+ result = Sqlite.Db.find_opt conn get_config_req (table, column) in
    Option.map
      (fun (compression_level, chooser_sql, step_bytes) ->
        {
          table;
          column;
          compression_level;
          dict_chooser = dict_chooser_of_sql chooser_sql;
          incremental_compression_step_bytes = step_bytes;
        })
      result

let get_configs_req =
  Sqlite.Request.(
    Caqti_type.unit
    ->* Caqti_type.(t2 (t4 string string int string) (option int)))
    ~name:"zstd_get_configs"
  @@ {sql|SELECT json_extract(config, '$.table'),
                 json_extract(config, '$.column'),
                 json_extract(config, '$.compression_level'),
                 json_extract(config, '$.dict_chooser'),
                 json_extract(config, '$.incremental_compression_step_bytes')
         FROM _zstd_configs|sql}

let get_configs conn =
  let open Lwt_result_syntax in
  Sqlite.with_connection conn @@ fun conn ->
  let* exists = Sqlite.Db.find conn configs_table_exists_req () in
  if not exists then return []
  else
    let+ rows = Sqlite.Db.collect_list conn get_configs_req () in
    List.map
      (fun ((table, column, compression_level, chooser_sql), step_bytes) ->
        {
          table;
          column;
          compression_level;
          dict_chooser = dict_chooser_of_sql chooser_sql;
          incremental_compression_step_bytes = step_bytes;
        })
      rows

let update_config conn ~table ~column ?compression_level ?dict_chooser
    ?incremental_compression_step_bytes () =
  let open Lwt_result_syntax in
  let patches =
    List.filter_map
      Fun.id
      [
        Option.map
          (fun lvl -> Printf.sprintf {|"compression_level": %d|} lvl)
          compression_level;
        Option.map
          (fun dc ->
            Printf.sprintf {|"dict_chooser": "%s"|} (dict_chooser_to_sql dc))
          dict_chooser;
        Option.map
          (fun n ->
            Printf.sprintf {|"incremental_compression_step_bytes": %d|} n)
          incremental_compression_step_bytes;
      ]
  in
  match patches with
  | [] -> return_unit
  | _ ->
      let patch_json = "{" ^ String.concat ", " patches ^ "}" in
      let req =
        Sqlite.Request.(
          Caqti_type.(t3 string string string) ->. Caqti_type.unit)
          ~oneshot:true
        @@ {sql|UPDATE _zstd_configs SET config = json_patch(config, ?)
                WHERE json_extract(config, '$.table') = ?
                 AND json_extract(config, '$.column') = ?|sql}
      in
      Sqlite.with_connection conn @@ fun conn ->
      Sqlite.Db.exec conn req (patch_json, table, column)

let compression_progress_reqs = Stdlib.Hashtbl.create 16

let compression_progress_req ~table ~column =
  let key = (table, column) in
  match Stdlib.Hashtbl.find_opt compression_progress_reqs key with
  | Some req -> req
  | None ->
      let zstd_table = Printf.sprintf "`_%s_zstd`" table in
      let dict_col = Printf.sprintf "`_%s_dict`" column in
      let req =
        Sqlite.Request.(
          Caqti_type.unit
          ->! Caqti_type.(t3 (option int) (option int) (option int)))
        @@ Printf.sprintf
             "SELECT (SELECT MIN(rowid) FROM %s WHERE %s IS NULL), (SELECT \
              MAX(rowid) FROM %s), (SELECT MIN(rowid) FROM %s)"
             zstd_table
             dict_col
             zstd_table
             zstd_table
      in
      Stdlib.Hashtbl.add compression_progress_reqs key req ;
      req

let compression_progress conn ~table ~column =
  let open Lwt_result_syntax in
  Sqlite.with_connection conn @@ fun conn ->
  let* exists = Sqlite.Db.find conn configs_table_exists_req () in
  if not exists then return 0.0
  else
    let+ min_null, max_rowid, min_rowid =
      Sqlite.Db.find conn (compression_progress_req ~table ~column) ()
    in
    match (min_null, max_rowid, min_rowid) with
    | None, _, _ ->
        (* No uncompressed rows — fully compressed *)
        1.0
    | _, None, _ | _, _, None ->
        (* Empty table *)
        0.0
    | Some min_null, Some max_rowid, Some min_rowid ->
        let total_range = Float.of_int (max_rowid - min_rowid) in
        if total_range <= 0.0 then 0.0
        else Float.min 1.0 (Float.of_int (min_null - min_rowid) /. total_range)

let db_compression_progress conn =
  let open Lwt_result_syntax in
  let* configs = get_configs conn in
  List.map_es
    (fun (config : transparent_config) ->
      let+ progress =
        compression_progress conn ~table:config.table ~column:config.column
      in
      ((config.table, config.column), progress))
    configs

let incremental_maintenance conn ~duration ~db_load =
  let open Lwt_result_syntax in
  Sqlite.with_connection conn @@ fun conn ->
  let duration =
    match duration with
    | Run_to_completion -> None
    | Duration_seconds s -> Some s
  in
  let+ result =
    Sqlite.Db.find conn incremental_maintenance_req (duration, db_load)
  in
  if result = 0 then Done else More_work_remains
