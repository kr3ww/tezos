(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(* Benchmark for Bounded_min_heap.remove_predicate optimization:
   Compares batch rebuild via Floyd's method (O(n)) vs iterative
   remove (O(k * log n) where k = number removed).

   Run: dune exec src/lib_stdlib/bench/bench_heap.exe *)

module Heap =
  Tezos_stdlib.Bounded_min_heap.Make
    (struct
      type t = int

      let equal = Int.equal

      let hash = Hashtbl.hash
    end)
    (struct
      type t = int * int

      let compare (p1, _) (p2, _) = Int.compare p1 p2

      let id (_, id) = id
    end)

let fill_heap size =
  let h = Heap.create size in
  for i = 0 to size - 1 do
    (* Spread priorities to avoid trivial patterns *)
    let priority = ((i * 7) + 13) mod (size * 2) in
    ignore (Heap.insert (priority, i) h)
  done ;
  h

let bench name f iterations =
  (* warmup *)
  for _ = 1 to 3 do
    ignore (Sys.opaque_identity (f ()))
  done ;
  let t0 = Unix.gettimeofday () in
  for _ = 1 to iterations do
    ignore (Sys.opaque_identity (f ()))
  done ;
  let dt = Unix.gettimeofday () -. t0 in
  let us_per_op = dt /. float iterations *. 1e6 in
  Printf.printf
    "  %-55s  %10.1f us/op  (%d iters in %.3fs)\n"
    name
    us_per_op
    iterations
    dt

let bench_remove_predicate size pct iterations =
  let threshold = int_of_float (float (size * 2) *. (1.0 -. pct)) in
  let name =
    Printf.sprintf
      "remove_predicate %d%% of %d elements"
      (int_of_float (pct *. 100.0))
      size
  in
  bench
    name
    (fun () ->
      let h = fill_heap size in
      let _removed = Heap.remove_predicate (fun (p, _) -> p >= threshold) h in
      Heap.length h)
    iterations

let () =
  Printf.printf "Bounded_min_heap.remove_predicate benchmark\n" ;
  Printf.printf
    "===================================================================\n" ;
  Printf.printf "\n--- Size 1000 ---\n" ;
  bench_remove_predicate 1000 0.10 5000 ;
  bench_remove_predicate 1000 0.25 5000 ;
  bench_remove_predicate 1000 0.50 5000 ;
  bench_remove_predicate 1000 0.75 5000 ;
  Printf.printf "\n--- Size 5000 ---\n" ;
  bench_remove_predicate 5000 0.10 1000 ;
  bench_remove_predicate 5000 0.25 1000 ;
  bench_remove_predicate 5000 0.50 1000 ;
  bench_remove_predicate 5000 0.75 1000 ;
  Printf.printf "\n--- Size 10000 ---\n" ;
  bench_remove_predicate 10000 0.10 500 ;
  bench_remove_predicate 10000 0.25 500 ;
  bench_remove_predicate 10000 0.50 500 ;
  bench_remove_predicate 10000 0.75 500 ;
  Printf.printf
    "===================================================================\n"
