(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Phase-2 reproducer for the ChangeDelegate → ExternalStake
    divergence latent-discovered during Mandate A.2.

    Component:  Protocol (staking) / formal conformance regression
    Reference:  JOURNAL.md session 13+; CONFORMANCE_POLICY.md §Phase 2
                (latent-divergence rule); COVERAGE_INSTRUCTIONS.md §A.2.
    Status:     CLOSED 2026-04-22 as (a') spec-extension.  Spec now
                tracks per-address delegation state via
                [stk_delegated_set : address list] (A.3 multi-staker,
                2026-04-22); [do_stake] external case guards on
                [caller ∈ stk_delegated_set].  Both sides now reject
                symmetrically.

    What this test pins.  After [Op.delegation staker None] removes
    the staker's delegation, a subsequent [Op.stake] from the same
    staker errors in proto (undelegated account cannot freeze
    deposits into a delegate's pool).  The spec MATCHES this rejection
    since 2026-04-22: [do_stake] external case returns [None] when
    [caller ∉ stk_delegated_set].

    Historical note — this test was originally the Finding-6
    reproducer, asserting an ASYMMETRIC divergence (model Ok, proto
    Error).  Post-(a')-resolution the rejection is SYMMETRIC (both
    None/Error), and the test asserts the same "run does not complete
    Ok" outcome — the assertion logic is unchanged.  Going RED would
    mean either: (a) the spec's guard was silently lost, or (b)
    proto's undelegated-stake rejection was silently relaxed.
    Either requires investigation. *)

open Staking_machine

let scenario _env _sigma =
  [
    (* Ensure the staker has a non-trivial position before we undelegate. *)
    ExternalStake (0, 100_000_000);
    TickCycle;
    (* Undelegate — verified-faithful by
       test_staking_a2_change_delegate_conformance.ml. *)
    ChangeDelegate 0;
    (* The edge under test: can the staker stake again after being
       undelegated?  Spec permits, proto rejects. *)
    ExternalStake (0, 100_000_000);
  ]

let tc_a2_post_changedelegate_externalstake () =
  let specs = {baker_self_stake = 200_000_000; staker_amount = 100_000_000} in
  let ok_result =
    try
      match
        Lwt_main.run
          (let open Lwt_result_syntax in
           let* blk0, sigma0, env = build specs in
           let steps = scenario env sigma0 in
           let* _ = ValidationMachine.run env steps (blk0, sigma0) in
           return ())
      with
      | Ok () -> true
      | Error _ -> false
    with _exn -> false
  in
  if ok_result then
    Alcotest.fail
      "Post-ChangeDelegate ExternalStake edge: run completed Ok.  Either the \
       claim about proto's undelegated-stake rejection is wrong (A.2 can \
       safely be added to genopt_step) or the edge has silently regressed.  \
       Investigate before marking the Finding resolved."

let () =
  Alcotest.run
    "staking-regressions"
    [
      ( "a2_post_changedelegate_externalstake",
        [
          Alcotest.test_case
            "ChangeDelegate → ExternalStake — expected divergence"
            `Quick
            tc_a2_post_changedelegate_externalstake;
        ] );
    ]
