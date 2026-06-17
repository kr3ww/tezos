(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Nomadic Labs. <contact@nomadic-labs.com>               *)
(*                                                                           *)
(*****************************************************************************)

(** Testing
    -------
    Component:    Lib_bees task workers
    Invocation:   dune exec test/test_bees_task_worker.exe
    Subject:      Unit tests for [Lib_bees] (task worker)
*)

open Mocked_worker
module Task_worker =
  Tezos_bees.Task_worker.Make
    (Bees_encoding)
    (Stderr_event.Make (Bees_encoding))

(* Run a test function of type [unit -> unit tzresult Lwt.t].
    The test body uses Eio internally (via Task_worker) and ends with
    [Lwt.return_ok ()].  We are already inside [Eio_main.run], so Eio
    operations complete synchronously; we then check the resolved Lwt state. *)

let acceptation_threshold = 0.1

let tztest label fn =
  Alcotest.test_case label `Quick (fun () ->
      match fn () |> Lwt.state with
      | Lwt.Return (Ok ()) -> ()
      | Lwt.Return (Error errs) ->
          let msg = String.concat "; " (List.map Printexc.to_string errs) in
          Alcotest.failf "test error: %s" msg
      | Lwt.Fail exn -> raise exn
      | Lwt.Sleep ->
          (* Should not happen: all Eio work is done synchronously *)
          Alcotest.fail "test returned a pending Lwt promise")

let tests_sleep =
  let test =
    tztest "sleep parallel" @@ fun () ->
    let n = 100 and duration = 0.1 in
    let inputs = List.init n (fun _ -> ()) in
    let t0 = Unix.gettimeofday () in
    let _results =
      Task_worker.launch_tasks_and_wait
        "sleep"
        (fun () -> Unix.sleepf duration)
        inputs
    in
    let elapsed = Unix.gettimeofday () -. t0 in
    Alcotest.(check bool)
      "parallel: elapsed ≈ duration * n / number_of_domains"
      true
      (elapsed
       -. duration *. float_of_int n
          /. float_of_int Task_worker.number_of_domains
      <= acceptation_threshold) ;
    Lwt.return_ok ()
  in
  ("Sleep parallel", [test])

let tests_fibonacci =
  let test_fibonacci domains =
    let fib () =
      let rec fib n = if n <= 1 then n else fib (n - 1) + fib (n - 2) in
      let input = Stdlib.List.init 5 (fun i -> i + 10) in
      let expected = List.map fib input in
      let output =
        Task_worker.Internal_test.launch_tasks_and_wait_domains
          "fib"
          fib
          input
          domains
      in
      let output = List.filter_map Result.to_option output in
      Assert.equal_list expected output ;
      Lwt.return_ok ()
    in
    let name = Printf.sprintf "Fibonacci[11;12;13;14;15] %d domains" domains in
    tztest name fib
  in
  ("Fibonacci", [test_fibonacci 1; test_fibonacci 2; test_fibonacci 3])

let tests_reuse =
  (* Check that the same task worker can be used with totally different tasks and types. *)
  let test =
    tztest "reuse" @@ fun () ->
    let int_input = 0 in
    let int_expected = succ int_input in
    let int_output =
      Task_worker.launch_task_and_wait "succ(int)" succ int_input
    in
    let str_input = "0" in
    let succ s = int_of_string s |> succ |> string_of_int in
    let str_expected = succ str_input in
    let str_output =
      Task_worker.launch_task_and_wait "succ(str)" succ str_input
    in
    let int_output = Eio.Promise.await int_output in
    let str_output = Eio.Promise.await str_output in
    Assert.equal (Ok int_expected) int_output ;
    Assert.equal (Ok str_expected) str_output ;
    Lwt.return_ok ()
  in
  ("Reuse a worker for a different kind of computation", [test])

let tests_on_completion_callback =
  let test =
    tztest "on_completion_handler" @@ fun () ->
    let r = ref 0 in
    let noop () = () in
    let _ = Task_worker.launch_task_and_wait "callback" noop () in
    Assert.equal !r 0 ;
    let on_completion () = incr r in
    let tasks = 2 in
    let _ =
      Task_worker.launch_tasks_and_wait
        ~on_completion
        "callback"
        noop
        (Stdlib.List.init tasks (fun _ -> ()))
    in
    Assert.equal !r tasks ;
    Lwt.return_ok ()
  in
  ("Run on_completion callback", [test])

let () =
  Eio_main.run @@ fun env ->
  Lwt_eio.with_event_loop ~clock:env#clock @@ fun _ ->
  Eio.Switch.run @@ fun sw ->
  Tezos_bees.Hive.set_default (Tezos_bees.Hive.create ~env ~switch:sw) ;
  Alcotest.run
    "Task worker"
    [tests_fibonacci; tests_reuse; tests_on_completion_callback; tests_sleep]
