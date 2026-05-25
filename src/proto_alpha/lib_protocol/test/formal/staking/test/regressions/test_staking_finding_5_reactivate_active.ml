(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Regression fixture for Finding 5 — `do_reactivate` guard missing on
    active baker.

    Component:  Protocol (staking) / formal conformance regression
    Reference:  JOURNAL.md 2026-04-22 session 12; CONFORMANCE_POLICY.md
                §Phase 2; STATUS.md §"Known findings" → Finding 5.
    Status:     CLOSED 2026-04-22.  Classification (a) spec wrong:
                spec's [do_reactivate] was unconditionally [Some];
                proto's [set_self_delegate]
                ([delegate_storage.ml:142-148]) errors with
                [Active_delegate] on already-active delegates.  The
                spec was tightened with a guard
                [if negb (stk_deactivated sigma) then None ...] in the
                same commit that lands this regression.

    Why this regression exists.  Even though the spec now matches proto
    on this path, a future refactor could lose the guard silently.
    This test reproduces the REJECTION (both sides return Error /
    None) and fails loudly if the guard regresses.

    Scenario.  Call [Reactivate] on a freshly-built (hence active)
    baker.  Expected outcome: proto's [set_self_delegate] fails with
    [Active_delegate]; spec's [do_reactivate] returns [None]; the
    ValidationMachine scenario terminates with an Error.  The
    regression asserts that the run RESULT IS Error — an Ok result
    would mean the guard regressed. *)

open Staking_machine

let tc_finding_5 () =
  let specs = {baker_self_stake = 200_000_000; staker_amount = 100_000_000} in
  (* Two possible rejection paths — both are expected:
     (a) Proto's Op.delegation errors with [Active_delegate] →
         Lwt_result short-circuits → result = [Error _].
     (b) SymbolicMachine.apply_step calls [do_reactivate] which
         returns [None] under the new guard → SymbolicMachine
         raises [Failure "SymbolicMachine: Reactivate failed"] →
         exception propagates through [Lwt_main.run].
     Either is acceptable.  Only [Ok ()] would indicate the guard
     regressed. *)
  let ok_result =
    try
      match
        Lwt_main.run
          (let open Lwt_result_syntax in
           let* blk0, sigma0, env = build specs in
           let* _ = ValidationMachine.run env [Reactivate] (blk0, sigma0) in
           return ())
      with
      | Ok () -> true
      | Error _ -> false
    with _exn -> false
  in
  if ok_result then
    Alcotest.fail
      "Finding 5 regressed: Reactivate on an active baker returned Ok. Either \
       [do_reactivate]'s guard was lost or proto's [set_self_delegate] no \
       longer errors with [Active_delegate]. Either way, investigate before \
       unpinning this test."

let () =
  Alcotest.run
    "staking-regressions"
    [
      ( "finding_5_reactivate_active",
        [
          Alcotest.test_case
            "Finding 5 — Reactivate rejected on active baker"
            `Quick
            tc_finding_5;
        ] );
    ]
