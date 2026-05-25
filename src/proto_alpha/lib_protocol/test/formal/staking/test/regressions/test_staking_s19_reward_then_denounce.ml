(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** S19 regression — Reward injection followed by Denounce in the same
    cycle.

    Component:  Protocol (staking) / formal conformance regression
    Reference:  UNCOVERED_EDGE_CASES.md §"Tier 6 — Reward / edge
                interactions" / "S19 — Reward immediately followed by
                Denounce in the same cycle".  Tier-6 P3.
    Status:     GREEN expected.  On RED: likely (a)/(a') divergence on
                the apply-order between reward credits (per-block +
                cycle-end attesting + DAL) and slash debits — file a
                Finding per CONFORMANCE_POLICY.md §Phase 2.

    What this scenario pins.  Under [test_constants_with_issuance_and_
    attestations] (non-zero issuance + attestations), per-block reward
    injection runs at every block via [inject_block_reward] and per-
    cycle-end reward distribution runs via
    [inject_cycle_end_attesting_rewards] +
    [inject_cycle_end_dal_attesting_rewards].  When a Denounce fires
    in cycle K, the spec accumulates the slash via the standard
    Denounce → tick → apply path.  Lockstep ✓ across the entire
    reward × slash interaction confirms model and proto agree on the
    apply order: rewards credit per-block during the cycle, then at
    cycle-end the cycle-end attesting/DAL credits fire, then
    apply_one_pending applies the slash at the next applicable tick.

    Difference from Phase 6.4 reproducer.  Phase 6.4 reproducer
    (test_staking_phase64_reward_observation.ml) is the canonical
    reward-under-Denounce stress test — it covers a long trajectory
    (cycles 4-15) with multi-baker dynamics and complex post-Denounce
    bookkeeping.  S19 is a FOCUSED, SHORTER variant pinning the
    minimal "reward-then-Denounce" interaction in one cycle, without
    the multi-baker forbid/unforbid dance.

    Cycle arithmetic (test_constants_with_issuance_and_attestations).
      C_init = 4.
      c=4    ExternalStake(0, 100M)     → 200 M position.  Per-block
                                          reward injected at ExternalStake's
                                          bake.
      c=5–9  TickCycle × 5               → snapshots populated; per-
                                          block + per-cycle-end rewards
                                          accumulate on baker_0.
      c=9    Denounce 9                  → reward injected for the
                                          Denounce's chain block, THEN
                                          pending += (9, p_db = 5 %).
                                          baker forbidden.
      c=10   TickCycle                   → reward injection while
                                          baker is forbidden (rewards
                                          to other bakers); slash
                                          deferred.
      c=11   TickCycle                   → slash applies; lockstep ✓.

    Property checked.  Strict integer equality on the three projection
    fields after every step, including the per-block-reward + per-
    cycle-end-reward + slash accumulation. *)

open Staking_machine

let scenario _env _sigma =
  [
    (* c=4 — staker tops up to 200 M total position.  Per-block
       reward injected at this bake. *)
    ExternalStake (0, 100_000_000);
    (* c=5..9 — TickCycle × 5: per-block + per-cycle-end rewards
       accumulate on baker_0 each tick. *)
    TickCycle;
    TickCycle;
    TickCycle;
    TickCycle;
    TickCycle;
    (* c=9 — Denounce.  reward injected for Denounce's chain block,
       THEN pending += (9, p_db).  baker_0 forbidden. *)
    Denounce 9;
    (* c=10 — TickCycle.  Rewards to other bakers; baker_0 stays
       forbidden, no rewards to baker_0.  Slash deferred. *)
    TickCycle;
    (* c=11 — TickCycle.  Slash applies via apply_one_pending.
       Lockstep ✓ verifies reward × slash apply-order. *)
    TickCycle;
  ]

let run_s19 () =
  let open Lwt_result_syntax in
  let specs = {baker_self_stake = 200_000_000; staker_amount = 100_000_000} in
  let* blk0, sigma0, env =
    build ~test_constants:test_constants_with_issuance_and_attestations specs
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

let test_s19 =
  QCheck2.Test.make
    ~name:"staking_s19_reward_then_denounce"
    ~count:1
    ~print:(fun () ->
      "S19 — Reward injection followed by Denounce in the same cycle")
    (QCheck2.Gen.return ())
    (fun () -> extract_qcheck_tzresult (run_s19 ()))

let () =
  Alcotest.run
    "staking-regressions"
    [
      ( "s19_reward_then_denounce",
        [QCheck_alcotest.to_alcotest test_s19] );
    ]
