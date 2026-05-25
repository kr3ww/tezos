(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Mandate C.1 — Level B bake-off variant targeting the fully-slashed
    edge tuple [(sf = 0, ts > 0)] in S2-T3 random walks.

    Changes versus [stateful_bam.ml]:
    - Builds with [params_pdb100] + [test_constants_pdb100] so a single
      Denounce slashes 100% of the baker's slashable deposit.
    - Uses [decode_step_c1] (7-way decoder including [DenounceCurrent]).
      [DenounceCurrent] dispatches the model against [sigma.stk_cycle]
      so proto's fresh fork-block evidence matches without divergence.

    Memory reference: "C.1 first attempt (Denounce-in-decoder at default
    p_db) degraded coverage; retry with A.1 fixture baked into a
    dedicated `_pdb100` variant" — this is the retry. *)

module P = Staking_machine

let () = Coverage_probe.force_enable ()

let budget_s =
  if Array.length Sys.argv > 1 then float_of_string Sys.argv.(1) else 60.0

let step_budget =
  if Array.length Sys.argv > 2 then int_of_string Sys.argv.(2) else 15

let gen_pair =
  let open Bam.Std in
  let open Syntax in
  let* code = int ~min:0 ~max:6 () in
  (* 7-way: 0..6 (inc. DenounceCurrent) *)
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
      ~tool:"bam_pdb100"
      ~budget_s
      ~step_budget
      ~next_codes
      ~params:P.params_pdb100
      ~test_constants:P.test_constants_pdb100
      ~decode:Bakeoff_stateful.decode_step_c1
      ()
  in
  ()
