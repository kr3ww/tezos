(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Functori <contact@functori.com>              *)
(*                                                                           *)
(*****************************************************************************)

(** Synthetic WAL-truncate test for the SQLite compression migration.

    Creates a fresh data dir, opens an [Evm_store] in [Read_write] mode
    (no compression), inserts [--rows] synthetic transaction rows, then
    re-opens the store with compression enabled to trigger the migration.
    Reports DB / WAL / SHM sizes before, after the inserts, and after
    the migration.

    The per-batch [wal_checkpoint(TRUNCATE)] events emitted by the
    migration are visible in the standard event sink output (stderr by
    default).

    Usage:
      wal_test --rows N [--data-dir PATH] [--batch-size N] [--level N] \
               [--payload-size N] [--keep]
*)

open Evm_node_config
module Sqlite = Octez_sqlite.Sqlite
module Db = Sqlite.Db

(* ---------------------------- CLI parsing --------------------------------- *)

let rows_arg = ref 100_000

let data_dir_arg = ref ""

let batch_size_arg = ref 10_000

let compression_level_arg = ref 3

let payload_size_arg = ref 256

let keep_arg = ref false

let () =
  Arg.parse
    [
      ( "--rows",
        Arg.Set_int rows_arg,
        " Number of synthetic transactions to insert (default 100000)" );
      ( "--data-dir",
        Arg.Set_string data_dir_arg,
        " Data dir (default: fresh tmp dir under /tmp)" );
      ( "--batch-size",
        Arg.Set_int batch_size_arg,
        " Migration batch size (default 10000)" );
      ( "--level",
        Arg.Set_int compression_level_arg,
        " Zstd compression level 1-22 (default 3)" );
      ( "--payload-size",
        Arg.Set_int payload_size_arg,
        " Bytes of synthetic payload per BLOB column (default 256)" );
      ( "--keep",
        Arg.Set keep_arg,
        " Do not delete the temporary data dir on exit" );
    ]
    (fun anon -> raise (Arg.Bad ("unexpected positional arg: " ^ anon)))
    "Synthetic harness for the SQLite compression migration's WAL behavior"

(* --------------------------- Tiny utilities ------------------------------- *)

let log fmt = Format.printf (fmt ^^ "@.")

let file_size_opt path =
  try Some (Unix.LargeFile.stat path).st_size with Unix.Unix_error _ -> None

let pp_bytes fmt n =
  let v = Int64.to_float n in
  let units = [|"B"; "KiB"; "MiB"; "GiB"; "TiB"|] in
  let rec go i v =
    if i = Array.length units - 1 || v < 1024. then
      Format.fprintf fmt "%.2f %s" v units.(i)
    else go (i + 1) (v /. 1024.)
  in
  go 0 v

let pp_size_opt fmt = function
  | None -> Format.fprintf fmt "(absent)"
  | Some n -> pp_bytes fmt n

let report_sizes label data_dir =
  let p name = Filename.concat data_dir name in
  let db = file_size_opt (p "store.sqlite") in
  let wal = file_size_opt (p "store.sqlite-wal") in
  let shm = file_size_opt (p "store.sqlite-shm") in
  log
    "%-22s db=%a  wal=%a  shm=%a"
    label
    pp_size_opt
    db
    pp_size_opt
    wal
    pp_size_opt
    shm

(* ----------------------- Synthetic row generation ------------------------- *)

let make_payload size =
  (* A repeating pseudo-text payload — compressible enough to give
     realistic zstd ratios without spending wall time on a real RNG. *)
  let chars = "the quick brown fox jumps over the lazy dog 0123456789 " in
  let n = String.length chars in
  String.init size (fun i -> chars.[i mod n])

let synthetic_hash i =
  (* 32 distinct ASCII chars per row — guaranteed unique because the
     first half encodes the row index in hex. *)
  Printf.sprintf "h%031x" i

let synthetic_addr_from i = Printf.sprintf "%020x" (i mod (1 lsl 30))

let synthetic_addr_to i =
  if i mod 5 = 0 then None else Some (Printf.sprintf "%020x" (1 + (i mod 17)))

let synthetic_block_hash i = Printf.sprintf "b%031x" (i / 100)

(* ------------------------------ Inserts ---------------------------------- *)

let insert_request =
  Sqlite.Request.(
    Caqti_type.(
      t2 (t4 string int int string) (t4 string (option string) octets octets))
    ->. Caqti_type.unit)
    ~name:"wal_test_insert"
    ~table:"transactions"
  @@ {|INSERT INTO transactions
        (block_hash, block_number, index_, hash, from_, to_, receipt_fields, object_fields)
       VALUES (?, ?, ?, ?, ?, ?, ?, ?)|}

let insert_rows ~chunk_size store n =
  let open Lwt_result_syntax in
  let receipt_payload = make_payload !payload_size_arg in
  let object_payload = make_payload (max 1 (!payload_size_arg / 2)) in
  Sqlite.use store @@ fun conn ->
  let rec loop i =
    if i >= n then return_unit
    else
      let upper = min n (i + chunk_size) in
      let* () =
        Sqlite.with_transaction conn @@ fun conn ->
        Sqlite.with_connection conn @@ fun db_conn ->
        let rec batch j =
          if j >= upper then return_unit
          else
            let block_hash = synthetic_block_hash j in
            let hash = synthetic_hash j in
            let from_ = synthetic_addr_from j in
            let to_ = synthetic_addr_to j in
            let* () =
              Db.exec
                db_conn
                insert_request
                ( (block_hash, j / 100, j mod 100, hash),
                  (from_, to_, receipt_payload, object_payload) )
            in
            batch (j + 1)
        in
        batch i
      in
      if i / chunk_size mod 10 = 0 && i > 0 then
        log "  inserted %d / %d rows..." i n ;
      loop upper
  in
  loop 0

(* -------------------------------- Main ------------------------------------ *)

let make_data_dir () =
  if !data_dir_arg <> "" then (
    if not (Sys.file_exists !data_dir_arg) then Unix.mkdir !data_dir_arg 0o700 ;
    !data_dir_arg)
  else
    let tmp = Filename.temp_file "wal_test_" "" in
    Sys.remove tmp ;
    Unix.mkdir tmp 0o700 ;
    tmp

let cleanup data_dir =
  if not !keep_arg then (
    log "Cleaning up %s" data_dir ;
    let cmd = Printf.sprintf "rm -rf %s" (Filename.quote data_dir) in
    ignore (Sys.command cmd))
  else log "Keeping data dir: %s" data_dir

let run () =
  let open Lwt_result_syntax in
  let data_dir = make_data_dir () in
  log "Data dir: %s" data_dir ;
  log
    "Plan: insert %d rows (payload %d B), batch_size=%d, level=%d"
    !rows_arg
    !payload_size_arg
    !batch_size_arg
    !compression_level_arg ;
  report_sizes "before init:" data_dir ;
  let insert_started = Unix.gettimeofday () in
  let* () =
    let* uncompressed_store =
      Evm_node_lib_dev.Evm_store.init
        ~chain_family:Evm_node_lib_dev_encoding.L2_types.EVM
        ~data_dir
        ~perm:Sqlite.Read_write
        ()
    in
    let* () = insert_rows ~chunk_size:1000 uncompressed_store !rows_arg in
    let*! () = Sqlite.close uncompressed_store in
    return_unit
  in
  let insert_elapsed = Unix.gettimeofday () -. insert_started in
  log "Inserted %d rows in %.2fs" !rows_arg insert_elapsed ;
  report_sizes "after insert (closed):" data_dir ;
  log "Re-opening with compression — migration runs synchronously in init..." ;
  let cfg : Configuration.sqlite_compression_config =
    {compression_level = !compression_level_arg; batch_size = !batch_size_arg}
  in
  let migration_started = Unix.gettimeofday () in
  let* compressed_store =
    Evm_node_lib_dev.Evm_store.init
      ~sqlite_compression:cfg
      ~chain_family:Evm_node_lib_dev_encoding.L2_types.EVM
      ~data_dir
      ~perm:Sqlite.Read_write
      ()
  in
  let migration_elapsed = Unix.gettimeofday () -. migration_started in
  log "Migration + VACUUM completed in %.2fs" migration_elapsed ;
  report_sizes "after migration (open):" data_dir ;
  let*! () = Sqlite.close compressed_store in
  report_sizes "after close:" data_dir ;
  cleanup data_dir ;
  return_unit

(* Stderr event sink so the migration's per-batch
   [sqlite_compression_migration_wal_checkpoint] events (level Info)
   are visible while this binary runs. Default verbosity hides Info,
   so we force it on for the [evm_node.dev] section. *)
let init_event_sink () =
  let log_cfg =
    Tezos_base_unix.Logs_simple_config.create_cfg
      ~rules:"evm_node.dev -> info"
      ()
  in
  let config =
    Tezos_base_unix.Internal_event_unix.make_with_defaults ~log_cfg ()
  in
  Tezos_base_unix.Internal_event_unix.init ~config ()

let () =
  let main =
    let open Lwt_syntax in
    let* () = init_event_sink () in
    let* res = run () in
    match res with
    | Ok () -> Lwt.return 0
    | Error err ->
        Format.eprintf "Error: %a@." Error_monad.pp_print_trace err ;
        Lwt.return 1
  in
  let code = Lwt_main.run main in
  exit code
