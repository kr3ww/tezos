(* Minimal reproduction of the blueprints_follower tail-call optimization issue *)

open Lwt.Syntax

type message = Blueprint of int | Finalized of int

let counter = ref 0

let memory_samples = ref []

let measure_memory () =
  Gc.full_major () ;
  let stat = Gc.stat () in
  stat.Gc.live_words * (Sys.word_size / 8) / 1024

(* Sample memory every N iterations *)
let sample_interval = 5000

(* Version 1: BAD - wraps recursive call like current blueprints_follower *)
let rec stream_loop_bad msg_source =
  let* msg_opt = msg_source () in
  match msg_opt with
  | None -> Lwt.return_unit
  | Some data ->
      incr counter ;
      (* Sample memory periodically *)
      (if !counter mod sample_interval = 0 then
         let mem = measure_memory () in
         memory_samples := (!counter, mem) :: !memory_samples) ;
      (* Use real Opentelemetry_lwt.Trace.with_ - wraps recursion *)
      Opentelemetry_lwt.Trace.with_
        ~service_name:"blueprints_follower"
        (match data with
        | Blueprint _ -> "on_blueprint"
        | Finalized _ -> "on_finalized")
        (fun _scope ->
          match data with
          | Blueprint _ ->
              let* () = Lwt.pause () in
              (stream_loop_bad [@tailcall]) msg_source
          | Finalized _ ->
              let* () = Lwt.pause () in
              (stream_loop_bad [@tailcall]) msg_source)

(* Version 2: GOOD - with_ called in branches, completes before recursion *)
let rec stream_loop_good msg_source =
  let* msg_opt = msg_source () in
  match msg_opt with
  | None -> Lwt.return_unit
  | Some data -> (
      incr counter ;
      (* Sample memory periodically *)
      (if !counter mod sample_interval = 0 then
         let mem = measure_memory () in
         memory_samples := (!counter, mem) :: !memory_samples) ;
      match data with
      | Blueprint _ ->
          (* Telemetry wraps only processing, not recursive call *)
          let* () =
            Opentelemetry_lwt.Trace.with_
              ~service_name:"blueprints_follower"
              "on_blueprint"
              (fun _scope -> Lwt.pause ())
          in
          (stream_loop_good [@tailcall]) msg_source
      | Finalized _ ->
          let* () =
            Opentelemetry_lwt.Trace.with_
              ~service_name:"blueprints_follower"
              "on_finalized"
              (fun _scope -> Lwt.pause ())
          in
          (stream_loop_good [@tailcall]) msg_source)

(* Version 3: BASELINE - no telemetry *)
let rec stream_loop_baseline msg_source =
  let* msg_opt = msg_source () in
  match msg_opt with
  | None -> Lwt.return_unit
  | Some data -> (
      incr counter ;
      (* Sample memory periodically *)
      (if !counter mod sample_interval = 0 then
         let mem = measure_memory () in
         memory_samples := (!counter, mem) :: !memory_samples) ;
      match data with
      | Blueprint _ ->
          let* () = Lwt.pause () in
          (stream_loop_baseline [@tailcall]) msg_source
      | Finalized _ ->
          let* () = Lwt.pause () in
          (stream_loop_baseline [@tailcall]) msg_source)

let make_message_source max_messages =
  let count = ref 0 in
  fun () ->
    if !count >= max_messages then Lwt.return_none
    else (
      incr count ;
      let msg =
        if !count mod 2 = 0 then Blueprint !count else Finalized !count
      in
      Lwt.return_some msg)

let analyze_memory_samples samples =
  let samples = List.rev samples in
  if List.length samples < 2 then
    Printf.printf "  Not enough samples to analyze\n"
  else
    let first_iter, first_mem = List.hd samples in
    let last_iter, last_mem = List.hd (List.rev samples) in
    let growth = last_mem - first_mem in
    let iterations = last_iter - first_iter in
    Printf.printf "  Memory samples: %d\n" (List.length samples) ;
    Printf.printf "  First sample:   iter %d, %d KB\n" first_iter first_mem ;
    Printf.printf "  Last sample:    iter %d, %d KB\n" last_iter last_mem ;
    Printf.printf
      "  Total growth:   %d KB over %d iterations\n"
      growth
      iterations ;
    if iterations > 0 then
      Printf.printf
        "  Growth rate:    %.2f KB per 1000 iterations\n"
        (float_of_int growth /. float_of_int iterations *. 1000.0) ;

    Printf.printf "  Memory progression:\n" ;
    List.iter
      (fun (iter, mem) -> Printf.printf "    iter %7d: %6d KB\n" iter mem)
      samples

let run_test name loop_fn iterations =
  Printf.printf "\n=== Testing %s with %d iterations ===\n" name iterations ;
  counter := 0 ;
  memory_samples := [] ;

  let start_time = Unix.gettimeofday () in

  Lwt_main.run
    (let* () = loop_fn (make_message_source iterations) in
     Lwt.return_unit) ;

  let end_time = Unix.gettimeofday () in

  Printf.printf "Completed:        %d iterations\n" !counter ;
  Printf.printf "Time:             %.3f seconds\n" (end_time -. start_time) ;
  analyze_memory_samples !memory_samples

let () =
  let iterations = [100_000; 500_000; 1_000_000] in

  Printf.printf "\n### BASELINE (no telemetry) ###\n" ;
  List.iter (fun n -> run_test "Baseline" stream_loop_baseline n) iterations ;

  Printf.printf "\n%s\n" (String.make 70 '=') ;
  Printf.printf
    "### BAD (current code - Opentelemetry_lwt.Trace.with_ wraps recursion) ###\n" ;

  List.iter
    (fun n -> run_test "BAD - with_ wraps recursion" stream_loop_bad n)
    iterations ;

  Printf.printf "\n%s\n" (String.make 70 '=') ;
  Printf.printf "### GOOD (proposed fix - with_ in branches) ###\n" ;

  List.iter
    (fun n ->
      run_test "GOOD - with_ completes before recursion" stream_loop_good n)
    iterations ;

  Printf.printf "\n%s\n" (String.make 70 '=')
