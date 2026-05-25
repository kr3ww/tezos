(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Mandate C.5 — bam bakeoff variant with `baker_edge = E` (max)
    fixture.  Exercises the reward-split path where all external-
    staker reward goes to the baker's edge bucket, unlocking arithmetic
    paths in `shared_stake.ml`'s `pay_rewards` that stay dead under
    the default `e = 0` fixture. *)

module P = Staking_machine

let () = Coverage_probe.force_enable ()

let budget_s =
  if Array.length Sys.argv > 1 then float_of_string Sys.argv.(1) else 60.0

let step_budget =
  if Array.length Sys.argv > 2 then int_of_string Sys.argv.(2) else 15

let gen_pair =
  let open Bam.Std in
  let open Syntax in
  let* code = int ~min:0 ~max:5 () in
  let* param = int ~min:1 ~max:500_000_000 () in
  return (code, param)

let gen_list n =
  let open Bam.Std in
  let open Syntax in
  let rec loop acc k =
    if k = 0 then return (List.rev acc)
    else
      let* pair = gen_pair in
      loop (pair :: acc) (k - 1)
  in
  loop [] n

let next_codes n =
  let rng = Bam.Gen.Random.make_self_init () in
  let tree = Bam.Gen.run (gen_list n) rng in
  Bam.Tree.root tree

let () =
  let _ =
    Bakeoff_stateful.run_budget
      ~tool:"bam_edge_max"
      ~budget_s
      ~step_budget
      ~next_codes
      ~params:P.params_edge_max
      ()
  in
  ()
