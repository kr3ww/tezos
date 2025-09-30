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

let rec fact x = if x <= 1 then 1 else x * fact (x - 1)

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
  let input = Stdlib.List.init 50_000 Fun.id in
  let now = Unix.gettimeofday () in
  let sys_now = Sys.time () in
  let expected = List.map fact input in
  let after = Unix.gettimeofday () in
  let sys_after = Sys.time () in
  let seq_elapsed_time = after -. now in
  let cpu_usage = 100. *. (sys_after -. sys_now) /. seq_elapsed_time in
  Log.info "seq map | %f seconds | %.1f%%" seq_elapsed_time cpu_usage ;
  let output = Tezos_bees.Swarm.map fact input in
  let now = Unix.gettimeofday () in
  let sys_now = Sys.time () in
  let par_elapsed_time = now -. after in
  let cpu_usage = 100. *. (sys_now -. sys_after) /. par_elapsed_time in
  Log.info "par map | %f seconds | %.1f%%" par_elapsed_time cpu_usage ;
  Log.info "speedup | %.1f" (seq_elapsed_time /. par_elapsed_time) ;
  let output = List.filter_map Result.to_option output in
  Assert.equal_list expected output ;
  return_unit

let test_reduce () =
  let open Result_syntax in
  let input = Stdlib.List.init 50_000 Fun.id in
  let now = Unix.gettimeofday () in
  let sys_now = Sys.time () in
  (* todo: aggregate signatures *)
  let slow_addition a b =
    ignore (fact 1000) ;
    a + b
  in
  let expected = List.fold_left slow_addition 0 input in
  let after = Unix.gettimeofday () in
  let sys_after = Sys.time () in
  let seq_elapsed_time = after -. now in
  let cpu_usage = 100. *. (sys_after -. sys_now) /. seq_elapsed_time in
  Log.info "seq reduce | %f seconds | %.1f%%" seq_elapsed_time cpu_usage ;
  let output = Tezos_bees.Swarm.reduce ~chunk_size:1000 slow_addition input in
  let* output = match output with Ok v -> v | Error _ -> assert false in
  let now = Unix.gettimeofday () in
  let sys_now = Sys.time () in
  let par_elapsed_time = now -. after in
  let cpu_usage = 100. *. (sys_now -. sys_after) /. par_elapsed_time in
  Log.info "par reduce | %f seconds | %.1f%%" par_elapsed_time cpu_usage ;
  Log.info "speedup | %.1f" (seq_elapsed_time /. par_elapsed_time) ;
  Assert.equal expected output ;
  return_unit

let test_mapreduce () =
  (* Combining Swarm.map and Swarm.reduce *)
  let open Result_syntax in
  let input = Stdlib.List.init 50_000 Fun.id in
  let slow_square x =
    ignore (fact 10000) ;
    x * x
  in
  let slow_addition a b =
    ignore (fact 10000) ;
    a + b
  in

  let now = Unix.gettimeofday () in
  let sys_now = Sys.time () in
  let expected =
    List.fold_left (fun acc x -> slow_addition acc @@ slow_square x) 0 input
  in
  let after = Unix.gettimeofday () in
  let sys_after = Sys.time () in
  let seq_elapsed_time = after -. now in
  let cpu_usage = 100. *. (sys_after -. sys_now) /. seq_elapsed_time in
  Log.info "seq mapreduce | %f seconds | %.1f%%" seq_elapsed_time cpu_usage ;
  let output =
    List.filter_map Result.to_option (Tezos_bees.Swarm.map slow_square input)
    |> Tezos_bees.Swarm.reduce ~chunk_size:1000 slow_addition
  in
  let* output = match output with Ok v -> v | Error _ -> assert false in
  let now = Unix.gettimeofday () in
  let sys_now = Sys.time () in
  let par_elapsed_time = now -. after in
  let cpu_usage = 100. *. (sys_now -. sys_after) /. par_elapsed_time in
  Log.info "par mapreduce | %f seconds | %.1f%%" par_elapsed_time cpu_usage ;
  Log.info "speedup | %.1f" (seq_elapsed_time /. par_elapsed_time) ;
  Assert.equal expected output ;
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
  List.iter (fun x -> Assert.assert_true "" @@ List.memq x input) result ;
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
  List.iter (fun x -> Assert.assert_true "" @@ List.memq x [2; 4]) result ;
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

let test_filter_large_list () =
  let open Result_syntax in
  let large_list = Stdlib.List.init 1_000_000 Fun.id in
  let result = Tezos_bees.Swarm.filter (fun x -> x mod 2 = 0) large_list in
  Assert.equal (List.length result) 500_000 ;
  return_unit

let test_filter_predicate_with_exceptions () =
  let open Result_syntax in
  let result =
    match
      let _ =
        Tezos_bees.Swarm.filter
          (fun x ->
            if x = 3 then Stdlib.failwith "triggered_error" else x mod 2 = 0)
          [1; 2; 3; 4; 5]
      in
      Alcotest.fail "Expected exception for predicate failure"
    with
    | exception Failure _ -> return_unit
    | _ -> Alcotest.fail "Unexpected exception raised"
  in
  result

let tztest label fn =
  Alcotest.test_case label `Quick @@ fun () ->
  match Lwt_unix.fork () with
  | 0 -> (
      (* FIXME: do we want to use [Tezos_base_unix.Event_loop.main_run_eio]?
         If so, the tests block at some point. *)
      match
        Tezos_base_unix.Event_loop.main_run ~eio:true @@ fun () ->
        Lwt_eio.run_eio fn
      with
      | Ok () -> exit 0
      | Error _ -> exit 1)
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
            "predicate with exceptions"
            test_filter_predicate_with_exceptions;
        ] );
    ]
