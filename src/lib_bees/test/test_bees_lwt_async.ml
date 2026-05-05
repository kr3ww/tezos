(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2025 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Testing
    -------
    Component:    Lib_bees async_lwt
    Invocation:   dune exec test/test_bees_lwt_async.exe
    Subject:      Unit tests for [Lib_bees] async_lwt promise processing
*)

open Mocked_worker

let test_async_lwt_promise_processing () =
  let open Result_syntax in
  (* Test that async_lwt processes promises.
     This test schedules multiple async Lwt tasks and verifies they all complete. *)
  let results = ref 0 in
  let num_tasks = 5 in
  let hive = Tezos_bees.Hive.get_default () in
  (* Schedule multiple Lwt tasks *)
  for _ = 1 to num_tasks do
    Tezos_bees.Hive.async_lwt hive (fun () ->
        incr results ;
        Lwt.return_unit)
  done ;
  (* Give the lwt scheduler time to process all tasks *)
  Eio.Time.sleep (Tezos_bees.Hive.clock hive) 1. ;
  if !results = num_tasks then return_unit
  else
    Alcotest.failf
      "async_lwt task results mismatch: got %d, expected %d"
      !results
      num_tasks

let tests_async_lwt =
  ( "Async Lwt",
    [
      Alcotest.test_case
        "Promise processing (eio handlers)"
        `Quick
        (fun () ->
          match test_async_lwt_promise_processing () with
          | Ok () -> ()
          | Error errs ->
              let msg =
                String.concat "; " (List.map Printexc.to_string errs)
              in
              Alcotest.failf "test error: %s" msg);
    ] )

let () =
  Eio_main.run @@ fun env ->
  Lwt_eio.with_event_loop ~clock:env#clock @@ fun _ ->
  Eio.Switch.run @@ fun sw ->
  Tezos_bees.Hive.set_default (Tezos_bees.Hive.create ~env ~switch:sw) ;
  Alcotest.run "Bees async_lwt" [tests_async_lwt]
