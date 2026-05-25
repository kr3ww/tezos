(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** S18 regression — Maximum baker_edge + reward injection.

    Component:  Protocol (staking) / formal conformance regression
    Reference:  UNCOVERED_EDGE_CASES.md §"Tier 6 — Reward / edge
                interactions" / "S18 — Reward with baker_edge at maximum
                (10^9 billionths)".  Tier-6 P3.
    Status:     GREEN expected.  On RED: likely (a)/(a') divergence on
                [do_reward_split]'s [edge_inc / stakers_part] arithmetic
                vs proto's [Shared_stake.compute_reward_distrib]'s
                [to_baker_from_edge_over_stakers] ceil-rounding — file
                a Finding per CONFORMANCE_POLICY.md §Phase 2.

    What this scenario pins.  Spec's [do_reward_split]:

      let baker_inc    := ceil_div (to_frozen * F) (F + A) in
      let stakers_part := to_frozen - baker_inc in
      let edge_inc     := ceil_div (stakers_part * E) 1000000000 in
      (baker_inc, edge_inc, stakers_part - edge_inc).

    With [E = 10^9] (max edge), [edge_inc = stakers_part] and the
    delegated stakers' frozen credit collapses to zero — every
    cent above [baker_inc] flows to the baker via edge.  Proto's
    [Shared_stake.compute_reward_distrib] uses
    [to_baker_from_edge_over_stakers = mul_ratio ~rounding:`Up
    stakers_part edge_q] which must match the spec's ceil_div of
    [stakers_part * 10^9 / 10^9].

    Why this scenario is now reachable (was deferred at session 57).
    Pre-session-58, the harness's build step 3 hardcoded proto's
    [edge_of_baking_over_staking = Q.zero] regardless of [params.e].
    The spec saw max edge but proto saw zero edge → divergence on every
    reward call.  The Group A harness extension (commit pending,
    session 58) decouples per-delegate edge into a fresh
    [params.delegate_edge_billionths] field which feeds proto's
    [set_delegate_parameters] in lockstep with spec's [params.e].

    Cycle arithmetic (test_constants_with_issuance_and_attestations).
      C_init = 4.
      c=4    ExternalStake(0, 100M)     → 200 M position.  Per-block
                                          reward injects at this bake
                                          and exercises edge_inc with
                                          E = 10^9.
      c=5–9  TickCycle × 5               → snapshots populated; per-
                                          block + per-cycle-end reward
                                          credits accumulate on
                                          baker_0 with max edge.

    Property checked.  Strict integer equality on the three projection
    fields after every step, including the per-block-reward + per-
    cycle-end-reward accrual under E = 10^9. *)

open Staking_machine

let scenario _env _sigma =
  [
    (* c=4 — staker tops up to 200 M total position.  Per-block
       reward injected at this bake; do_reward_split fires with
       E = 10^9 → edge_inc = stakers_part. *)
    ExternalStake (0, 100_000_000);
    (* c=5..9 — TickCycle × 5: per-block + per-cycle-end rewards
       accumulate on baker_0 each tick; lockstep ✓ at every step
       pins the [edge_inc / stakers_part] arithmetic against
       proto's [to_baker_from_edge_over_stakers] ceil-rounding. *)
    TickCycle;
    TickCycle;
    TickCycle;
    TickCycle;
    TickCycle;
  ]

(** params record built from [test_constants_with_issuance_and_attestations]
    (so non-zero issuance + attestations fire reward injection on every
    block + cycle-end) with [e] (spec edge in billionths) and
    [delegate_edge_billionths] (proto-side edge fed to
    [set_delegate_parameters]) both pinned at maximum (= 10^9).  *)
let params_edge_max_with_issuance =
  let base = params_of_constants test_constants_with_issuance_and_attestations in
  {
    base with
    e = StakingModel.Mutez.of_int 1_000_000_000;
    delegate_edge_billionths = 1_000_000_000;
  }

let run_s18 () =
  let open Lwt_result_syntax in
  let specs = {baker_self_stake = 200_000_000; staker_amount = 100_000_000} in
  let* blk0, sigma0, env =
    build
      ~params:params_edge_max_with_issuance
      ~test_constants:test_constants_with_issuance_and_attestations
      specs
  in
  let steps = scenario env sigma0 in
  let* _ = ValidationMachine.run env steps (blk0, sigma0) in
  return ()

let extract_qcheck_tzresult p =
  match Lwt_main.run p with
  | Ok () -> true
  | Error err ->
      QCheck2.Test.fail_reportf
        "tzresult Error: %a"
        Error_monad.pp_print_trace
        err

let test_s18 =
  QCheck2.Test.make
    ~name:"staking_s18_max_edge_reward"
    ~count:1
    ~print:(fun () ->
      "S18 — Reward with baker_edge at maximum (E = 10^9 billionths)")
    (QCheck2.Gen.return ())
    (fun () -> extract_qcheck_tzresult (run_s18 ()))

let () =
  Alcotest.run
    "staking-regressions"
    [("s18_max_edge_reward", [QCheck_alcotest.to_alcotest test_s18])]
