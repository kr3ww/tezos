(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Benchmarking
    -------
    Component:    WASM PVM NDS host functions
    Invocation:   dune exec src/lib_scoru_wasm/bench/nds/octez_nds_benchmark.exe
    Subject:      Measure wall-clock cost of NDS Rust FFI operations to
                  calibrate tick-model constants in {!Host_funcs.Tick_model}.

    The benchmark measures:
    - [nds_access] baseline: flat FFI round-trip cost via empty read/write
    - Per-database CRUD: cost scaling with value size for read and write
    - Registry operations: resize, copy_database, move_database at various
      registry sizes
    - Hash computation: hash at various database sizes

    Output is CSV on stdout.  Redirect to a file for analysis.
*)

module Nds_memory = Octez_riscv_nds_memory

(** Convenience shim providing the flat [Registry.*] surface used below,
    backed by [Nds_memory.Normal.Registry] and [Nds_memory.Normal.Database]. *)
module Registry = struct
  let create () = Ok (Nds_memory.Normal.Registry.create ())

  let resize = Nds_memory.Normal.Registry.resize

  let exists t ~db ~key = Nds_memory.Normal.Database.exists t ~db_index:db ~key

  let set t ~db ~key ~value =
    Nds_memory.Normal.Database.set t ~db_index:db ~key ~value

  let read t ~db ~key ~offset ~len =
    Nds_memory.Normal.Database.read t ~db_index:db ~key ~offset ~len

  let write t ~db ~key ~offset ~value =
    Nds_memory.Normal.Database.write t ~db_index:db ~key ~offset ~value

  let delete t ~db ~key = Nds_memory.Normal.Database.delete t ~db_index:db ~key

  let hash t ~db = Nds_memory.Normal.Database.hash t ~db_index:db

  let registry_hash t = Nds_memory.Normal.Registry.hash t

  let copy_database = Nds_memory.Normal.Registry.copy_database

  let move_database = Nds_memory.Normal.Registry.move_database
end

(** [ok_exn r] extracts the [Ok] value or aborts the benchmark. *)
let ok_exn = function
  | Ok x -> x
  | Error errs ->
      Format.eprintf "Benchmark aborted: %a@." Error_monad.pp_print_trace errs ;
      exit 1

(** Number of iterations per micro-benchmark for statistical stability. *)
let iterations = 1000

(** [time_ns f] runs [f ()] and returns the elapsed wall-clock nanoseconds. *)
let time_ns f =
  let t0 = Mtime_clock.elapsed () in
  let _result = f () in
  let t1 = Mtime_clock.elapsed () in
  Int64.sub (Mtime.Span.to_uint64_ns t1) (Mtime.Span.to_uint64_ns t0)

(** [bench_repeat ~n f] runs [f] [n] times and returns the median
    wall-clock time in nanoseconds. *)
let bench_repeat ~n f =
  let samples = Array.init n (fun _i -> time_ns f) in
  Array.sort Int64.compare samples ;
  let median = samples.(n / 2) in
  median

(* -- CSV output helpers ---------------------------------------------------- *)

let csv_header () =
  Printf.printf "operation,param,param_value,median_ns,iterations\n"

(** [csv_row op param pval ns] prints one CSV data row. *)
let csv_row op param pval ns =
  Printf.printf "%s,%s,%d,%Ld,%d\n" op param pval ns iterations

(* -- Benchmark: nds_access baseline ---------------------------------------- *)

(** Measure the flat FFI round-trip cost by performing a minimal
    [exists] call on a key that does not exist.  This isolates the
    dispatch overhead from key/value size scaling. *)
let bench_nds_access () =
  let registry = ok_exn (Registry.create ()) in
  ok_exn (Registry.resize registry 1L) ;
  let key = Bytes.of_string "nonexistent" in
  let ns =
    bench_repeat ~n:iterations (fun () ->
        ignore (Registry.exists registry ~db:0L ~key))
  in
  csv_row "nds_access" "op" 0 ns

(* -- Benchmark: read scaling with value size ------------------------------- *)

(** Measure read cost at various value sizes (bytes). *)
let bench_read_scaling () =
  let registry = ok_exn (Registry.create ()) in
  ok_exn (Registry.resize registry 1L) ;
  let sizes = [0; 32; 128; 512; 1024; 4096; 16384; 65536] in
  List.iter
    (fun size ->
      let key = Bytes.of_string "bench_read_key" in
      let value = Bytes.make size '\x42' in
      ok_exn (Registry.set registry ~db:0L ~key ~value) ;
      let len = Int64.of_int size in
      let ns =
        bench_repeat ~n:iterations (fun () ->
            ignore (Registry.read registry ~db:0L ~key ~offset:0L ~len))
      in
      csv_row "nds_store_read" "value_bytes" size ns)
    sizes

(* -- Benchmark: write scaling with value size ------------------------------ *)

(** Measure write cost at various value sizes (bytes). *)
let bench_write_scaling () =
  let registry = ok_exn (Registry.create ()) in
  ok_exn (Registry.resize registry 1L) ;
  let sizes = [0; 32; 128; 512; 1024; 4096; 16384; 65536] in
  List.iter
    (fun size ->
      let key = Bytes.of_string "bench_write_key" in
      let value = Bytes.make size '\x42' in
      let ns =
        bench_repeat ~n:iterations (fun () ->
            ignore (Registry.write registry ~db:0L ~key ~offset:0L ~value))
      in
      csv_row "nds_store_write" "value_bytes" size ns)
    sizes

(* -- Benchmark: set scaling with value size -------------------------------- *)

(** Measure set cost at various value sizes (bytes). *)
let bench_set_scaling () =
  let registry = ok_exn (Registry.create ()) in
  ok_exn (Registry.resize registry 1L) ;
  let sizes = [0; 32; 128; 512; 1024; 4096; 16384; 65536] in
  List.iter
    (fun size ->
      let key = Bytes.of_string "bench_set_key" in
      let value = Bytes.make size '\x42' in
      let ns =
        bench_repeat ~n:iterations (fun () ->
            ignore (Registry.set registry ~db:0L ~key ~value))
      in
      csv_row "nds_store_set" "value_bytes" size ns)
    sizes

(* -- Benchmark: exists ----------------------------------------------------- *)

(** Measure exists cost for present and absent keys. *)
let bench_exists () =
  let registry = ok_exn (Registry.create ()) in
  ok_exn (Registry.resize registry 1L) ;
  let key_present = Bytes.of_string "present" in
  ok_exn
    (Registry.set registry ~db:0L ~key:key_present ~value:(Bytes.of_string "v")) ;
  let key_absent = Bytes.of_string "absent" in
  let ns_present =
    bench_repeat ~n:iterations (fun () ->
        ignore (Registry.exists registry ~db:0L ~key:key_present))
  in
  csv_row "nds_store_exists" "key_present" 1 ns_present ;
  let ns_absent =
    bench_repeat ~n:iterations (fun () ->
        ignore (Registry.exists registry ~db:0L ~key:key_absent))
  in
  csv_row "nds_store_exists" "key_present" 0 ns_absent

(* -- Benchmark: delete ----------------------------------------------------- *)

(** Measure delete cost (key is recreated each iteration). *)
let bench_delete () =
  let registry = ok_exn (Registry.create ()) in
  ok_exn (Registry.resize registry 1L) ;
  let key = Bytes.of_string "del_key" in
  let value = Bytes.of_string "del_value" in
  let ns =
    bench_repeat ~n:iterations (fun () ->
        ok_exn (Registry.set registry ~db:0L ~key ~value) ;
        ok_exn (Registry.delete registry ~db:0L ~key))
  in
  csv_row "nds_store_delete" "op" 0 ns

(* -- Benchmark: hash at various database sizes ----------------------------- *)

(** Measure database hash cost with varying number of entries. *)
let bench_hash_scaling () =
  let entry_counts = [0; 1; 10; 100; 1000] in
  List.iter
    (fun count ->
      let registry = ok_exn (Registry.create ()) in
      ok_exn (Registry.resize registry 1L) ;
      for i = 0 to count - 1 do
        let key = Bytes.of_string (Printf.sprintf "hash_key_%06d" i) in
        let value = Bytes.make 64 '\x42' in
        ok_exn (Registry.set registry ~db:0L ~key ~value)
      done ;
      let ns =
        bench_repeat ~n:iterations (fun () ->
            ignore (Registry.hash registry ~db:0L))
      in
      csv_row "nds_database_get_hash" "num_entries" count ns)
    entry_counts

(* -- Benchmark: registry hash ---------------------------------------------- *)

(** Measure registry-level hash cost at various registry sizes. *)
let bench_registry_hash () =
  let sizes = [1; 2; 4; 8; 16] in
  List.iter
    (fun sz ->
      let registry = ok_exn (Registry.create ()) in
      ok_exn (Registry.resize registry (Int64.of_int sz)) ;
      let ns =
        bench_repeat ~n:iterations (fun () ->
            ignore (Registry.registry_hash registry))
      in
      csv_row "nds_registry_get_hash" "num_databases" sz ns)
    sizes

(* -- Benchmark: resize ----------------------------------------------------- *)

(** Measure resize cost at various target sizes. *)
let bench_resize () =
  let sizes = [1; 2; 4; 8; 16; 32] in
  List.iter
    (fun sz ->
      let registry = ok_exn (Registry.create ()) in
      let ns =
        bench_repeat ~n:iterations (fun () ->
            ok_exn (Registry.resize registry (Int64.of_int sz)))
      in
      csv_row "nds_registry_resize" "target_size" sz ns)
    sizes

(* -- Benchmark: copy_database ---------------------------------------------- *)

(** Measure copy_database cost at various database sizes (number of entries). *)
let bench_copy () =
  let entry_counts = [0; 1; 10; 100; 1000] in
  List.iter
    (fun count ->
      let registry = ok_exn (Registry.create ()) in
      ok_exn (Registry.resize registry 2L) ;
      for i = 0 to count - 1 do
        let key = Bytes.of_string (Printf.sprintf "copy_key_%06d" i) in
        let value = Bytes.make 64 '\x42' in
        ok_exn (Registry.set registry ~db:0L ~key ~value)
      done ;
      let ns =
        bench_repeat ~n:iterations (fun () ->
            ignore (Registry.copy_database registry ~src:0L ~dst:1L))
      in
      csv_row "nds_registry_copy" "num_entries" count ns)
    entry_counts

(* -- Benchmark: move_database ---------------------------------------------- *)

(** Measure move_database cost (move from 0 to 1, then back). *)
let bench_move () =
  let entry_counts = [0; 1; 10; 100; 1000] in
  List.iter
    (fun count ->
      let registry = ok_exn (Registry.create ()) in
      ok_exn (Registry.resize registry 2L) ;
      for i = 0 to count - 1 do
        let key = Bytes.of_string (Printf.sprintf "move_key_%06d" i) in
        let value = Bytes.make 64 '\x42' in
        ok_exn (Registry.set registry ~db:0L ~key ~value)
      done ;
      let ns =
        bench_repeat ~n:iterations (fun () ->
            ok_exn (Registry.move_database registry ~src:0L ~dst:1L) ;
            ok_exn (Registry.move_database registry ~src:1L ~dst:0L))
      in
      csv_row "nds_registry_move" "num_entries" count ns)
    entry_counts

(* -- Main ------------------------------------------------------------------ *)

let () =
  Printf.eprintf
    "NDS FFI Benchmark — %d iterations per measurement\n%!"
    iterations ;
  csv_header () ;
  bench_nds_access () ;
  bench_read_scaling () ;
  bench_write_scaling () ;
  bench_set_scaling () ;
  bench_exists () ;
  bench_delete () ;
  bench_hash_scaling () ;
  bench_registry_hash () ;
  bench_resize () ;
  bench_copy () ;
  bench_move () ;
  Printf.eprintf "Done.\n%!"
