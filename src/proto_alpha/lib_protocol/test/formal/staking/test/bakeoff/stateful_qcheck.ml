(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Level B bake-off — QCheck2 driver.
    Generates a list of (step_code, step_param) pairs of length
    [step_budget] using QCheck2.Gen; calls [Bakeoff_stateful.run_scenario]
    via [Bakeoff_stateful.run_budget].

    Budget seconds read from CLI arg 1 (default 60).
    Step budget per scenario from CLI arg 2 (default 15). *)

let () = Coverage_probe.force_enable ()

let budget_s =
  if Array.length Sys.argv > 1 then float_of_string Sys.argv.(1) else 60.0

let step_budget =
  if Array.length Sys.argv > 2 then int_of_string Sys.argv.(2) else 15

let () = Random.self_init ()

let rng = Random.State.make_self_init ()

let next_codes n =
  let open QCheck2.Gen in
  let g = list_size (return n) (pair (int_bound 5) (int_bound 500_000_000)) in
  generate1 ~rand:rng g

let () =
  let _ =
    Bakeoff_stateful.run_budget
      ~tool:"QCheck2"
      ~budget_s
      ~step_budget
      ~next_codes
      ()
  in
  ()
