(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Finding F-39 — [do_request_unstake] doesn't increment
    [stk_delegated]; proto's [Unstaked_frozen_deposits_storage.
    credit_only_call_from_token] calls [Stake_storage.add_delegated_
    stake] for every credit to [Unstaked_frozen_deposits], and
    symmetrically [spend_only_call_from_token] calls [remove_
    delegated_stake] at finalize / slash time.

    Closure (Path-2', 2026-05-08): bump [stk_delegated += amount] in
    [do_request_unstake] across Cases 1, 2B, 2C (Sub-case A unchanged
    since amount = 0 mirrors proto's [staking.ml:168] short-circuit
    when [tez_to_unstake = 0]).  Decrement [stk_delegated := Z.max 0
    (stk_delegated - ureq_tez r)] in [do_finalize].  Decrement uses
    the original queue-entry amount (NOT [pay] = post-slash payout)
    to preserve proto's eventual zero-residue invariant: cumulative
    proto [add_delegated_stake] / [remove_delegated_stake] calls per
    request_unstake net to zero (request: +amount; slash burn+reward:
    -slash_total via Token.transfer_n; finalize:
    -(amount - slash_total)).  Spec uses lazy approximation (no
    slash-time decrement, mirrors F-14 lazy strategy); finalize
    decrement by the original [ureq_tez] preserves eventual zero-
    residue.

    Known limitation (cross-cuts F-14): transient over-count during
    slash → finalize window — between a slash on cycle [c] and the
    finalize of [c]'s queue entry, spec's [stk_delegated] is HIGHER
    than proto's by the slash residue.  Resolves at finalize.

    This regression has four parts pinning the closure properties:

    - **Case 1 (delegate self-unstake)**: bump by [tau] on request,
      cancel by [tau] on finalize → zero-residue invariant.

    - **Sub-case A (fully slashed external staker, sf=0)**: NO bump
      (amount = 0), mirroring proto's short-circuit.

    - **Sub-case B (external full-unstake)**: bump by [max_tez] on
      request, cancel by [max_tez] on finalize.

    - **Sub-case C (external partial unstake)**: bump by [t] on
      request, cancel by [t] on finalize.

    All four cases verify the zero-residue invariant
    [stk_delegated_post_finalize = stk_delegated_pre_request].

    Status: GREEN expected.  On RED: re-open F-39 (likely the bump
    didn't propagate to one of the four sub-cases). *)

(* -------------------------------------------------------------------------- *)
(*  Common parameters                                                         *)
(* -------------------------------------------------------------------------- *)

(** Default test constants for [do_finalize]. *)
let d_test = 0  (* unstake delay (cycles after request) *)
let r_test = 0  (* RightsDelay *)
let sp_test = StakingModel.Pct.of_int 0  (* slashable_deposits_period; unused at 0 slashes *)

let baker_addr : StakingModel.address = [42]
let staker_addr : StakingModel.address = [99]
let cycle_req = 5
let cycle_finalize = 5  (* d + r = 0 ⇒ finalize at same cycle *)

(* -------------------------------------------------------------------------- *)
(*  Helpers                                                                   *)
(* -------------------------------------------------------------------------- *)

(** Synthetic state with [stk_delegated_pre] preset to a non-zero
    baseline so we can verify the bump is additive, not overwriting. *)
let mk_state ~self_stake ~staked_frozen ~total_shares ~ledger
    ~delegated_pre : StakingModel.staking_state =
  {
    StakingModel.initial_staking_state with
    stk_self_stake = StakingModel.Mutez.of_int self_stake;
    stk_staked_frozen = StakingModel.Mutez.of_int staked_frozen;
    stk_total_shares = StakingModel.Shares.of_int total_shares;
    stk_ledger =
      List.map
        (fun (a, b) -> (a, StakingModel.Shares.of_int b))
        ledger;
    stk_delegated = StakingModel.Mutez.of_int delegated_pre;
  }

let request_unstake ~delegate ~caller ~tau sigma =
  match
    StakingModel.do_request_unstake
      delegate
      caller
      (StakingModel.Mutez.of_int tau)
      (StakingModel.Cycle.of_int cycle_req)
      sigma
  with
  | Some s -> s
  | None ->
      Alcotest.failf
        "F-39: do_request_unstake returned None at tau=%d"
        tau

let finalize ~staker sigma =
  match
    StakingModel.do_finalize
      d_test
      r_test
      sp_test
      staker
      (StakingModel.Cycle.of_int cycle_req)
      (StakingModel.Cycle.of_int cycle_finalize)
      sigma
  with
  | Some s -> s
  | None ->
      Alcotest.failf
        "F-39: do_finalize returned None for staker"

let delegated_int (s : StakingModel.staking_state) =
  StakingModel.Mutez.to_int s.StakingModel.stk_delegated

(* -------------------------------------------------------------------------- *)
(*  Case 1: delegate self-unstake                                             *)
(* -------------------------------------------------------------------------- *)

let tc_case1_self_unstake_bump_and_cancel () =
  let delegated_pre = 1_000 in
  let tau = 100 in
  let sigma0 =
    mk_state
      ~self_stake:1_000_000
      ~staked_frozen:0
      ~total_shares:0
      ~ledger:[]
      ~delegated_pre
  in
  let sigma1 =
    request_unstake ~delegate:baker_addr ~caller:baker_addr ~tau sigma0
  in
  Alcotest.(check int)
    "Case 1: stk_delegated bumped by tau on request_unstake"
    (delegated_pre + tau)
    (delegated_int sigma1) ;
  let sigma2 = finalize ~staker:baker_addr sigma1 in
  Alcotest.(check int)
    "Case 1: stk_delegated cancelled by ureq_tez on finalize \
     (zero-residue invariant)"
    delegated_pre
    (delegated_int sigma2)

(* -------------------------------------------------------------------------- *)
(*  Sub-case A: fully slashed external staker (sf = 0)                        *)
(* -------------------------------------------------------------------------- *)

let tc_subcase_a_fully_slashed_no_bump () =
  let delegated_pre = 500 in
  let sigma0 =
    mk_state
      ~self_stake:0
      ~staked_frozen:0  (* sf = 0 ⇒ Sub-case A *)
      ~total_shares:1_000  (* shares survived after full slash *)
      ~ledger:[(staker_addr, 1_000)]
      ~delegated_pre
  in
  let sigma1 =
    request_unstake ~delegate:baker_addr ~caller:staker_addr ~tau:50 sigma0
  in
  Alcotest.(check int)
    "Sub-case A (sf=0): stk_delegated UNCHANGED on request_unstake \
     (mirrors proto's tez_to_unstake=0 short-circuit)"
    delegated_pre
    (delegated_int sigma1)

(* -------------------------------------------------------------------------- *)
(*  Sub-case B: external full unstake (max_tez ≤ tau)                         *)
(* -------------------------------------------------------------------------- *)

let tc_subcase_b_full_unstake_bump_and_cancel () =
  let delegated_pre = 1_000 in
  (* Setup: staker has all 1_000 shares of a 2_000-mutez staked_frozen
     pool.  do_redeem(bal=1_000, sf=2_000, ts=1_000) = 2_000.
     tau=2_000 ⇒ max_tez=2_000 ≤ tau ⇒ Sub-case B. *)
  let sigma0 =
    mk_state
      ~self_stake:0
      ~staked_frozen:2_000
      ~total_shares:1_000
      ~ledger:[(staker_addr, 1_000)]
      ~delegated_pre
  in
  let sigma1 =
    request_unstake
      ~delegate:baker_addr
      ~caller:staker_addr
      ~tau:2_000
      sigma0
  in
  Alcotest.(check int)
    "Sub-case B: stk_delegated bumped by max_tez on request_unstake"
    (delegated_pre + 2_000)
    (delegated_int sigma1) ;
  let sigma2 = finalize ~staker:staker_addr sigma1 in
  Alcotest.(check int)
    "Sub-case B: stk_delegated cancelled by ureq_tez (=max_tez) on \
     finalize (zero-residue invariant)"
    delegated_pre
    (delegated_int sigma2)

(* -------------------------------------------------------------------------- *)
(*  Sub-case C: external partial unstake (max_tez > tau)                      *)
(* -------------------------------------------------------------------------- *)

let tc_subcase_c_partial_unstake_bump_and_cancel () =
  let delegated_pre = 1_000 in
  (* Setup: staker has 1_000 shares of 2_000-mutez pool.  Request
     tau=500 < max_tez=2_000 ⇒ Sub-case C.  Implied
     u = min(shares_of_tez(500, 2000, 1000), 1000) = 250;
     t = do_redeem(250, 2000, 1000) = 500. *)
  let sigma0 =
    mk_state
      ~self_stake:0
      ~staked_frozen:2_000
      ~total_shares:1_000
      ~ledger:[(staker_addr, 1_000)]
      ~delegated_pre
  in
  let sigma1 =
    request_unstake ~delegate:baker_addr ~caller:staker_addr ~tau:500 sigma0
  in
  (* The bump is by [t] = 500.  Verify directly. *)
  Alcotest.(check int)
    "Sub-case C: stk_delegated bumped by t (= 500) on request_unstake"
    (delegated_pre + 500)
    (delegated_int sigma1) ;
  let sigma2 = finalize ~staker:staker_addr sigma1 in
  Alcotest.(check int)
    "Sub-case C: stk_delegated cancelled by ureq_tez (=t) on finalize \
     (zero-residue invariant)"
    delegated_pre
    (delegated_int sigma2)

(* -------------------------------------------------------------------------- *)
(*  Z.max 0 floor exercised: finalize on state with stk_delegated < ureq_tez  *)
(* -------------------------------------------------------------------------- *)

let tc_z_max_floor_exercised () =
  (* Post-request state: stk_delegated would have been bumped, but
     synthetically build a state where the delegate's stk_delegated
     is BELOW the queue entry's ureq_tez (e.g.\ due to other
     transitions intervening).  finalize must floor at 0, not go
     negative. *)
  let staker = staker_addr in
  let cycle_z = StakingModel.Cycle.of_int cycle_req in
  let queue_entry : StakingModel.unstake_req =
    {
      ureq_staker = staker;
      ureq_cycle = cycle_z;
      ureq_tez = StakingModel.Mutez.of_int 1_000;
    }
  in
  let sigma : StakingModel.staking_state =
    {
      StakingModel.initial_staking_state with
      stk_delegated = StakingModel.Mutez.of_int 100;
        (* stk_delegated < ureq_tez ⇒ floor must clamp to 0 *)
      stk_unstaked_frz =
        [(cycle_z, StakingModel.Mutez.of_int 1_000)]
        (* needs to cover the payout *);
      stk_queue = [queue_entry];
      stk_initial_frz = [(cycle_z, StakingModel.Mutez.of_int 1_000)];
    }
  in
  let sigma' = finalize ~staker sigma in
  Alcotest.(check int)
    "Z.max 0 floor: stk_delegated = 0 (clamped) when ureq_tez > stk_delegated"
    0
    (delegated_int sigma')

(* -------------------------------------------------------------------------- *)

let () =
  Alcotest.run
    "staking-regressions-f39"
    [
      ( "f39_request_unstake_delegated_bump",
        [
          Alcotest.test_case
            "Case 1: delegate self-unstake bumps then cancels"
            `Quick
            tc_case1_self_unstake_bump_and_cancel;
          Alcotest.test_case
            "Sub-case A: fully slashed external — no bump (amount=0)"
            `Quick
            tc_subcase_a_fully_slashed_no_bump;
          Alcotest.test_case
            "Sub-case B: external full unstake bumps by max_tez then cancels"
            `Quick
            tc_subcase_b_full_unstake_bump_and_cancel;
          Alcotest.test_case
            "Sub-case C: external partial unstake bumps by t then cancels"
            `Quick
            tc_subcase_c_partial_unstake_bump_and_cancel;
          Alcotest.test_case
            "Z.max 0 floor exercised on under-counted stk_delegated"
            `Quick
            tc_z_max_floor_exercised;
        ] );
    ]
