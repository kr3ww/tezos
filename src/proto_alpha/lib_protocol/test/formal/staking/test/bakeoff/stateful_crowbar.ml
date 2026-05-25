(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Level B bake-off — Crowbar driver (AFL-coverage-guided).

    Crowbar's natural mode is single-test-per-invocation: each AFL
    input triggers [add_test] once, the body runs the scenario, and
    the process exits.  This matches the fork-exec stability pattern
    that lifted the Monolith-AFL row to ≥ 98% stability — no
    persistent-mode state accumulation across iterations.

    Invocation (under afl-fuzz):
      [afl-fuzz -V <budget_s> -i <seeds_dir> -o <out_dir>
         -- stateful_crowbar.exe]

    Each scenario is exactly [step_budget = 50] (code, param) pairs;
    Crowbar consumes its byte budget via its [range] sampler. *)

let () = Coverage_probe.force_enable ()

let step_budget = 50

let pair_gen = Crowbar.pair (Crowbar.range 6) (Crowbar.range 500_000_000)

let rec fixed_list n gen =
  if n = 0 then Crowbar.const []
  else Crowbar.map [gen; fixed_list (n - 1) gen] (fun head tail -> head :: tail)

let codes_gen = fixed_list step_budget pair_gen

let () =
  Crowbar.add_test ~name:"stateful_conformance" [codes_gen] (fun codes ->
      (if
         not (Bakeoff_stateful.run_scenario Bakeoff_stateful.fixed_specs codes)
       then Crowbar.fail "scenario divergence") ;
      (* Exit after one test passes so afl-fuzz forks a fresh child for
         the next input.  Without this, Crowbar's default loop falls
         back to /dev/urandom and spins forever (no afl-fuzz visibility
         into the bytes it consumes). *)
      exit 0)
