(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Functori <contact@functori.com>              *)
(*                                                                           *)
(*****************************************************************************)

(** sqlite-zstd transparent compression benchmark.

    Opens an existing EVM node SQLite database, enables transparent zstd
    compression on the most impactful BLOB columns, runs incremental
    maintenance until completion, vacuums, and reports per-step statistics
    plus a final summary.

    Usage:
      bench.exe --db /path/to/evm-node.sqlite [--level 19] [--csv out.csv] [-d 1.0]

    WARNING: modifies the database in-place — work on a copy!
*)

(* ───────────────────────────── CLI parsing ──────────────────────────────── *)

let db_path_arg = ref ""

let compression_level = ref 19

let csv_path = ref "compression_bench.csv"

let step_duration_arg = ref None

let bench_reads_arg = ref 0

let col_stats_arg = ref true

let no_dict_arg = ref false

let () =
  Arg.parse
    [
      ("--db", Arg.Set_string db_path_arg, " Path to the SQLite database file");
      ( "--level",
        Arg.Set_int compression_level,
        " Zstd compression level 1-19 (default: 19)" );
      ( "--csv",
        Arg.Set_string csv_path,
        " Output CSV file (default: compression_bench.csv)" );
      ( "-d",
        Arg.Float (fun f -> step_duration_arg := Some f),
        " Step duration in seconds (default: run to completion)" );
      ( "--bench-reads",
        Arg.Set_int bench_reads_arg,
        " Number of random read queries per RPC type (default: 0 = skip)" );
      ( "--no-col-stats",
        Arg.Clear col_stats_arg,
        " Skip per-column size queries (expensive on large DBs)" );
      ( "--no-dict",
        Arg.Set no_dict_arg,
        " Compress without dictionary (faster, skips training phase)" );
    ]
    (fun _ -> ())
    "bench.exe --db PATH [--level N] [--csv PATH] [-d SECONDS] [--bench-reads N]\n\
     Evaluate sqlite-zstd transparent compression on an EVM node database.\n\
     WARNING: modifies the database in-place — use a copy!" ;
  if !db_path_arg = "" then (
    Printf.eprintf "Error: --db PATH is required\n" ;
    exit 1)

(* ───────────────────────── Utility functions ────────────────────────────── *)

let log fmt =
  let now = Unix.gettimeofday () in
  let tm = Unix.localtime now in
  let ms = int_of_float (Float.rem (now *. 1000.) 1000.) in
  Printf.printf
    "[%04d-%02d-%02d %02d:%02d:%02d.%03d] "
    (1900 + tm.tm_year)
    (1 + tm.tm_mon)
    tm.tm_mday
    tm.tm_hour
    tm.tm_min
    tm.tm_sec
    ms ;
  Printf.ksprintf
    (fun s ->
      print_string s ;
      flush stdout)
    fmt

let file_size path =
  try (Unix.stat path).Unix.st_size with Unix.Unix_error _ -> 0

let total_db_size path =
  file_size path + file_size (path ^ "-shm") + file_size (path ^ "-wal")

let bytes_to_mb b = float_of_int b /. 1_000_000.

let bytes_to_gb b = float_of_int b /. 1_000_000_000.

let get_rss_kb () =
  let pid = Unix.getpid () in
  let ic = Unix.open_process_in (Printf.sprintf "ps -o rss= -p %d" pid) in
  let rss = try int_of_string (String.trim (input_line ic)) with _ -> 0 in
  ignore (Unix.close_process_in ic) ;
  rss

(* ──────────────────── Latency statistics helpers ─────────────────────── *)

let percentile sorted_arr p =
  let n = Array.length sorted_arr in
  if n = 0 then 0.
  else
    let idx = Float.to_int (Float.round (float_of_int (n - 1) *. p)) in
    sorted_arr.(idx)

type latency_stats = {
  count : int;
  avg : float;
  p50 : float;
  p90 : float;
  p99 : float;
  min : float;
  max : float;
}

let compute_stats latencies =
  let arr = Array.of_list latencies in
  Array.sort Float.compare arr ;
  let n = Array.length arr in
  let sum = Array.fold_left ( +. ) 0. arr in
  {
    count = n;
    avg = sum /. float_of_int n;
    p50 = percentile arr 0.50;
    p90 = percentile arr 0.90;
    p99 = percentile arr 0.99;
    min = arr.(0);
    max = arr.(n - 1);
  }

(* ────────────────────── Database helper queries ────────────────────────── *)

let table_exists_req =
  Sqlite.Request.(Caqti_type.string ->! Caqti_type.bool)
  @@ "SELECT EXISTS (SELECT 1 FROM sqlite_master WHERE (type='table' OR \
      type='view') AND name=?)"

let table_exists conn name =
  Sqlite.with_connection conn @@ fun db ->
  Sqlite.Db.find db table_exists_req name

(** Query (uncompressed_bytes, compressed_bytes) for one target column.
    After [enable_transparent] the underlying table is [_<table>_zstd].
    [_<col>_dict] is NULL for uncompressed rows, non-NULL for compressed
    ones. *)
let col_stats_req ~zstd_table ~col ~dict_col =
  Sqlite.Request.(Caqti_type.unit ->! Caqti_type.(t2 int int)) ~oneshot:true
  @@ Printf.sprintf
       "SELECT COALESCE(SUM(CASE WHEN %s IS NULL     THEN LENGTH(CAST(%s AS \
        BLOB)) ELSE 0 END),0),COALESCE(SUM(CASE WHEN %s IS NOT NULL THEN \
        LENGTH(CAST(%s AS BLOB)) ELSE 0 END),0) FROM %s"
       dict_col
       col
       dict_col
       col
       zstd_table

let query_col_stats conn ~zstd_table ~col ~dict_col =
  Sqlite.with_connection conn @@ fun db ->
  Sqlite.Db.find db (col_stats_req ~zstd_table ~col ~dict_col) ()

let page_stats_req =
  Sqlite.Request.(Caqti_type.unit ->! Caqti_type.(t2 int int)) ~oneshot:true
  @@ "SELECT (SELECT * FROM pragma_page_count), (SELECT * FROM \
      pragma_page_size)"

let query_page_stats conn =
  Sqlite.with_connection conn @@ fun db -> Sqlite.Db.find db page_stats_req ()

(* ────────────────────────── Target definitions ─────────────────────────── *)

(** [(table, column)] pairs to compress.
    The sqlite-zstd naming convention yields:
    - underlying table: [_<table>_zstd]
    - dict marker column: [_<col>_dict]  (NULL = uncompressed) *)
let all_targets =
  [
    ("transactions", "receipt_fields");
    ("transactions", "object_fields");
    ("blocks", "block");
    ("blueprints", "payload");
  ]

let zstd_table_of table = Printf.sprintf "_%s_zstd" table

let dict_col_of col = Printf.sprintf "_%s_dict" col

(* ─────────────────────── Read benchmark queries ─────────────────────── *)

(** RPC-like queries we benchmark before/after compression. *)

let sample_block_levels_req n =
  Sqlite.Request.(Caqti_type.unit ->* Caqti_type.int) ~oneshot:true
  @@ Printf.sprintf "SELECT level FROM blocks ORDER BY RANDOM() LIMIT %d" n

let sample_tx_hashes_req n =
  Sqlite.Request.(Caqti_type.unit ->* Caqti_type.string) ~oneshot:true
  @@ Printf.sprintf "SELECT hash FROM transactions ORDER BY RANDOM() LIMIT %d" n

let sample_blueprint_ids_req n =
  Sqlite.Request.(Caqti_type.unit ->* Caqti_type.int) ~oneshot:true
  @@ Printf.sprintf "SELECT id FROM blueprints ORDER BY RANDOM() LIMIT %d" n

let get_block_req =
  Sqlite.Request.(Caqti_type.int ->? Caqti_type.octets) ~oneshot:true
  @@ "SELECT CAST(block AS BLOB) FROM blocks WHERE level = ?"

let get_receipt_req =
  Sqlite.Request.(Caqti_type.string ->? Caqti_type.octets) ~oneshot:true
  @@ "SELECT CAST(receipt_fields AS BLOB) FROM transactions WHERE hash = ?"

let get_object_req =
  Sqlite.Request.(Caqti_type.string ->? Caqti_type.octets) ~oneshot:true
  @@ "SELECT CAST(object_fields AS BLOB) FROM transactions WHERE hash = ?"

let get_block_receipts_req =
  Sqlite.Request.(Caqti_type.int ->* Caqti_type.octets) ~oneshot:true
  @@ "SELECT CAST(receipt_fields AS BLOB) FROM transactions WHERE block_number \
      = ?"

let get_blueprint_req =
  Sqlite.Request.(Caqti_type.int ->? Caqti_type.octets) ~oneshot:true
  @@ "SELECT CAST(payload AS BLOB) FROM blueprints WHERE id = ?"

type rpc_samples = {
  block_levels : int list;
  tx_hashes : string list;
  blueprint_ids : int list;
}

let sample_keys conn n =
  let open Lwt_result_syntax in
  Sqlite.with_connection conn @@ fun db ->
  let* block_levels =
    Sqlite.Db.collect_list db (sample_block_levels_req n) ()
  in
  let* tx_hashes = Sqlite.Db.collect_list db (sample_tx_hashes_req n) () in
  let* blueprint_ids =
    Sqlite.Db.collect_list db (sample_blueprint_ids_req n) ()
  in
  return {block_levels; tx_hashes; blueprint_ids}

let time_lwt_us f =
  let open Lwt_result_syntax in
  let t0 = Unix.gettimeofday () in
  let* _r = f () in
  let dt = (Unix.gettimeofday () -. t0) *. 1_000_000. in
  return dt

type rpc_bench_result = {
  get_block : latency_stats;
  get_receipt : latency_stats;
  get_object : latency_stats;
  get_block_receipts : latency_stats;
  get_blueprint : latency_stats;
}

let run_read_bench conn samples =
  let open Lwt_result_syntax in
  Sqlite.with_connection conn @@ fun db ->
  (* eth_getBlockByNumber *)
  let* get_block_lats =
    List.map_es
      (fun level ->
        time_lwt_us (fun () -> Sqlite.Db.find_opt db get_block_req level))
      samples.block_levels
  in
  (* eth_getTransactionReceipt *)
  let* get_receipt_lats =
    List.map_es
      (fun hash ->
        time_lwt_us (fun () -> Sqlite.Db.find_opt db get_receipt_req hash))
      samples.tx_hashes
  in
  (* eth_getTransactionByHash *)
  let* get_object_lats =
    List.map_es
      (fun hash ->
        time_lwt_us (fun () -> Sqlite.Db.find_opt db get_object_req hash))
      samples.tx_hashes
  in
  (* eth_getBlockReceipts *)
  let* get_block_receipts_lats =
    List.map_es
      (fun level ->
        time_lwt_us (fun () ->
            Sqlite.Db.collect_list db get_block_receipts_req level))
      samples.block_levels
  in
  (* blueprint fetch *)
  let* get_blueprint_lats =
    List.map_es
      (fun id ->
        time_lwt_us (fun () -> Sqlite.Db.find_opt db get_blueprint_req id))
      samples.blueprint_ids
  in
  return
    {
      get_block = compute_stats get_block_lats;
      get_receipt = compute_stats get_receipt_lats;
      get_object = compute_stats get_object_lats;
      get_block_receipts = compute_stats get_block_receipts_lats;
      get_blueprint = compute_stats get_blueprint_lats;
    }

let print_rpc_comparison ~before ~after =
  let header =
    Printf.sprintf
      "  %-25s %8s %8s %8s %8s %8s %8s %8s"
      "RPC"
      "avg(us)"
      "p50(us)"
      "p90(us)"
      "p99(us)"
      "min(us)"
      "max(us)"
      "overhead"
  in
  let sep = String.make (String.length header) '-' in
  let print_row name (b : latency_stats) (a : latency_stats) =
    let overhead =
      if b.avg > 0. then (a.avg -. b.avg) /. b.avg *. 100. else 0.
    in
    Printf.printf
      "  %-25s %8.0f %8.0f %8.0f %8.0f %8.0f %8.0f %+7.1f%%\n%!"
      name
      a.avg
      a.p50
      a.p90
      a.p99
      a.min
      a.max
      overhead
  in
  Printf.printf
    "\n  Read benchmark BEFORE compression (%d queries each):\n"
    before.get_block.count ;
  Printf.printf "%s\n" header ;
  Printf.printf "  %s\n" sep ;
  let print_before name (s : latency_stats) =
    Printf.printf
      "  %-25s %8.0f %8.0f %8.0f %8.0f %8.0f %8.0f\n%!"
      name
      s.avg
      s.p50
      s.p90
      s.p99
      s.min
      s.max
  in
  print_before "eth_getBlockByNumber" before.get_block ;
  print_before "eth_getTransactionReceipt" before.get_receipt ;
  print_before "eth_getTransactionByHash" before.get_object ;
  print_before "eth_getBlockReceipts" before.get_block_receipts ;
  print_before "get_blueprint" before.get_blueprint ;
  Printf.printf
    "\n  Read benchmark AFTER compression (with decompression overhead):\n" ;
  Printf.printf "%s\n" header ;
  Printf.printf "  %s\n" sep ;
  print_row "eth_getBlockByNumber" before.get_block after.get_block ;
  print_row "eth_getTransactionReceipt" before.get_receipt after.get_receipt ;
  print_row "eth_getTransactionByHash" before.get_object after.get_object ;
  print_row
    "eth_getBlockReceipts"
    before.get_block_receipts
    after.get_block_receipts ;
  print_row "get_blueprint" before.get_blueprint after.get_blueprint

(* ─────────────────────────────── Main ──────────────────────────────────── *)

let print_report_ref = ref (fun () -> ())

let run () =
  let open Lwt_result_syntax in
  let db_path = !db_path_arg in
  let level = !compression_level in
  let csv_out = !csv_path in
  let duration =
    match !step_duration_arg with
    | Some s -> Sqlite_zstd.Duration_seconds s
    | None -> Sqlite_zstd.Run_to_completion
  in

  Sqlite_zstd.Log.set_level Error ;

  (* 1. Initial file sizes — before opening the DB *)
  let size_before = total_db_size db_path in
  log
    "DB size before : %.2f GB  (db=%d  shm=%d  wal=%d bytes)\n"
    (bytes_to_gb size_before)
    (file_size db_path)
    (file_size (db_path ^ "-shm"))
    (file_size (db_path ^ "-wal")) ;

  (* 2. Sample keys and run "before" read benchmark on a fresh connection *)
  let bench_n = !bench_reads_arg in
  let* samples, before_bench =
    if bench_n > 0 then
      let* store0 =
        Sqlite.init
          ~path:db_path
          ~perm:Read_write
          ~register:Sqlite_zstd.register
          (fun _conn -> return_unit)
      in
      let* result =
        Sqlite.use store0 @@ fun conn ->
        log "\nSampling %d random keys for read benchmark...\n" bench_n ;
        let* samples = sample_keys conn bench_n in
        log
          "  sampled %d blocks, %d txs, %d blueprints\n"
          (List.length samples.block_levels)
          (List.length samples.tx_hashes)
          (List.length samples.blueprint_ids) ;
        log "Running read benchmark BEFORE compression...\n" ;
        let* before = run_read_bench conn samples in
        log "Done\n" ;
        return (samples, before)
      in
      let*! () = Sqlite.close store0 in
      let samples, before = result in
      return (Some samples, Some before)
    else return (None, None)
  in

  (* 3. Open the database for compression *)
  let* store =
    Sqlite.init
      ~path:db_path
      ~perm:Read_write
      ~register:Sqlite_zstd.register
      (fun _conn -> return_unit)
  in

  let step = ref 0 in
  let max_rss = ref 0 in
  let csv_rows = Buffer.create 4096 in
  let t_enable_time = ref 0. in
  let t_compress_time = ref 0. in
  let t_vacuum_time = ref 0. in
  let final_col_stats = ref [] in

  let print_report () =
    let size_after = total_db_size db_path in
    let reduction = size_before - size_after in
    let ratio_pct =
      if size_before > 0 then
        100. *. float_of_int reduction /. float_of_int size_before
      else 0.
    in
    let t_total = !t_enable_time +. !t_compress_time +. !t_vacuum_time in
    Printf.printf
      "\n\
       ┌────────────────────────────────────────────────────┐\n\
       │ sqlite-zstd compression benchmark                  │\n\
       ├────────────────────────────────────────────────────┤\n\
       │ Compression level  : %-29d │\n\
       │ Steps              : %-29d │\n\
       │ Max RSS            : %-24.1f MB   │\n\
       ├────────────────────────────────────────────────────┤\n\
       │ Enable time        : %-25.1fs    │\n\
       │ Compression time   : %-25.1fs    │\n\
       │ Vacuum time        : %-25.1fs    │\n\
       │ Total time         : %-25.1fs    │\n\
       ├────────────────────────────────────────────────────┤\n\
       │ DB size before     : %-24.2f GB   │\n\
       │ DB size after      : %-24.2f GB   │\n\
       │ Reduction          : %-17.2f GB (%2.1f%%)  │\n\
       └────────────────────────────────────────────────────┘\n\
       CSV written to: %s\n\
       %!"
      level
      !step
      (float_of_int !max_rss /. 1024.)
      !t_enable_time
      !t_compress_time
      !t_vacuum_time
      t_total
      (bytes_to_gb size_before)
      (bytes_to_gb size_after)
      (bytes_to_gb reduction)
      ratio_pct
      csv_out ;
    if !final_col_stats <> [] then (
      Printf.printf
        "\n  %-20s %-20s %10s %10s %7s\n%!"
        "Table"
        "Column"
        "Before"
        "After"
        "Ratio" ;
      Printf.printf "  %s\n%!" (String.make 69 '-') ;
      List.iter
        (fun (table, col, initial_bytes, compressed_bytes) ->
          let ratio =
            if initial_bytes > 0 then
              float_of_int compressed_bytes /. float_of_int initial_bytes
            else 0.
          in
          Printf.printf
            "  %-20s %-20s %9.2fM %9.2fM %6.2fx\n%!"
            table
            col
            (bytes_to_mb initial_bytes)
            (bytes_to_mb compressed_bytes)
            (if ratio > 0. then 1. /. ratio else 0.))
        !final_col_stats)
  in
  print_report_ref := print_report ;

  let* () =
    Sqlite.use store @@ fun conn ->
    let* _ =
      Sqlite.with_connection conn @@ fun db ->
      let req =
        Sqlite.Request.(Caqti_type.unit ->! Caqti_type.int) ~oneshot:true
        @@ "PRAGMA busy_timeout=2000"
      in
      Sqlite.Db.find db req ()
    in

    (* 4. Enable transparent compression on each existing target *)
    let t_enable_start = Unix.gettimeofday () in
    let* already_enabled = Sqlite_zstd.get_configs conn in
    let is_already_enabled table col =
      List.exists
        (fun (c : Sqlite_zstd.transparent_config) ->
          c.table = table && c.column = col)
        already_enabled
    in
    let* active_targets =
      List.filter_map_es
        (fun (table, col) ->
          let* exists = table_exists conn table in
          if not exists then (
            log "Skip   %-20s %-20s (table absent)\n" table col ;
            return_none)
          else if is_already_enabled table col then (
            let dict_chooser =
              if !no_dict_arg then Sqlite_zstd.No_dict
              else Sqlite_zstd.Global_dict
            in
            let* () =
              Sqlite_zstd.update_config
                conn
                ~table
                ~column:col
                ~compression_level:level
                ~dict_chooser
                ()
            in
            log
              "Already enabled %-14s %-20s (updated level=%d)\n"
              table
              col
              level ;
            return_some (table, col))
          else
            let config =
              Sqlite_zstd.
                {
                  table;
                  column = col;
                  compression_level = level;
                  dict_chooser = (if !no_dict_arg then No_dict else Global_dict);
                  incremental_compression_step_bytes = None;
                }
            in
            let* () = Sqlite_zstd.enable_transparent conn config in
            log "Enable %-20s %-20s (level=%d)\n" table col level ;
            return_some (table, col))
        all_targets
    in
    if active_targets = [] then
      failwith "No target tables found — is this an EVM node database?\n"
    else
      (* 4. Record initial sizes (all rows uncompressed at this point) *)
      let col_stats = !col_stats_arg in
      let* initial_per_target =
        List.map_es
          (fun (table, col) ->
            if col_stats then (
              let zstd_table = zstd_table_of table in
              let dict_col = dict_col_of col in
              let* unc, _ = query_col_stats conn ~zstd_table ~col ~dict_col in
              log
                "  %-20s %-20s : initial %.2f MB\n"
                table
                col
                (bytes_to_mb unc) ;
              return (table, col, unc))
            else return (table, col, 0))
          active_targets
      in
      let total_initial =
        List.fold_left (fun acc (_, _, b) -> acc + b) 0 initial_per_target
      in
      t_enable_time := Unix.gettimeofday () -. t_enable_start ;
      log "Enable time: %.1fs\n" !t_enable_time ;

      if col_stats then
        log
          "\nTotal initial BLOB data : %.2f GB\n\n"
          (bytes_to_gb total_initial)
      else log "\n" ;

      (* 5. Maintenance loop *)
      let t_compress_start = Unix.gettimeofday () in
      Buffer.add_string
        csv_rows
        "step,elapsed_s,step_time_s,rss_kb,db_pages_mb,uncompressed_bytes,compressed_bytes,bytes_saved,savings_pct\n" ;

      let duration_str =
        match duration with
        | Sqlite_zstd.Run_to_completion -> "run_to_completion"
        | Sqlite_zstd.Duration_seconds s -> Printf.sprintf "%.1fs" s
      in
      let rec loop () =
        log "incremental_maintenance(duration=%s, db_load=1.0)\n" duration_str ;
        let t0 = Unix.gettimeofday () in
        let* result =
          Sqlite_zstd.incremental_maintenance conn ~duration ~db_load:1.0
        in
        let step_time = Unix.gettimeofday () -. t0 in
        let elapsed = Unix.gettimeofday () -. t_compress_start in
        incr step ;

        let rss = get_rss_kb () in
        if rss > !max_rss then max_rss := rss ;

        let* page_count, page_size = query_page_stats conn in
        let db_pages_mb = float_of_int (page_count * page_size) /. 1_000_000. in

        let* unc_bytes, cmp_bytes, bytes_saved, savings_pct =
          if col_stats then
            let* unc_bytes, cmp_bytes =
              List.fold_left_es
                (fun (u, c) (table, col, _) ->
                  let zstd_table = zstd_table_of table in
                  let dict_col = dict_col_of col in
                  let* u', c' =
                    query_col_stats conn ~zstd_table ~col ~dict_col
                  in
                  return (u + u', c + c'))
                (0, 0)
                initial_per_target
            in
            let bytes_saved = total_initial - unc_bytes - cmp_bytes in
            let savings_pct =
              if total_initial > 0 then
                100. *. float_of_int bytes_saved /. float_of_int total_initial
              else 0.
            in
            return (unc_bytes, cmp_bytes, bytes_saved, savings_pct)
          else return (0, 0, 0, 0.)
        in

        if col_stats then
          log
            "Step %4d | %7.1fs (+%4.1fs) | RSS %5.1f MB | pages %7.1f MB | unc \
             %7.1f MB | cmp %7.1f MB | saved %7.1f MB (%.1f%%)\n"
            !step
            elapsed
            step_time
            (float_of_int rss /. 1024.)
            db_pages_mb
            (bytes_to_mb unc_bytes)
            (bytes_to_mb cmp_bytes)
            (bytes_to_mb bytes_saved)
            savings_pct
        else
          log
            "Step %4d | %7.1fs (+%4.1fs) | RSS %5.1f MB | pages %7.1f MB\n"
            !step
            elapsed
            step_time
            (float_of_int rss /. 1024.)
            db_pages_mb ;

        Buffer.add_string
          csv_rows
          (Printf.sprintf
             "%d,%.3f,%.3f,%d,%.3f,%d,%d,%d,%.2f\n"
             !step
             elapsed
             step_time
             rss
             db_pages_mb
             unc_bytes
             cmp_bytes
             bytes_saved
             savings_pct) ;

        let* () =
          let* progress = Sqlite_zstd.db_compression_progress conn in
          List.iter
            (fun ((table, col), pct) ->
              Printf.printf "  %-20s %-20s %3.0f%%\n%!" table col (pct *. 100.))
            progress ;
          return_unit
        in

        match result with Done -> return_unit | More_work_remains -> loop ()
      in
      let* () = loop () in
      t_compress_time := Unix.gettimeofday () -. t_compress_start ;
      log "Compression time: %.1fs\n" !t_compress_time ;

      (* 6. Final per-column stats *)
      let* fcs =
        if col_stats then
          List.map_es
            (fun (table, col, initial_bytes) ->
              let zstd_table = zstd_table_of table in
              let dict_col = dict_col_of col in
              let* _unc, cmp =
                query_col_stats conn ~zstd_table ~col ~dict_col
              in
              return (table, col, initial_bytes, cmp))
            initial_per_target
        else return []
      in
      final_col_stats := fcs ;

      (* 7. Vacuum into temp file and replace *)
      let t_vacuum_start = Unix.gettimeofday () in
      let vacuum_tmp = db_path ^ ".vacuum_tmp" in
      log "Running VACUUM INTO %s...\n" vacuum_tmp ;
      let* () = Sqlite.vacuum ~conn ~output_db_file:vacuum_tmp in
      log "VACUUM done\n" ;
      t_vacuum_time := Unix.gettimeofday () -. t_vacuum_start ;
      log "Vacuum time: %.1fs\n" !t_vacuum_time ;
      return_unit
  in
  let*! () = Sqlite.close store in

  (* 7b. Replace original DB with vacuumed copy *)
  let vacuum_tmp = db_path ^ ".vacuum_tmp" in
  if Sys.file_exists vacuum_tmp then (
    log "Replacing %s with vacuumed copy...\n" db_path ;
    (* Remove WAL/SHM from original *)
    (try Sys.remove (db_path ^ "-wal") with Sys_error _ -> ()) ;
    (try Sys.remove (db_path ^ "-shm") with Sys_error _ -> ()) ;
    Sys.rename vacuum_tmp db_path ;
    log "Done\n") ;

  (* 7c. Reopen DB and run "after" read benchmark on fresh connection *)
  let* after_bench =
    match samples with
    | None -> return_none
    | Some samples ->
        log "\nReopening DB for read benchmark AFTER compression...\n" ;
        let* store2 =
          Sqlite.init
            ~path:db_path
            ~perm:Read_write
            ~register:Sqlite_zstd.register
            (fun _conn -> return_unit)
        in
        let* result =
          Sqlite.use store2 @@ fun conn -> run_read_bench conn samples
        in
        log "Done\n" ;
        let*! () = Sqlite.close store2 in
        return_some result
  in

  (* 8. Write CSV *)
  let oc = open_out csv_out in
  output_string oc (Buffer.contents csv_rows) ;
  close_out oc ;

  (* 9. Report + read benchmark comparison *)
  print_report () ;
  (match (before_bench, after_bench) with
  | Some before, Some after -> print_rpc_comparison ~before ~after
  | _ -> ()) ;

  return_unit

let () =
  let result =
    try Lwt_main.run (run ())
    with exn ->
      Format.eprintf "\nException: %s\n%!" (Printexc.to_string exn) ;
      !print_report_ref () ;
      exit 1
  in
  !print_report_ref () ;
  match result with
  | Ok () -> ()
  | Error errs ->
      Format.eprintf "\nError: %a\n%!" pp_print_trace errs ;
      exit 1
