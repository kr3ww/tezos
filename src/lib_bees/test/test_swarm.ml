(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Nomadic Labs. <contact@nomadic-labs.com>               *)
(*                                                                           *)
(*****************************************************************************)

(** Because our tests might be ran in the same process as other tests,
    we need to run our tests in a child process or next tests ran
    will fail if using [Unix.fork].
*)

(*
   Bench-friendly knobs
   ====================

   The heavier benchmarks honour the following environment variables. Default
   values are chosen so that CI still finishes quickly, while allowing local
   runs to dial things up for more visible speedups.

   - SWARM_BENCH_LIST_SIZE            (default: 20_000)
   - SWARM_BENCH_FACT_SMALL           (default: 400)
   - SWARM_BENCH_FACT_LARGE           (default: 800)
   - SWARM_BENCH_MAPREDUCE_SIZE       (default: 1_000)
   - SWARM_BENCH_BUSY_ITERS           (default: 10_000)
   - SWARM_BENCH_FILTER_SIZE          (default: 300_000)
   - SWARM_BENCH_EXPECT_SPEEDUP       (default: 0., set >0. to enforce)

   Example run with beefier parameters that requires at least a 1.5x speedup:

     SWARM_BENCH_MAPREDUCE_SIZE=20000 \
     SWARM_BENCH_BUSY_ITERS=200000 \
     SWARM_BENCH_EXPECT_SPEEDUP=1.5 \
     dune exec src/lib_bees/test/main.exe -- --file test_swarm.ml --info
*)

module Events = struct
  let section = ["test_swarm"]

  include Internal_event.Simple

  let request_received =
    declare_0
      ~section
      ~name:"request_received"
      ~msg:"request received"
      ~level:Notice
      ()

  let emit event param = Tezos_bees.Hive.async_lwt (fun () -> emit event param)
end

let emit = Events.(emit request_received)

let fact x =
  let rec loop acc n = if n <= 1 then acc else loop (acc * n) (n - 1) in
  loop 1 x

let env_int name default =
  match Sys.getenv_opt name with
  | None -> default
  | Some value -> ( try int_of_string value with Failure _ -> default )

let env_float name default =
  match Sys.getenv_opt name with
  | None -> default
  | Some value -> ( try float_of_string value with Failure _ -> default )

let gather_results label results =
  let rec aux acc = function
    | [] -> List.rev acc
    | Ok v :: tl -> aux (v :: acc) tl
    | Error _ :: _ -> Alcotest.fail label
  in
  aux [] results

let workload_input_size = env_int "SWARM_BENCH_LIST_SIZE" 20_000

let heavy_factorial_target = env_int "SWARM_BENCH_FACT_SMALL" 400

let heavier_factorial_target = env_int "SWARM_BENCH_FACT_LARGE" 800

let mapreduce_input_size = env_int "SWARM_BENCH_MAPREDUCE_SIZE" 1000

let busy_iterations = env_int "SWARM_BENCH_BUSY_ITERS" 10_000

let expected_speedup = env_float "SWARM_BENCH_EXPECT_SPEEDUP" 0.

let heavy_cpu_work x =
  let rec loop i acc =
    if i <= 0 then acc
    else
      let acc = (acc * 1_664_525 + 1_013_904_223) land 0x3FFFFFFF in
      loop (i - 1) acc
  in
  loop busy_iterations (x land 0x3FFFFFFF)

let test_to_chunks_empty_list () =
  let open Result_syntax in
  let result = Tezos_bees.Swarm.to_chunks ~ordered:true 3 [] in
  Assert.equal_list [] result ;
  return_unit

let test_to_chunks_small_list () =
  let open Result_syntax in
  let result = Tezos_bees.Swarm.to_chunks ~ordered:true 5 [1; 2; 3] in
  Assert.equal_list [[1; 2; 3]] result ;
  return_unit

let test_to_chunks_chunk_size_one () =
  let open Result_syntax in
  let result = Tezos_bees.Swarm.to_chunks ~ordered:true 1 [1; 2; 3] in
  Assert.equal_list [[1]; [2]; [3]] result ;
  return_unit

let test_to_chunks_large_list () =
  let open Result_syntax in
  let large_list = Stdlib.List.init 1_000_000 Fun.id in
  let result = Tezos_bees.Swarm.to_chunks ~ordered:true 100_000 large_list in
  Assert.equal (List.length result) 10 ;
  Assert.equal
    (List.length (Option.value ~default:[] @@ List.hd result))
    100_000 ;
  return_unit

let test_to_chunks_ordered_true () =
  let open Result_syntax in
  let result = Tezos_bees.Swarm.to_chunks ~ordered:true 2 [1; 2; 3; 4; 5] in
  Assert.equal_list [[1; 2]; [3; 4]; [5]] result ;
  return_unit

let test_to_chunks_ordered_false () =
  let open Result_syntax in
  let result = Tezos_bees.Swarm.to_chunks ~ordered:false 2 [1; 2; 3; 4; 5] in
  Assert.equal_list_list [[5]; [4; 3]; [2; 1]] result ;
  return_unit

let test_to_chunks_invalid_chunk_size () =
  let open Result_syntax in
  try
    let _ = Tezos_bees.Swarm.to_chunks ~ordered:true 0 [1; 2; 3] in
    Alcotest.fail "Expected exception for invalid chunk size"
  with
  | Invalid_argument msg ->
      if msg = "chunk_size must be greater than 0" then return_unit
      else Alcotest.fail "Unexpected exception message"
  | _ -> Alcotest.fail "Unexpected exception raised"

let test_map () =
  let open Result_syntax in
  let input = Stdlib.List.init workload_input_size Fun.id in
  let now = Unix.gettimeofday () in
  let sys_now = Sys.time () in
  let expected = List.map fact input in
  let after = Unix.gettimeofday () in
  let sys_after = Sys.time () in
  let seq_elapsed_time = after -. now in
  let cpu_usage = 100. *. (sys_after -. sys_now) /. seq_elapsed_time in
  Log.info "seq map | %f seconds | %.1f%%" seq_elapsed_time cpu_usage ;
  let par_start = Unix.gettimeofday () in
  let par_sys_start = Sys.time () in
  let output = Tezos_bees.Swarm.map fact input in
  let par_end = Unix.gettimeofday () in
  let par_sys_end = Sys.time () in
  let par_elapsed_time = par_end -. par_start in
  let cpu_usage = 100. *. (par_sys_end -. par_sys_start) /. par_elapsed_time in
  Log.info "par map | %f seconds | %.1f%%" par_elapsed_time cpu_usage ;
  Log.info "speedup | %.1f" (seq_elapsed_time /. par_elapsed_time) ;
  let output = List.filter_map Result.to_option output in
  Assert.equal_list expected output ;
  return_unit

let test_reduce () =
  let open Result_syntax in
  let input = Stdlib.List.init workload_input_size Fun.id in
  let now = Unix.gettimeofday () in
  let sys_now = Sys.time () in
  (* todo: aggregate signatures *)
  let slow_addition a b =
    ignore (fact heavy_factorial_target) ;
    a + b
  in
  let expected = List.fold_left slow_addition 0 input in
  let after = Unix.gettimeofday () in
  let sys_after = Sys.time () in
  let seq_elapsed_time = after -. now in
  let cpu_usage = 100. *. (sys_after -. sys_now) /. seq_elapsed_time in
  Log.info "seq reduce | %f seconds | %.1f%%" seq_elapsed_time cpu_usage ;
  let par_start = Unix.gettimeofday () in
  let par_sys_start = Sys.time () in
  let output = Tezos_bees.Swarm.reduce ~chunk_size:1000 slow_addition input in
  let* output = match output with Ok v -> v | Error _ -> assert false in
  let par_end = Unix.gettimeofday () in
  let par_sys_end = Sys.time () in
  let par_elapsed_time = par_end -. par_start in
  let cpu_usage = 100. *. (par_sys_end -. par_sys_start) /. par_elapsed_time in
  Log.info "par reduce | %f seconds | %.1f%%" par_elapsed_time cpu_usage ;
  Log.info "speedup | %.1f" (seq_elapsed_time /. par_elapsed_time) ;
  Assert.equal expected output ;
  return_unit

let test_reduce_non_commutative () =
  let open Result_syntax in
  let input = [1; 2; 3; 4] in
  let expected =
    match input with hd :: tl -> List.fold_left ( - ) hd tl | [] -> assert false
  in
  (match Tezos_bees.Swarm.reduce ~chunk_size:1 ( - ) input with
  | Error _ -> Alcotest.fail "reduce returned worker error"
  | Ok (Error _) -> Alcotest.fail "reduce returned empty-list error"
  | Ok (Ok value) -> Assert.equal expected value) ;
  return_unit

let test_mapreduce () =
  (* Combining Swarm.map and Swarm.reduce *)
  let open Result_syntax in
  let input = Stdlib.List.init mapreduce_input_size Fun.id in
  let heavy_map x = heavy_cpu_work (x + 1) in
  let heavy_reduce a b =
    let sum = a + b in
    ignore (heavy_cpu_work (sum land 0x3FFFFFFF)) ;
    sum
  in
  let seq_start = Unix.gettimeofday () in
  let expected =
    List.fold_left
      (fun acc x ->
        let mapped = heavy_map x in
        heavy_reduce acc mapped)
      0
      input
  in
  let seq_elapsed = Unix.gettimeofday () -. seq_start in
  let par_start = Unix.gettimeofday () in
  let mapped =
    Tezos_bees.Swarm.map heavy_map input |> gather_results "map produced error"
  in
  let reduced =
    Tezos_bees.Swarm.reduce
      ~chunk_size:(max 1 (Tezos_bees.Task_worker.number_of_domains * 4))
      heavy_reduce
      mapped
  in
  let* reduced =
    match reduced with
    | Ok result -> result
    | Error _ -> Alcotest.fail "reduce produced worker error"
  in
  let par_elapsed = Unix.gettimeofday () -. par_start in
  let speedup = seq_elapsed /. par_elapsed in
  Log.info "seq mapreduce | %f seconds" seq_elapsed ;
  Log.info "par mapreduce | %f seconds" par_elapsed ;
  Log.info "speedup | %.2f" speedup ;
  (if expected_speedup > 0. then
     if speedup < expected_speedup then
       Alcotest.failf
         "parallel mapreduce slower than expected: speedup %.2f < %.2f"
         speedup expected_speedup) ;
  Assert.equal expected reduced ;
  return_unit

let test_filter_empty_list () =
  let open Result_syntax in
  let result = Tezos_bees.Swarm.filter (fun _ -> true) [] in
  Assert.equal_list [] result ;
  return_unit

let test_filter_all_elements_pass () =
  let open Result_syntax in
  let input = [1; 2; 3; 4; 5] in
  let result = Tezos_bees.Swarm.filter (fun _ -> true) [1; 2; 3; 4; 5] in
  Assert.equal_list (List.sort compare input) (List.sort compare result) ;
  return_unit

let test_filter_no_elements_pass () =
  let open Result_syntax in
  let input = [1; 2; 3; 4; 5] in
  let result = Tezos_bees.Swarm.filter (fun _ -> false) input in
  (* result might be unordered, so we check for set equality *)
  Assert.equal_list [] result ;
  return_unit

let test_filter_mixed_elements () =
  let open Result_syntax in
  let result = Tezos_bees.Swarm.filter (fun x -> x mod 2 = 0) [1; 2; 3; 4; 5] in
  Assert.equal_list (List.sort compare [2; 4]) (List.sort compare result) ;
  return_unit

let test_filter_ordered_true () =
  let open Result_syntax in
  let result =
    Tezos_bees.Swarm.filter ~ordered:true (fun x -> x mod 2 = 0) [1; 2; 3; 4; 5]
  in
  Assert.equal_list [2; 4] result ;
  return_unit

let test_filter_ordered_false () =
  let open Result_syntax in
  let result =
    Tezos_bees.Swarm.filter
      ~ordered:false
      (fun x -> x mod 2 = 0)
      [1; 2; 3; 4; 5]
  in
  (* Order is not guaranteed, so we check for set equality *)
  Assert.equal_list (List.sort compare [2; 4]) (List.sort compare result) ;
  return_unit

let large_filter_input_size = env_int "SWARM_BENCH_FILTER_SIZE" 300_000

let test_filter_large_list () =
  let open Result_syntax in
  let large_list = Stdlib.List.init large_filter_input_size Fun.id in
  let result = Tezos_bees.Swarm.filter (fun x -> x mod 2 = 0) large_list in
  Assert.equal (List.length result) (large_filter_input_size / 2) ;
  return_unit

let test_filter_unordered_exception () =
  let predicate x =
    if x = 2 then Stdlib.failwith "boom" else true
  in
  Alcotest.check_raises
    "unordered filter should propagate predicate failure"
    (Failure "boom")
    (fun () -> ignore (Tezos_bees.Swarm.filter predicate [1; 2; 3])) ;
  let open Result_syntax in
  return_unit

let tztest label fn =
  Alcotest.test_case label `Quick @@ fun () ->
  match Lwt_unix.fork () with
  | 0 -> (
      (* FIXME: do we want to use [Tezos_base_unix.Event_loop.main_run_eio]?
         If so, the tests block at some point. *)
      let exit_code =
        Fun.protect
          ~finally:(fun () -> ())
          (fun () ->
            let worker () =
              let open Lwt.Syntax in
              Lwt.finalize
                (fun () ->
                  let+ res = Lwt_eio.run_eio fn in
                  fun ~process_name:_ -> res)
                (fun () ->
                  Tezos_bees.Task_worker.shutdown () ;
                  Lwt.return_unit)
            in
            match
              Tezos_base_unix.Event_loop.main_run
                ~process_name:label
                ~eio:true
                worker
            with
            | Ok () -> 0
            | Error _ -> 1)
      in
      exit exit_code)
  | pid -> (
      let _, status = Unix.waitpid [] pid in
      match status with
      | Unix.WEXITED 0 -> ()
      | _ ->
          let msg = Format.sprintf "Error in %s." label in
          raise (Alcotest.fail msg))

let () =
  Alcotest.run
    ~__FILE__
    "Swarm"
    [
      ( "to_chunks",
        [
          tztest "empty list" test_to_chunks_empty_list;
          tztest "small list" test_to_chunks_small_list;
          tztest "chunk size one" test_to_chunks_chunk_size_one;
          tztest "large list" test_to_chunks_large_list;
          tztest "ordered true" test_to_chunks_ordered_true;
          tztest "ordered false" test_to_chunks_ordered_false;
          tztest "invalid chunk size" test_to_chunks_invalid_chunk_size;
        ] );
      ( "test_swarm",
        [
          tztest "test_map" test_map;
          tztest "test_reduce" test_reduce;
          tztest "test_reduce non commutative" test_reduce_non_commutative;
          tztest "test_mapreduce" test_mapreduce;
        ] );
      ( "filter",
        [
          tztest "empty list" test_filter_empty_list;
          tztest "all elements pass" test_filter_all_elements_pass;
          tztest "no elements pass" test_filter_no_elements_pass;
          tztest "mixed elements" test_filter_mixed_elements;
          tztest "ordered true" test_filter_ordered_true;
          tztest "ordered false" test_filter_ordered_false;
          tztest "large list" test_filter_large_list;
          tztest
            "unordered predicate exception"
            test_filter_unordered_exception;
        ] );
    ]
