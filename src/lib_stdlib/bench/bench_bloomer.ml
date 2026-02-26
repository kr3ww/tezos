(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(* Benchmark for Bloomer.countdown optimization:
   Compares combined decrement_cell_unsafe (single byte read/write pass)
   vs separate peek + poke (double byte traversal).

   Also benchmarks fill_percentage and life_expectancy_histogram which
   now use peek_unsafe instead of peek.

   Run: dune exec src/lib_stdlib/bench/bench_bloomer.exe *)

let hash x = Bytes.of_string (Digest.string x)

let create_and_fill ~index_bits ~hashes ~countdown_bits ~n_elements =
  let b =
    Tezos_stdlib.Bloomer.create ~hash ~hashes ~index_bits ~countdown_bits
  in
  for i = 0 to n_elements - 1 do
    Tezos_stdlib.Bloomer.add b (string_of_int i)
  done ;
  b

let bench_countdown name bloomer iterations =
  (* warmup *)
  let _ =
    create_and_fill ~index_bits:10 ~hashes:3 ~countdown_bits:3 ~n_elements:100
  in
  let t0 = Unix.gettimeofday () in
  for _ = 1 to iterations do
    Tezos_stdlib.Bloomer.countdown bloomer
  done ;
  let dt = Unix.gettimeofday () -. t0 in
  let us_per_op = dt /. float iterations *. 1e6 in
  Printf.printf
    "  %-50s  %10.1f us/op  (%d iters in %.3fs)\n"
    name
    us_per_op
    iterations
    dt

let bench_fill name bloomer iterations =
  let t0 = Unix.gettimeofday () in
  for _ = 1 to iterations do
    ignore (Sys.opaque_identity (Tezos_stdlib.Bloomer.fill_percentage bloomer))
  done ;
  let dt = Unix.gettimeofday () -. t0 in
  let us_per_op = dt /. float iterations *. 1e6 in
  Printf.printf
    "  %-50s  %10.1f us/op  (%d iters in %.3fs)\n"
    name
    us_per_op
    iterations
    dt

let bench_histogram name bloomer iterations =
  let t0 = Unix.gettimeofday () in
  for _ = 1 to iterations do
    ignore
      (Sys.opaque_identity
         (Tezos_stdlib.Bloomer.life_expectancy_histogram bloomer))
  done ;
  let dt = Unix.gettimeofday () -. t0 in
  let us_per_op = dt /. float iterations *. 1e6 in
  Printf.printf
    "  %-50s  %10.1f us/op  (%d iters in %.3fs)\n"
    name
    us_per_op
    iterations
    dt

let () =
  Printf.printf "Bloomer benchmark\n" ;
  Printf.printf
    "===================================================================\n" ;
  (* Small filter: 2^12 = 4096 cells *)
  let small =
    create_and_fill ~index_bits:12 ~hashes:5 ~countdown_bits:4 ~n_elements:500
  in
  Printf.printf "\n--- Small filter (index_bits=12, 4096 cells) ---\n" ;
  bench_countdown "countdown (small)" small 5000 ;
  bench_fill "fill_percentage (small)" small 5000 ;
  bench_histogram "life_expectancy_histogram (small)" small 5000 ;
  (* Medium filter: 2^14 = 16384 cells *)
  let medium =
    create_and_fill ~index_bits:14 ~hashes:5 ~countdown_bits:4 ~n_elements:2000
  in
  Printf.printf "\n--- Medium filter (index_bits=14, 16384 cells) ---\n" ;
  bench_countdown "countdown (medium)" medium 2000 ;
  bench_fill "fill_percentage (medium)" medium 2000 ;
  bench_histogram "life_expectancy_histogram (medium)" medium 2000 ;
  (* Large filter: 2^16 = 65536 cells *)
  let large =
    create_and_fill ~index_bits:16 ~hashes:5 ~countdown_bits:4 ~n_elements:5000
  in
  Printf.printf "\n--- Large filter (index_bits=16, 65536 cells) ---\n" ;
  bench_countdown "countdown (large)" large 500 ;
  bench_fill "fill_percentage (large)" large 500 ;
  bench_histogram "life_expectancy_histogram (large)" large 500 ;
  Printf.printf
    "===================================================================\n"
