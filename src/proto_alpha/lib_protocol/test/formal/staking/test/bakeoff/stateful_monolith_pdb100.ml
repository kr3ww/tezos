(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Mandate C.1 variant — Monolith (random mode) driver at p_db=100
    with [DenounceCurrent] in the 7-way decoder.  Sibling of
    [stateful_bam_pdb100.ml] and [stateful_qcheck_pdb100.ml] so the
    C.1 coverage delta can be measured symmetrically across all three
    random-walk tools.  See BENCHMARKS.md §"Source-code coverage via
    bisect_ppx" and JOURNAL §26–27 for motivation. *)

open Monolith
module P = Staking_machine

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
      let code = Random.int 7 in
      (* 7-way: inc. DenounceCurrent *)
      let param = 1 + Random.int 500_000_000 in
      loop ((code, param) :: acc) (k - 1)
  in
  loop [] n

let _ = ignore (lt 1)

let () =
  let _ =
    Bakeoff_stateful.run_budget
      ~tool:"Monolith_pdb100"
      ~budget_s
      ~step_budget
      ~next_codes
      ~params:P.params_pdb100
      ~test_constants:P.test_constants_pdb100
      ~decode:Bakeoff_stateful.decode_step_c1
      ()
  in
  ()
