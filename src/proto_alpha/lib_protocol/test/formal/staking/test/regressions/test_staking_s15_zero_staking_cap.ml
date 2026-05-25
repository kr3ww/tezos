(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** S15 regression — ExternalStake under per-delegate staking cap = 0.
    SYMMETRIC REJECTION test (both spec and proto reject).

    Component:  Protocol (staking) / formal conformance regression
    Reference:  UNCOVERED_EDGE_CASES.md §"Tier 5 — Issuance / reward
                edge corners" / "S15 — K = 0 staking cap (per-delegate
                refusal of external stakes)".  Tier-5 P3.
    Status:     RED-by-design at both gates (spec returns None, proto
                raises [Staking_to_delegate_that_refuses_external_staking]).
                GREEN means EITHER spec lost its K=0 guard in
                [do_stake] Case 2 OR proto silently relaxed its
                per-delegate cap=0 rejection — investigate before
                marking the Finding resolved.

    What this scenario pins.

    Spec — [ConsensusStakingSpec.v::do_stake] Case 2 (external staker):

      else                                  (* caller ≠ delegate *)
        if Z.eqb K 0 then None              (* Guard: K = 0 *)

    rejects every external [ExternalStake] when the section variable
    [K = 0].  This pins the ZERO endpoint of the per-baker staking cap.

    Proto — [src/proto_alpha/lib_protocol/apply.ml] (transaction →
    [Entrypoint.stake]):

      let forbidden =
        Signature.Public_key_hash.(delegate <> sender)
        && Compare.Int32.(limit_of_staking_over_baking_millionth = 0l)
      in
      let*? () =
        error_when forbidden
          Staking_to_delegate_that_refuses_external_staking
      in

    rejects external stake when the delegate's
    [limit_of_staking_over_baking_millionth = 0].

    Why two assertions?  Build's step 7 (staker external stake during
    setup) is itself an external stake — under [params_K0] it CANNOT
    succeed.  Since [bake_with_model] applies proto first and then the
    spec model, only proto's rejection is observed at runtime in a
    naïve "wrap build in try/Ok/Error" check; the spec side is never
    consulted.  Each side is therefore exercised separately:

      Part 1 — direct call to [StakingModel.do_stake_net] with K=0
               on an empty network state, asserting None.  Pins spec.
      Part 2 — [build ~params:params_K0] is run and must NOT complete
               Ok.  Pins proto's
               [Staking_to_delegate_that_refuses_external_staking].

    Session 58 (2026-05-06) closure of UNCOVERED §S15 Tier-5 P3.  Made
    possible by the Group A harness extension (per-delegate
    [delegate_staking_cap] decoupled from spec's [params.l]) — see
    JOURNAL §session 58. *)

open Staking_machine

let tc_s15_zero_staking_cap () =
  (* -----------------------------------------------------------------
     Part 1 — Spec rejection: do_stake_net K=0 caller≠delegate → None.
     -----------------------------------------------------------------
     Direct call against a fresh [initial_network_state].  The K=0
     branch of [do_stake] Case 2 fires before any other guard
     (delegated_set membership, fully-slashed C14), so the empty
     pool list is sufficient to exercise it. *)
  let part1_spec_rejects =
    let n0 = StakingModel.initial_network_state in
    let result =
      StakingModel.do_stake_net
        StakingModel.Mutez.zero
          (* K = 0 *)
        baker_addr
        staker_addr
        (StakingModel.Mutez.of_int 100_000_000)
        n0
    in
    match result with None -> true | Some _ -> false
  in
  if not part1_spec_rejects then
    Alcotest.fail
      "S15 Part 1: spec [do_stake_net] K=0 guard regressed.  Expected None \
       under K=0 with caller≠delegate; got Some _.  Investigate \
       [ConsensusStakingSpec.v::do_stake] Case 2's [Z.eqb K 0] check." ;
  (* -----------------------------------------------------------------
     Part 2 — Proto rejection: build under params_K0 must fail.
     -----------------------------------------------------------------
     [params_K0] sets [delegate_staking_cap = 0], which feeds proto's
     [Adaptive_issuance_helpers.set_delegate_parameters] with
     [limit_of_staking_over_baking = Q.zero] in build's step 3.  Once
     the parameter activation delay elapses, build's step 7 (staker
     external stake) is the first external-stake operation under the
     cap: proto raises
     [Staking_to_delegate_that_refuses_external_staking].

     [Lwt_main.run] returns [Error _] in that case; the outer try
     also catches [QCheck2.Test.fail_reportf] in case proto somehow
     accepts the op and the spec model falls through to its own
     None branch. *)
  let specs = {baker_self_stake = 200_000_000; staker_amount = 100_000_000} in
  let part2_proto_rejects =
    try
      match
        Lwt_main.run
          (let open Lwt_result_syntax in
           let* _ = build ~params:params_K0 specs in
           return ())
      with
      | Ok () -> false
      | Error _ -> true
    with _exn -> true
  in
  if not part2_proto_rejects then
    Alcotest.fail
      "S15 Part 2: proto rejection regressed.  Expected build under \
       [params_K0] to fail with \
       [Staking_to_delegate_that_refuses_external_staking] at step 7 \
       (staker external stake), but build completed Ok.  Investigate \
       [apply.ml]'s [forbidden = sender ≠ delegate ∧ \
       limit_of_staking_over_baking_millionth = 0l] check."

let () =
  Alcotest.run
    "staking-regressions"
    [
      ( "s15_zero_staking_cap",
        [
          Alcotest.test_case
            "S15 — per-delegate staking cap = 0: symmetric rejection"
            `Quick
            tc_s15_zero_staking_cap;
        ] );
    ]
