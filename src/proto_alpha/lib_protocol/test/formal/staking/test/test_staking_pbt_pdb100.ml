(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Mandate A.1 — stateful conformance at the [p_db = 100] boundary.

    Component:  Protocol (staking) / formal conformance
    Invocation:
      dune exec \
        src/proto_alpha/lib_protocol/test/formal/staking/test/\
test_staking_pbt_pdb100.exe

    Same body as [test_staking_pbt.ml] but bound to [params_pdb100]
    ([default_params] with [p_db = Pct.of_int 10000] = 100 % at 0.01%
    precision after Finding 7m closure, session 59) so that a single
    Denounce fully slashes the pool.  Makes Tier-1 fully-slashed edge
    states (UNCOVERED_EDGE_CASES.md §S2/S4/S5) reachable via the
    existing generator.

    - [staking_validation_conformance_pdb100] — 200 × 15 steps, uniform
      generator, [p_db = 100].
    - [staking_differential_biased_pdb100]    — 100 × 15 steps,
      boundary-biased generator, [p_db = 100].
    - [staking_differential_fixed_pdb100_*]   — 10 fixed scenarios with
      [p_db = 100].

    Assertions: strict integer equality on the three projections, after
    every step.  Any mismatch = spec-vs-proto divergence at the 100 %
    boundary — Finding template, stop, user-classify. *)

open Staking_machine
open Staking_generator
module Differential = Staking_differential

let extract_qcheck_tzresult p =
  match Lwt_main.run p with
  | Ok () -> true
  | Error err ->
      QCheck2.Test.fail_reportf
        "tzresult Error: %a"
        Error_monad.pp_print_trace
        err

(* =========================================================================
   Suite 1 — ValidationMachine conformance @ p_db=100 (200 × 15 steps)
   ========================================================================= *)

let gen_validation =
  let open QCheck2.Gen in
  let* specs = gen_specs in
  let env0 = make_sym_env ~params:params_pdb100 () in
  let sigma0 = init_sigma specs in
  let concrete_init_cycle =
    StakingModel.Cycle.of_int
      (test_constants.delegate_parameters_activation_delay + 1)
  in
  (* Stage A+C (2026-04-30): cycle is passed explicitly to [gen_steps]. *)
  let+ steps = gen_steps env0 concrete_init_cycle sigma0 15 in
  (specs, steps)

let test_validation_conformance =
  QCheck2.Test.make
    ~name:"staking_validation_conformance_pdb100"
    ~count:200
    ~print:(fun (specs, steps) ->
      Format.asprintf
        "baker=%d staker=%d steps=%a"
        specs.baker_self_stake
        specs.staker_amount
        pp_scenario
        steps)
    gen_validation
    (fun (specs, steps) ->
      extract_qcheck_tzresult
        (let open Lwt_result_syntax in
         let* blk0, sigma0, env =
           build
             ~params:params_pdb100
             ~test_constants:test_constants_pdb100
             specs
         in
         let* _ = ValidationMachine.run env steps (blk0, sigma0) in
         return ()))

(* =========================================================================
   Suite 2 — Boundary-biased conformance @ p_db=100 (100 × 15 steps)
   ========================================================================= *)

let gen_differential_validation =
  let open QCheck2.Gen in
  let* specs = gen_specs in
  let env0 = make_sym_env ~params:params_pdb100 () in
  let sigma0 = init_sigma specs in
  let concrete_init_cycle =
    StakingModel.Cycle.of_int
      (test_constants.delegate_parameters_activation_delay + 1)
  in
  (* Stage A+C (2026-04-30): cycle threaded explicitly. *)
  let+ steps =
    Differential.gen_differential_steps env0 concrete_init_cycle sigma0 15
  in
  (specs, steps)

let test_differential_biased =
  QCheck2.Test.make
    ~name:"staking_differential_biased_pdb100"
    ~count:100
    ~print:(fun (specs, steps) ->
      Format.asprintf
        "baker=%d staker=%d steps=%a"
        specs.baker_self_stake
        specs.staker_amount
        pp_scenario
        steps)
    gen_differential_validation
    (fun (specs, steps) ->
      extract_qcheck_tzresult
        (let open Lwt_result_syntax in
         let* blk0, sigma0, env =
           build
             ~params:params_pdb100
             ~test_constants:test_constants_pdb100
             specs
         in
         let* _ = ValidationMachine.run env steps (blk0, sigma0) in
         return ()))

(* =========================================================================
   Suite 3 — Fixed scenarios @ p_db=100
   ========================================================================= *)

let run_fixed_scenario (name, build_scenario) =
  let open Lwt_result_syntax in
  let specs = {baker_self_stake = 500_000_000; staker_amount = 200_000_000} in
  let* blk0, n0, env =
    build ~params:params_pdb100 ~test_constants:test_constants_pdb100 specs
  in
  let steps = build_scenario env n0 in
  if steps = [] then (
    Format.eprintf "scenario %s: empty step list (skipped)@." name ;
    return ())
  else
    let* _ = ValidationMachine.run env steps (blk0, n0) in
    return ()

let test_differential_fixed_for (name, build_scenario) =
  QCheck2.Test.make
    ~name:("staking_differential_fixed_pdb100_" ^ name)
    ~count:1
    ~print:(fun () -> name)
    (QCheck2.Gen.return ())
    (fun () ->
      extract_qcheck_tzresult (run_fixed_scenario (name, build_scenario)))

(* =========================================================================
   Runner
   ========================================================================= *)

let () =
  let core_tests =
    List.map
      QCheck_alcotest.to_alcotest
      [test_validation_conformance; test_differential_biased]
  in
  let scenario_tests =
    List.map
      (fun s -> QCheck_alcotest.to_alcotest (test_differential_fixed_for s))
      Differential.all_scenarios
  in
  Alcotest.run "staking-pbt-pdb100" [("staking", core_tests @ scenario_tests)]
