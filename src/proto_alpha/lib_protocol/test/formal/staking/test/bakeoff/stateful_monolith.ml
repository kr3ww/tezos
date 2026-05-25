(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Level B bake-off — Monolith driver (random mode placeholder).

    Monolith's library is exclusively AFL-byte-stream driven: its
    [Gen.lt]/[Gen.le]/[Gen.int] primitives raise [OutOfInputData]
    unless invoked inside [Monolith.main] (which requires declared
    candidate-vs-reference primitives — not how our harness is
    structured).

    There is no native random mode for Monolith.  We therefore use
    stdlib [Random.int] as the byte source for this row.  The row
    stays in the matrix labelled "Monolith-tag" so the comparison
    against bam/QCheck2 random rows is visible, but the methodology
    section of the final write-up MUST disclose: this row is a stdlib
    Random sampler, not Monolith's PRNG.

    Monolith's coverage-guided behaviour is measured separately in
    the sibling [stateful_monolith_afl_forkexec] driver, which is the
    only configuration in this matrix that genuinely exercises
    Monolith's library design. *)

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
      let code = Random.int 6 in
      let param = 1 + Random.int 500_000_000 in
      loop ((code, param) :: acc) (k - 1)
  in
  loop [] n

(* Force-link Monolith into the binary so the row's library footprint
   matches the methodology disclosure (Monolith is on the linker line;
   stdlib Random is what actually runs).  [Gen.lt 1] is never
   evaluated — it's just a top-level type reference. *)
let _force_link_monolith : unit -> int = Gen.lt 1

let () =
  let _ =
    Bakeoff_stateful.run_budget
      ~tool:"Monolith"
      ~budget_s
      ~step_budget
      ~next_codes
      ()
  in
  ()
