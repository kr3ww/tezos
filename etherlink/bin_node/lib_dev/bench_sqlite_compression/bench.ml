(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Functori <contact@functori.com>              *)
(*                                                                           *)
(*****************************************************************************)

(** Benchmark for the sqlite_zstd_ext-based compression migration.

    Opens an existing EVM node SQLite database, runs the one-shot
    compression migration (compress rows in the four target columns,
    then [VACUUM INTO] + rename), and reports:

    - per-table row counts and raw/compressed byte sizes
    - total migration wall-clock time
    - file size before and after the VACUUM
    - average read latency over a sample of random point-lookups per
      compressed column (when [--bench-reads N] is given)

    Results are written to a CSV file so runs can be diffed.

    Usage:
      bench.exe --db /path/to/evm-node.sqlite [--level 3] \
                [--csv out.csv] [--bench-reads N] [--batch-size 10000]

    WARNING: modifies the database in-place. Work on a copy. *)

open Evm_node_config
module Sqlite = Octez_sqlite.Sqlite

(* ---------------------------- CLI parsing --------------------------------- *)

let db_path_arg = ref ""

let compression_level_arg = ref 3

let csv_path_arg = ref "compression_bench.csv"

let bench_reads_arg = ref 0

let batch_size_arg = ref 10_000

let () =
  Arg.parse
    [
      ("--db", Arg.Set_string db_path_arg, " Path to the SQLite database file");
      ( "--level",
        Arg.Set_int compression_level_arg,
        " Zstd compression level 1-22 (default: 3)" );
      ( "--csv",
        Arg.Set_string csv_path_arg,
        " Output CSV file (default: compression_bench.csv)" );
      ( "--bench-reads",
        Arg.Set_int bench_reads_arg,
        " Number of random point-reads per compressed column (default: 0)" );
      ( "--batch-size",
        Arg.Set_int batch_size_arg,
        " Rows processed per migration batch (default: 10000)" );
    ]
    (fun _ -> ())
    "bench.exe --db PATH [options]\n\
     Benchmark the sqlite_zstd_ext compression migration on an EVM node DB.\n\
     WARNING: modifies the database in-place — use a copy!" ;
  if !db_path_arg = "" then (
    Printf.eprintf "Error: --db PATH is required\n" ;
    exit 1)

(* ----------------------------- Utilities ---------------------------------- *)

let log fmt =
  let now = Unix.gettimeofday () in
  let tm = Unix.localtime now in
  Printf.printf
    "[%02d:%02d:%02d] "
    tm.Unix.tm_hour
    tm.Unix.tm_min
    tm.Unix.tm_sec ;
  Printf.kfprintf (fun _ -> print_newline ()) stdout fmt

let file_size path =
  try (Unix.LargeFile.stat path).st_size with Unix.Unix_error _ -> 0L

let human_bytes ?(signed = false) n =
  let sign, v =
    if Int64.compare n 0L < 0 then ("-", Int64.to_float (Int64.neg n))
    else if signed && Int64.compare n 0L > 0 then ("+", Int64.to_float n)
    else ("", Int64.to_float n)
  in
  let units = [|"B"; "KiB"; "MiB"; "GiB"; "TiB"|] in
  let rec go i v =
    if i = Array.length units - 1 || v < 1024. then
      Printf.sprintf "%s%.2f %s" sign v units.(i)
    else go (i + 1) (v /. 1024.)
  in
  go 0 v

(* Reduction percentage from [before] to [after]. Positive = file shrank. *)
let reduction_percent ~before ~after =
  if Int64.compare before 0L <= 0 then 0.
  else
    let b = Int64.to_float before and a = Int64.to_float after in
    (b -. a) *. 100. /. b

(* ------------------------ Per-table statistics ---------------------------- *)

(* Hand-written Caqti requests to keep this benchmark self-contained and
   independent of the EVM store's Q module. *)

let count_requests =
  let open Sqlite.Request in
  [
    ( "blueprints",
      "payload",
      (Caqti_type.unit ->! Caqti_type.(t2 int int))
        "SELECT COUNT(*), COALESCE(SUM(length(payload)),0) FROM blueprints" );
    ( "blocks",
      "block",
      (Caqti_type.unit ->! Caqti_type.(t2 int int))
        "SELECT COUNT(*), COALESCE(SUM(length(block)),0) FROM blocks" );
    ( "transactions",
      "receipt_fields",
      (Caqti_type.unit ->! Caqti_type.(t2 int int))
        "SELECT COUNT(*), COALESCE(SUM(length(receipt_fields)),0) FROM \
         transactions" );
    ( "transactions",
      "object_fields",
      (Caqti_type.unit ->! Caqti_type.(t2 int int))
        "SELECT COUNT(*), COALESCE(SUM(length(object_fields)),0) FROM \
         transactions" );
  ]

let read_stats store =
  let open Lwt_result_syntax in
  List.map_es
    (fun (table, column, req) ->
      let* rows, bytes =
        Sqlite.use store @@ fun conn ->
        Sqlite.with_connection conn @@ fun db_conn ->
        Sqlite.Db.find db_conn req ()
      in
      return (table, column, rows, bytes))
    count_requests

(* --------------------------- Sample read latency -------------------------- *)

(* For each compressed column, issue [n] random point-reads via rowid and
   measure total wall-clock time. We read the zstd_decompress'd payload so the
   bench reflects the actual user-facing cost. *)

let sample_reads_for_table store ~table ~column n =
  let open Lwt_result_syntax in
  if n <= 0 then return (0, 0.)
  else
    let open Sqlite.Request in
    let max_rowid_req =
      (Caqti_type.unit ->! Caqti_type.int)
        (Printf.sprintf "SELECT COALESCE(MAX(rowid), 0) FROM %s" table)
    in
    let read_req =
      (Caqti_type.int ->? Caqti_type.octets)
        (Printf.sprintf
           "SELECT zstd_decompress(%s) FROM %s WHERE rowid = ?"
           column
           table)
    in
    let* max_rowid =
      Sqlite.use store @@ fun conn ->
      Sqlite.with_connection conn @@ fun db_conn ->
      Sqlite.Db.find db_conn max_rowid_req ()
    in
    if max_rowid <= 0 then return (0, 0.)
    else
      let started = Unix.gettimeofday () in
      let hit = ref 0 in
      let* () =
        let rec loop i =
          if i >= n then return_unit
          else
            let rowid = 1 + Random.int max_rowid in
            let* opt =
              Sqlite.use store @@ fun conn ->
              Sqlite.with_connection conn @@ fun db_conn ->
              Sqlite.Db.find_opt db_conn read_req rowid
            in
            (match opt with Some _ -> incr hit | None -> ()) ;
            loop (i + 1)
        in
        loop 0
      in
      return (!hit, Unix.gettimeofday () -. started)

(* -------------------------------- Main ------------------------------------ *)

let run () =
  let open Lwt_result_syntax in
  let path = !db_path_arg in
  log "Opening %s" path ;
  let size_before = file_size path in
  log "Initial DB size: %s" (human_bytes size_before) ;
  (* Data dir is the directory containing the sqlite file, with any suffix. *)
  let data_dir = Filename.dirname path in
  if Filename.basename path <> "store.sqlite" then
    log
      "Warning: file is not named 'store.sqlite' (got %s); Evm_store.init \
       expects that exact name in the data dir"
      (Filename.basename path) ;
  let cfg : Configuration.sqlite_compression_config =
    {compression_level = !compression_level_arg; batch_size = !batch_size_arg}
  in
  log "Gathering pre-migration stats..." ;
  (* Open the store uncompressed first so stats reflect the pre-migration DB. *)
  let* pre_store =
    Evm_node_lib_dev.Evm_store.init
      ~chain_family:Evm_node_lib_dev_encoding.L2_types.EVM
      ~data_dir
      ~perm:Sqlite.Read_write
      ()
  in
  let* pre_stats = read_stats pre_store in
  let*! () = Sqlite.close pre_store in
  List.iter
    (fun (table, column, rows, bytes) ->
      log
        "  before: %s.%s — %d rows, %s"
        table
        column
        rows
        (human_bytes (Int64.of_int bytes)))
    pre_stats ;
  log
    "Running compression migration (level=%d, batch=%d)..."
    !compression_level_arg
    !batch_size_arg ;
  let migration_started = Unix.gettimeofday () in
  let* store =
    Evm_node_lib_dev.Evm_store.init
      ~sqlite_compression:cfg
      ~chain_family:Evm_node_lib_dev_encoding.L2_types.EVM
      ~data_dir
      ~perm:Sqlite.Read_write
      ()
  in
  let migration_elapsed = Unix.gettimeofday () -. migration_started in
  log "Migration completed in %.2fs" migration_elapsed ;
  let size_after = file_size path in
  log
    "DB size after VACUUM: %s (was %s, saved %s, %.2f%% reduction)"
    (human_bytes size_after)
    (human_bytes size_before)
    (human_bytes ~signed:true (Int64.sub size_before size_after))
    (reduction_percent ~before:size_before ~after:size_after) ;
  log "Gathering post-migration stats..." ;
  let* post_stats = read_stats store in
  List.iter
    (fun (table, column, rows, bytes) ->
      log
        "  after:  %s.%s — %d rows, %s"
        table
        column
        rows
        (human_bytes (Int64.of_int bytes)))
    post_stats ;
  let* read_results =
    List.map_es
      (fun (table, column, _rows, _bytes) ->
        let* hit, elapsed =
          sample_reads_for_table store ~table ~column !bench_reads_arg
        in
        return (table, column, hit, elapsed))
      post_stats
  in
  List.iter
    (fun (table, column, hit, elapsed) ->
      if hit > 0 then
        log
          "  reads: %s.%s — %d successful reads in %.3fs (%.3f ms/row)"
          table
          column
          hit
          elapsed
          (elapsed *. 1000. /. float_of_int hit))
    read_results ;
  (* Write CSV. One row per (table, column), plus a header. *)
  let csv = !csv_path_arg in
  let oc = open_out csv in
  Printf.fprintf
    oc
    "table,column,rows,bytes_before,bytes_after,reads,reads_total_seconds\n" ;
  Stdlib.List.iter2
    (fun (table, column, rows, bytes_before) (_, _, _, bytes_after) ->
      let reads, reads_time =
        match
          List.find_opt
            (fun (t, c, _, _) -> t = table && c = column)
            read_results
        with
        | Some (_, _, hit, elapsed) -> (hit, elapsed)
        | None -> (0, 0.)
      in
      Printf.fprintf
        oc
        "%s,%s,%d,%d,%d,%d,%.6f\n"
        table
        column
        rows
        bytes_before
        bytes_after
        reads
        reads_time)
    pre_stats
    post_stats ;
  Printf.fprintf
    oc
    "# size_before=%Ld size_after=%Ld migration_seconds=%.3f level=%d\n"
    size_before
    size_after
    migration_elapsed
    !compression_level_arg ;
  close_out oc ;
  log "Wrote CSV to %s" csv ;
  let*! () = Sqlite.close store in
  return_unit

let () =
  match Lwt_main.run (run ()) with
  | Ok () -> ()
  | Error trace ->
      Format.eprintf "benchmark failed: %a@." Error_monad.pp_print_trace trace ;
      exit 1
