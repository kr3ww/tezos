(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** S10 regression — Denounce fired late in a cycle (snapshot-window
    alignment).

    Component:  Protocol (staking) / formal conformance regression
    Reference:  UNCOVERED_EDGE_CASES.md §"Tier 3 — Cycle-boundary timing
                edges" / "S10 — Denounce fired on the last block of a
                cycle".  Tier-3 P2.
    Status:     GREEN expected.  On RED: likely (a)/(a') divergence on
                the [stk_initial_frz] snapshot window when Denounce
                lands late in the cycle.

    What this scenario pins.  Existing regressions (B.1, S1, S3) issue
    Denounce immediately after a TickCycle — i.e. at the FIRST block
    of cycle K.  S10 covers the OPPOSITE alignment: Denounce as the
    LAST operation before TickCycle in cycle K, with two additional
    operations between TickCycle and Denounce so the Denounce lands
    later in the cycle.  This stresses the snapshot-window alignment
    of [stk_initial_frz] (captured at end-of-cycle K via
    [tick_baker_cycle_end]'s [snap_unforbid := stk_self_stake +
    allowed_ext] write at index [cycle + RightsDelay - 1]) against
    proto's [Stake_distribution.snapshot_at_cycle_end] convention.

    Note on harness limitation.  The OCaml harness's per-operation
    bake (one block per operation, no per-block control) means we
    can't precisely target "the last block of cycle K".  This test
    nudges Denounce as far into the cycle as natural — by issuing
    multiple operations after the last TickCycle — without claiming
    pixel-perfect last-block alignment.  If proto's snapshot window
    has a fence-post bug at the literal-last-block boundary, this
    test may not catch it; finer per-block control would be needed.

    Cycle arithmetic (test_constants, default p_db = 5 %).
      C_init = 4.
      c=4    ExternalStake(0, 100M)   → 200 M staker position.
      c=5–8  TickCycle × 4             → c = 8.
      c=8    ExternalUnstake(0, 50M)   → partial unstake at c=8.
      c=8    ExternalUnstake(0, 50M)   → another partial unstake at c=8.
      c=8    Denounce 8                → fires LATE in cycle 8.
                                        pending += (8, 5 %).
      c=9    TickCycle                 → slash deferred.
      c=10   TickCycle                 → slash applied.  Lockstep ✓
                                        verifies snapshot-window
                                        alignment.

    Property checked.  Strict integer equality on the three projection
    fields after every step. *)

open Staking_machine

let scenario _env _sigma =
  [
    (* c=4 — staker tops up to 200 M total position. *)
    ExternalStake (0, 100_000_000);
    (* c=5..8 — populate initial_frz snapshots for cycle 8. *)
    TickCycle;
    TickCycle;
    TickCycle;
    TickCycle;
    (* c=8 — multiple operations BEFORE Denounce so Denounce lands
       late in cycle 8 (not at cycle's first block). *)
    ExternalUnstake (0, 50_000_000);
    ExternalUnstake (0, 50_000_000);
    (* c=8 — Denounce as the last operation in cycle 8.  Pending +=
       (8, 5 %). *)
    Denounce 8;
    (* c=9 — TickCycle.  filter m < 9 keeps (8,_) deferred. *)
    TickCycle;
    (* c=10 — TickCycle.  filter m < 10 applies (8,_).  Slash drains
       5 % of initial_frz[8].  Lockstep ✓ pins snapshot-window
       alignment under late-cycle Denounce. *)
    TickCycle;
  ]

let run_s10 () =
  let open Lwt_result_syntax in
  let specs = {baker_self_stake = 200_000_000; staker_amount = 100_000_000} in
  let* blk0, sigma0, env = build specs in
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

let test_s10 =
  QCheck2.Test.make
    ~name:"staking_s10_denounce_last_block"
    ~count:1
    ~print:(fun () -> "S10 — Denounce fired late in a cycle")
    (QCheck2.Gen.return ())
    (fun () -> extract_qcheck_tzresult (run_s10 ()))

let () =
  Alcotest.run
    "staking-regressions"
    [("s10_denounce_last_block", [QCheck_alcotest.to_alcotest test_s10])]
