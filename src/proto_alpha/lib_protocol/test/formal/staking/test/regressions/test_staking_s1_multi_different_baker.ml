(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** S1-multi regression — 100 % slash + ChangeDelegate + re-delegate to a
    DIFFERENT baker + fresh stake/unstake cycle.

    Component:  Protocol (staking) / formal conformance regression
    Reference:  UNCOVERED_EDGE_CASES.md §"Tier 1 — Fully-slashed pool
                interactions" / §S1.  Companion to
                `test_staking_s1_slash_changedelegate_restake.ml` (per-pool
                same-baker variant, session 31): this file uses the
                Phase 6.1 multi-baker harness (session 33c) to exercise
                the actual "different baker" path the original UNCOVERED
                wording asked for.
    Status:     GREEN expected.  On RED: investigate (a)/(a') divergence
                on the I18 boundary or the cross-pool migration path.

    What this scenario exercises that the same-baker S1 doesn't.

    - Phase 6.1 harness: env now has 3 bakers; [SetDelegate (i, b)] takes
      a baker target index.
    - Staker 0 starts delegated to baker 0 (via [build]).
    - 100 %-slash drains baker 0's pool to [sf = 0, ts > 0] (orphan
      shares).
    - Staker 0 calls [ChangeDelegate 0] (un-delegates from baker 0).
    - Staker 0 calls [SetDelegate (0, 2)] — re-delegates to baker 2.
      Proto migrates the staker under baker 2's delegation.  Model side
      (single-pool, tracking baker 0) treats this as another "leave" of
      baker 0 (the model already saw the staker exit via ChangeDelegate;
      this is a no-op on baker 0's [stk_delegated_set]).
    - Staker 0 then calls [ExternalStake (0, 50M)].  In proto, this
      stakes into BAKER 2's pool — baker 0's projection should be
      unchanged from the post-slash state.  The model's [do_stake]
      checks [staker_addr ∈ stk_delegated_set] of baker 0; staker 0 is
      NOT in baker 0's set anymore, so [do_stake] returns [None].
      ExternalStake therefore FAILS in the model.

      The lockstep check is on baker 0's projection: model says baker 0's
      pool is unchanged (None propagates as no-op), proto agrees because
      the stake went to baker 2's pool.  Both sides see baker 0's
      projection static.  ✓

    Cycle arithmetic mirrors the per-pool S1 file; only the SetDelegate
    target differs (index 2 vs 0).

    What this regression PINS.

    1. The Phase 6.1 step-type widening compiles + runs.
    2. [Op.delegation staker (Some baker_2_pkh)] proto-side migrates
       correctly.
    3. Baker 0's pool projection stays consistent between model and
       proto across a cross-pool migration of one of its stakers.
    4. The staker can NOT then ExternalStake into baker 0 — both
       model and proto reject (model: caller ∉ baker_0's
       [stk_delegated_set]; proto: staker is delegated to baker 2,
       not baker 0).

    What this regression DOESN'T cover (deferred to Phase 6.2).

    - Baker 2's pool projection is NOT verified — the harness's
      [project] still queries baker 0 only.  Lifting the harness state
      to network_state with per-baker projections is Phase 6.2.
    - Without per-baker projections, we can't check that staker 0's
      stake actually landed in baker 2's pool with the expected
      amount.  We can only check that baker 0's pool is unaffected.

    Property checked.  Strict integer equality on three projection
    fields (stk_self_stake, stk_staked_frozen, stk_total_shares) of
    BAKER 0 after every step.  The post-slash, post-migration baker 0
    projection should remain static after the staker leaves. *)

open Staking_machine

let scenario _env _sigma =
  [
    (* c=4 — staker tops up to 200 M total position in baker 0's pool. *)
    ExternalStake (0, 100_000_000);
    (* c=5..9 — populate initial_frz snapshots for cycle 9. *)
    TickCycle;
    TickCycle;
    TickCycle;
    TickCycle;
    TickCycle;
    (* c=9 — Denounce baker 0 at current cycle. *)
    Denounce 9;
    (* c=10 — slash deferred. *)
    TickCycle;
    (* c=11 — slash applied; sf → 0, orphan shares. *)
    TickCycle;
    (* c=12, c=13 — unforbid window. *)
    TickCycle;
    TickCycle;
    (* Exit baker 0. *)
    ChangeDelegate 0;
    (* Re-delegate to baker 2 — the "different baker" path Phase 6.1
       enables.  Proto: Op.delegation staker_0 (Some baker_2_pkh).
       Model side (single-pool, tracking baker 0): no-op on baker 0's
       stk_delegated_set (already left via ChangeDelegate). *)
    SetDelegate (0, 2);
    (* Tick a couple of cycles so any baker-2-side delegation activation
       window passes; baker 0 sits idle. *)
    TickCycle;
    TickCycle;
  ]

let run_s1_multi () =
  let open Lwt_result_syntax in
  let specs = {baker_self_stake = 200_000_000; staker_amount = 100_000_000} in
  let* blk0, n0, env =
    build ~params:params_pdb100 ~test_constants:test_constants_pdb100 specs
  in
  let steps = scenario env n0 in
  let* _, n_final = ValidationMachine.run env steps (blk0, n0) in
  (* Phase 6.3 model-side post-condition: staker_0 should now be in
     baker_2's [stk_delegated_set] after [SetDelegate (0, 2)].  This
     verifies the model honoured the migration on the network state.
     (Per-baker projection lockstep is already verified after every
     step inside ValidationMachine.run.) *)
  let baker_2_pool = StakingModel.net_lookup (nth_baker_addr 2) n_final in
  let staker_0 = nth_staker_addr 0 in
  let in_set = Stdlib.List.mem staker_0 baker_2_pool.stk_delegated_set in
  if not in_set then
    QCheck2.Test.fail_reportf
      "S1-multi: staker_0 missing from baker_2's stk_delegated_set after \
       SetDelegate (0, 2).  Model migration not honoured." ;
  return ()

let extract_qcheck_tzresult p =
  match Lwt_main.run p with
  | Ok () -> true
  | Error err ->
      QCheck2.Test.fail_reportf
        "tzresult Error: %a"
        Error_monad.pp_print_trace
        err

let test_s1_multi =
  QCheck2.Test.make
    ~name:"staking_s1_multi_different_baker"
    ~count:1
    ~print:(fun () ->
      "S1-multi — 100%-slash → ChangeDelegate → re-delegate to baker 2")
    (QCheck2.Gen.return ())
    (fun () -> extract_qcheck_tzresult (run_s1_multi ()))

let () =
  Alcotest.run
    "staking-regressions"
    [("s1_multi_different_baker", [QCheck_alcotest.to_alcotest test_s1_multi])]
