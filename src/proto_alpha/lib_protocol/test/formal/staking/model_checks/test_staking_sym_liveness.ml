(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Model-only liveness check — SymbolicMachine never raises over 50 000
    scenarios of 20 steps.

    Component:  Protocol (staking) / formal model check
    Invocation:
      dune exec \
        src/proto_alpha/lib_protocol/test/formal/staking/\
model_checks/test_staking_sym_liveness.exe

    This is NOT a conformance test: it exercises only the extracted model,
    never [lib_protocol].  It lives in [model_checks/] per the policy in
    ../CONFORMANCE_POLICY.md.  Its sole purpose is to detect regressions
    where the generator produces inputs that trip a guard in
    [SymbolicMachine.apply_step] (historical Findings 2 & 3 class). *)

open Staking_generator

let test_sym_no_crash =
  QCheck2.Test.make
    ~name:"staking_sym_no_crash"
    ~count:50_000
    ~print:(fun (_, _, _, steps) -> print_scenario steps)
    (gen_symbolic_scenario ~size:20 ())
    (fun _ -> true)

let () =
  Alcotest.run
    "staking-sym-liveness"
    [("staking", [QCheck_alcotest.to_alcotest test_sym_no_crash])]
