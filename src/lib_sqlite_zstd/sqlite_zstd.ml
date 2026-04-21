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

(** --- Inline compression trigger replacement ---

   sqlite-zstd's [zstd_enable_transparent] (see
   [vendor/sqlite-zstd/src/transparent.rs], [create_insert_trigger] and
   [create_update_triggers]) creates INSTEAD OF triggers that store data
   uncompressed, deferring compression to [incremental_maintenance]. We replace
   those triggers with versions that compress inline using [zstd_compress_col],
   avoiding the UPDATE-based compression that causes B-tree page fragmentation.

   In SQLite INSTEAD OF triggers (see
   https://www.sqlite.org/lang_createtrigger.html), [new.col] refers to the
   value provided by the caller in the INSERT or UPDATE statement, and [old.col]
   to the previous value (UPDATE only).

   Example: a table [t] with columns [id] (PK), [data] (compressed, global
   dict), and [label] (not compressed). The backing table is [_t_zstd] with an
   extra [_data_dict] column. The generated INSERT trigger looks like:

   {v
     CREATE TRIGGER `t_insert_trigger`
       INSTEAD OF INSERT ON `t`
       FOR EACH ROW BEGIN
         INSERT INTO `_t_zstd`(`id`, `data`, `_data_dict`, `label`)
         SELECT new.`id`,
                zstd_compress_col(new.`data`, 3,
                  (SELECT id FROM _zstd_dicts WHERE chooser_key = 'a' LIMIT 1),
                  1),
                (SELECT id FROM _zstd_dicts WHERE chooser_key = 'a' LIMIT 1),
                new.`label`;
       END
   v}

   When the dict subquery returns NULL (no dictionary trained yet),
   [zstd_compress_col] passes data through uncompressed and [_data_dict]
   is set to NULL — identical to the original trigger behavior. Once the
   dictionary is trained, subsequent inserts compress automatically. *)

let exec_oneshot db_conn =
  Format.kasprintf @@ fun sql ->
  let req =
    Sqlite.Request.(Caqti_type.unit ->. Caqti_type.unit) ~oneshot:true @@ sql
  in
  Sqlite.Db.exec db_conn req ()

let table_info_req table =
  Sqlite.Request.(Caqti_type.unit ->* Caqti_type.(t3 string bool bool))
    ~oneshot:true
  @@ Printf.sprintf
       {sql|SELECT name, pk > 0, name LIKE '\_%%\_dict' ESCAPE '\'
            FROM pragma_table_info('_%s_zstd')|sql}
       table

let configs_for_table_req =
  Sqlite.Request.(Caqti_type.string ->* Caqti_type.(t3 string int string))
    ~name:"zstd_configs_for_table"
  @@ {sql|SELECT json_extract(config, '$.column'),
                 json_extract(config, '$.compression_level'),
                 json_extract(config, '$.dict_chooser')
         FROM _zstd_configs
         WHERE json_extract(config, '$.table') = ?|sql}

(* The SQL subquery that looks up the dictionary id for a given column's
   dict_chooser. Returns NULL when no dictionary has been trained yet,
   which makes zstd_compress_col pass data through uncompressed.
   This runs per row, but _zstd_dicts is a tiny table with a unique index
   on chooser_key so the lookup is essentially free. Using a subquery
   (rather than hardcoding the id) means the trigger automatically picks
   up newly trained dictionaries without needing to be recreated. *)
let dict_lookup_sql chooser_sql =
  Printf.sprintf
    "(SELECT id FROM _zstd_dicts WHERE chooser_key = %s LIMIT 1)"
    chooser_sql

(* Fetch the backing table columns and compression configs for [table].
   Returns (columns, compressed_cols) where each column is
   (name, is_pk, is_dict_col) and each compressed col is
   (column_name, compression_level, dict_chooser_sql). *)
let fetch_table_info db_conn ~table =
  let open Lwt_result_syntax in
  let* columns = Sqlite.Db.collect_list db_conn (table_info_req table) () in
  let* compressed =
    Sqlite.Db.collect_list db_conn configs_for_table_req table
  in
  return (columns, compressed)

let find_compressed compressed col_name =
  List.find_opt (fun (name, _, _) -> String.equal name col_name) compressed

let replace_insert_trigger db_conn ~table ~columns ~compressed =
  let open Lwt_result_syntax in
  (* For each non-dict column, produce (col_names, select_expr) fragments *)
  let col_names, select_exprs =
    List.fold_left
      (fun (names, exprs) (col, _is_pk, is_dict) ->
        if is_dict then (names, exprs)
        else
          match find_compressed compressed col with
          | Some (_col, level, chooser_sql) ->
              let dict = dict_lookup_sql chooser_sql in
              let dict_col = Printf.sprintf "_%s_dict" col in
              ( Printf.sprintf "`%s`, `%s`" col dict_col :: names,
                Printf.sprintf
                  "zstd_compress_col(new.`%s`, %d, %s, 1), %s"
                  col
                  level
                  dict
                  dict
                :: exprs )
          | None ->
              ( Printf.sprintf "`%s`" col :: names,
                Printf.sprintf "new.`%s`" col :: exprs ))
      ([], [])
      columns
  in
  let col_names = String.concat ", " (List.rev col_names) in
  let select_exprs = String.concat ", " (List.rev select_exprs) in
  let* () =
    exec_oneshot db_conn "DROP TRIGGER IF EXISTS `%s_insert_trigger`" table
  in
  exec_oneshot
    db_conn
    {sql|CREATE TRIGGER `%s_insert_trigger`
         INSTEAD OF INSERT ON `%s`
         FOR EACH ROW BEGIN
           INSERT INTO `_%s_zstd`(%s) SELECT %s;
         END|sql}
    table
    table
    table
    col_names
    select_exprs

let replace_update_triggers db_conn ~table ~columns ~compressed =
  let open Lwt_result_syntax in
  let pk_columns =
    List.filter_map
      (fun (name, is_pk, _) ->
        if is_pk then Some (Printf.sprintf "old.`%s` = `%s`" name name)
        else None)
      columns
  in
  if pk_columns = [] then
    failwith
      "replace_update_triggers: table %s has no primary key, cannot generate \
       UPDATE triggers"
      table
  else
    let pk_condition = String.concat " AND " pk_columns in
    List.iter_es
      (fun (col, _is_pk, is_dict) ->
        if is_dict then return_unit
        else
          let trigger = Printf.sprintf "%s_update_%s_trigger" table col in
          let set_expr =
            match find_compressed compressed col with
            | Some (_col, level, chooser_sql) ->
                let dict = dict_lookup_sql chooser_sql in
                Printf.sprintf
                  "`%s` = zstd_compress_col(new.`%s`, %d, %s, 1), `_%s_dict` = \
                   %s"
                  col
                  col
                  level
                  dict
                  col
                  dict
            | None -> Printf.sprintf "`%s` = new.`%s`" col col
          in
          let* () =
            exec_oneshot db_conn "DROP TRIGGER IF EXISTS `%s`" trigger
          in
          exec_oneshot
            db_conn
            {sql|CREATE TRIGGER `%s`
               INSTEAD OF UPDATE OF `%s` ON `%s`
               FOR EACH ROW BEGIN
                 UPDATE `_%s_zstd` SET %s WHERE %s;
               END|sql}
            trigger
            col
            table
            table
            set_expr
            pk_condition)
      columns

let enable_transparent conn config =
  let open Lwt_result_syntax in
  Sqlite.with_connection conn @@ fun db_conn ->
  let* _msg =
    Sqlite.Db.find db_conn enable_transparent_req (config_to_json config)
  in
  (* Replace default triggers with inline-compressing versions *)
  let* columns, compressed = fetch_table_info db_conn ~table:config.table in
  let* () =
    replace_insert_trigger db_conn ~table:config.table ~columns ~compressed
  in
  replace_update_triggers db_conn ~table:config.table ~columns ~compressed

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

let has_dict_req =
  Sqlite.Request.(Caqti_type.string ->! Caqti_type.bool) ~name:"zstd_has_dict"
  @@ {sql|SELECT EXISTS (SELECT 1 FROM _zstd_dicts WHERE chooser_key = ?)|sql}

let has_dict conn ~chooser_key =
  Sqlite.with_connection conn @@ fun conn ->
  Sqlite.Db.find conn has_dict_req chooser_key

let all_dicts_trained conn =
  let open Lwt_result_syntax in
  let* configs = get_configs conn in
  List.for_all_es
    (fun (config : transparent_config) ->
      match config.dict_chooser with
      | No_dict ->
          (* No_dict: always available (id=-1). *)
          return_true
      | Custom_chooser _ ->
          (* Custom_chooser: not supported for inline compression. *)
          return_false
      | Global_dict -> has_dict conn ~chooser_key:"a"
      | Shared_dict chooser_key -> has_dict conn ~chooser_key)
    configs
