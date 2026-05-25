(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Mandate C.2 — Monolith (random) bakeoff variant with cycle-
    boundary-biased decoder. *)

open Monolith

let () = Coverage_probe.force_enable ()

let budget_s =
  if Array.length Sys.argv > 1 then float_of_string Sys.argv.(1) else 60.0

let step_budget =
  if Array.length Sys.argv > 2 then int_of_string Sys.argv.(2) else 15

let () = Random.self_init ()

let next_codes n =
  let rec loop acc k =
    if k = 0 then List.rev acc
    else
      let code = Random.int 10 in
      let param = 1 + Random.int 500_000_000 in
      loop ((code, param) :: acc) (k - 1)
  in
  loop [] n

let _ = ignore (lt 1)

let () =
  let _ =
    Bakeoff_stateful.run_budget
      ~tool:"Monolith_c2"
      ~budget_s
      ~step_budget
      ~next_codes
      ~decode:Bakeoff_stateful.decode_step_c2
      ()
  in
  ()
