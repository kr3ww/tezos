(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Mandate C.multi-staker — QCheck2 bakeoff variant using the 12-way
    [decode_step_multi] decoder. *)

let () = Coverage_probe.force_enable ()

let budget_s =
  if Array.length Sys.argv > 1 then float_of_string Sys.argv.(1) else 60.0

let step_budget =
  if Array.length Sys.argv > 2 then int_of_string Sys.argv.(2) else 15

let () = Random.self_init ()

let rng = Random.State.make_self_init ()

let next_codes n =
  let open QCheck2.Gen in
  let g = list_size (return n) (pair (int_bound 11) (int_bound 500_000_000)) in
  generate1 ~rand:rng g

let () =
  let _ =
    Bakeoff_stateful.run_budget
      ~tool:"QCheck2_multi"
      ~budget_s
      ~step_budget
      ~next_codes
      ~decode:Bakeoff_stateful.decode_step_multi
      ()
  in
  ()
