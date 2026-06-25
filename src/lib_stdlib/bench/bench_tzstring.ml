(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(* Benchmark for TzString.has_prefix / remove_prefix optimization:
   Compares String.starts_with vs String.sub + (=) for prefix checking.

   Run: dune exec src/lib_stdlib/bench/bench_tzstring.exe *)

let iterations = 10_000_000

let bench name f =
  (* warmup *)
  for _ = 1 to iterations / 10 do
    ignore (Sys.opaque_identity (f ()))
  done ;
  let t0 = Unix.gettimeofday () in
  for _ = 1 to iterations do
    ignore (Sys.opaque_identity (f ()))
  done ;
  let dt = Unix.gettimeofday () -. t0 in
  let ns_per_op = dt /. float iterations *. 1e9 in
  Printf.printf
    "  %-50s  %8.2f ns/op  (%d iters in %.3fs)\n"
    name
    ns_per_op
    iterations
    dt

let short_prefix = "/chains"

let medium_prefix = "/chains/main/blocks/head"

let long_prefix = "/chains/main/blocks/head/context/contracts/tz1abcdefghij"

let short_match = "/chains/main/blocks"

let medium_match = "/chains/main/blocks/head/operations"

let long_match =
  "/chains/main/blocks/head/context/contracts/tz1abcdefghij/balance"

let no_match = "/network/peers/list"

let () =
  Printf.printf
    "TzString.has_prefix / remove_prefix benchmark (%d iterations)\n"
    iterations ;
  Printf.printf
    "===================================================================\n" ;
  Printf.printf "\n--- has_prefix (matching) ---\n" ;
  bench "has_prefix short (7-char prefix)" (fun () ->
      Tezos_stdlib.TzString.has_prefix ~prefix:short_prefix short_match) ;
  bench "has_prefix medium (24-char prefix)" (fun () ->
      Tezos_stdlib.TzString.has_prefix ~prefix:medium_prefix medium_match) ;
  bench "has_prefix long (54-char prefix)" (fun () ->
      Tezos_stdlib.TzString.has_prefix ~prefix:long_prefix long_match) ;
  Printf.printf "\n--- has_prefix (non-matching) ---\n" ;
  bench "has_prefix short miss" (fun () ->
      Tezos_stdlib.TzString.has_prefix ~prefix:short_prefix no_match) ;
  bench "has_prefix medium miss" (fun () ->
      Tezos_stdlib.TzString.has_prefix ~prefix:medium_prefix no_match) ;
  bench "has_prefix long miss (shorter string)" (fun () ->
      Tezos_stdlib.TzString.has_prefix ~prefix:long_prefix short_match) ;
  Printf.printf "\n--- remove_prefix (matching) ---\n" ;
  bench "remove_prefix short (7-char prefix)" (fun () ->
      Tezos_stdlib.TzString.remove_prefix ~prefix:short_prefix short_match) ;
  bench "remove_prefix medium (24-char prefix)" (fun () ->
      Tezos_stdlib.TzString.remove_prefix ~prefix:medium_prefix medium_match) ;
  bench "remove_prefix long (54-char prefix)" (fun () ->
      Tezos_stdlib.TzString.remove_prefix ~prefix:long_prefix long_match) ;
  Printf.printf "\n--- remove_prefix (non-matching) ---\n" ;
  bench "remove_prefix miss" (fun () ->
      Tezos_stdlib.TzString.remove_prefix ~prefix:medium_prefix no_match) ;
  Printf.printf
    "===================================================================\n"
