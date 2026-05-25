(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Mandate C.2 — bam bakeoff variant with the cycle-boundary-biased
    10-way [decode_step_c2] decoder.  Default params (p_db=5), so the
    slashing-file coverage gains from C.1 are not in play here — the
    goal is to make cycle_phase transitions + stake-near-boundary
    domain tuples reachable in 15-step random walks.

    For a combined C.1 × C.2 measurement (cycle boundaries under a
    100 %-slash fixture), add a separate driver or run via
    [STAKING_DOMAIN_PROBE=... env-overridden parameters]. *)

module P = Staking_machine

let () = Coverage_probe.force_enable ()

let budget_s =
  if Array.length Sys.argv > 1 then float_of_string Sys.argv.(1) else 60.0

let step_budget =
  if Array.length Sys.argv > 2 then int_of_string Sys.argv.(2) else 15

let gen_pair =
  let open Bam.Std in
  let open Syntax in
  let* code = int ~min:0 ~max:9 () in
  (* 10-way *)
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
      ~tool:"bam_c2"
      ~budget_s
      ~step_budget
      ~next_codes
      ~decode:Bakeoff_stateful.decode_step_c2
      ()
  in
  let _ = P.n_stakers in
  (* silence unused module warning *)
  ()
