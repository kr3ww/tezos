(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Nomadic Labs. <contact@nomadic-labs.com>               *)
(*                                                                           *)
(*****************************************************************************)

(** Benchmarking
    -------
    Component:    Lib_bees task workers
    Invocation:   dune exec benchmark/bench_map_reduce.exe
    Subject:      Benchmark for [Lib_bees] (task worker)

    -------
    PC infos :
    -------
    CPU: Intel Core i7-9700K
    RAM: 32 GB
    OS: Ubuntu 20.04

*)

module Task_worker =
  Tezos_bees.Task_worker.Make
    (Bees_encoding)
    (Stderr_event.Make (Bees_encoding))

(* compares the execution time of a heavy computation on a single domain vs multiple domains *)

let reduce f init lst = List.fold_left f init lst

let data_size = 160

let computation_number = 10_000_000_00

(* intentionally performs heavy computation *)
let heavy_map x =
  let acc = ref 0 in
  for _ = 1 to computation_number do
    acc := !acc + x
  done ;
  !acc

let data = List.init data_size (fun i -> i + 1)

let () =
  Eio_main.run @@ fun env ->
  Lwt_eio.with_event_loop ~clock:env#clock @@ fun _ ->
  Eio.Switch.run @@ fun sw ->
  Tezos_bees.Hive.set_default (Tezos_bees.Hive.create ~env ~switch:sw) ;
  let t0 = Unix.gettimeofday () in
  (* basic version on a single domain *)
  let result =
    Task_worker.Internal_test.launch_tasks_and_wait_domains
      "heavy_map"
      heavy_map
      data
      1
    |> List.filter_map Result.to_option
    |> reduce ( + ) 0
  in
  let elapsed = Unix.gettimeofday () -. t0 in
  Printf.eprintf "1 domain  — résultat = %d  (%.3fs)\n" result elapsed ;
  Task_worker.shutdown () ;
  let t0 = Unix.gettimeofday () in
  (* split into chunks to divide the number of tasks by 4 *)
  let chunk_size = List.length data / 4 in
  let chunks =
    let rec aux i = function
      | [] -> []
      | lst ->
          let chunk = List.filteri (fun j _ -> j < chunk_size) lst in
          let rest = List.filteri (fun j _ -> j >= chunk_size) lst in
          chunk :: aux (i + 1) rest
    in
    aux 0 data
  in
  (* uses associativity of addition to perform the reduction in parallel *)
  let rec tree_reduce = function
    | [x] -> x
    | lst ->
        let pairs =
          let rec aux = function
            | a :: b :: rest -> (a, b) :: aux rest
            | [a] -> [(a, 0)]
            | [] -> []
          in
          aux lst
        in
        let reduced =
          Task_worker.Internal_test.launch_tasks_and_wait_domains
            "reduce"
            (fun (a, b) -> a + b)
            pairs
            4
          |> List.filter_map Result.to_option
        in
        tree_reduce reduced
  in
  (* parallel version on 4 cores *)
  let result =
    Task_worker.Internal_test.launch_tasks_and_wait_domains
      "chunk"
      (fun chunk -> List.fold_left (fun acc x -> acc + heavy_map x) 0 chunk)
      chunks
      4
    |> List.filter_map Result.to_option
    |> tree_reduce
  in
  let elapsed = Unix.gettimeofday () -. t0 in
  Printf.eprintf "4 domains — résultat = %d  (%.3fs)\n" result elapsed ;
  Task_worker.shutdown ()
