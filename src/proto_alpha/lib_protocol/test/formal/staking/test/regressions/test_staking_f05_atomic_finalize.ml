(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Finding F-05 — `request_unstake` atomic add+finalize not split in
    spec.  Proto's `Unstake_requests_storage.finalize_and_add` runs
    `prepare_finalize_unstake` (which finalizes matured entries to the
    staker's spendable) atomically before adding the new request, so
    one `Op.unstake` produces balance updates from BOTH the new freeze
    AND any matured requests.  Spec's harness previously emitted only
    `do_request_unstake`, so spec's `stk_unstaked_frz[old_cycle]`
    retained the matured amount.  Across an intervening slash, this
    creates divergent mutez paths.

    Closure (gate fix-before-step-2, harness-side fix preferred per
    F-05 mitigation, 2026-05-08): extended
    `SymbolicMachine.apply_step_pool` `SelfUnstake` and
    `ExternalUnstake` handlers to first finalize any of the caller's
    matured queue entries (via `do_finalize`), then call
    `do_request_unstake`.  Mirrors proto's atomic
    `finalize_and_add` semantics exactly.

    This regression has two parts:

    - **Pure spec — direct API**: synthesize a pool with a matured
      queue entry, call `do_finalize` then `do_request_unstake`, and
      verify the queue ends up with only the new entry (matured one
      cleared).  Pins the API contract that the harness now invokes.

    - **Bucket arithmetic**: verify `stk_unstaked_frz[old_cycle]`
      drops to zero after the pre-finalize, AND the new request
      bumps `stk_unstaked_frz[new_cycle]` by the request amount.

    Status: GREEN expected.  On RED: re-open F-05 (likely the
    harness skipped the pre-finalize or `do_finalize` failed
    silently for the matured entry). *)

let baker_addr : StakingModel.address = [42]
let cycle_old = 0
let cycle_new = 5
let matured_amount = 100  (* mutez in the matured queue entry *)
let new_request_amount = 200  (* mutez for the new request *)

(** Build a synthetic pool with one matured queue entry for the
    delegate self-stake at cycle [cycle_old], current_cycle ≥ d+r
    so the entry is finalisable. *)
let mk_pool () : StakingModel.staking_state =
  let cycle_old_z = StakingModel.Cycle.of_int cycle_old in
  {
    StakingModel.initial_staking_state with
    stk_self_stake = StakingModel.Mutez.of_int 1_000_000_000;
    stk_unstaked_frz =
      [(cycle_old_z, StakingModel.Mutez.of_int matured_amount)];
    stk_initial_frz =
      [(cycle_old_z, StakingModel.Mutez.of_int matured_amount)];
    stk_queue =
      [
        {
          ureq_staker = baker_addr;
          ureq_cycle = cycle_old_z;
          ureq_tez = StakingModel.Mutez.of_int matured_amount;
        };
      ];
  }

(* Default test constants *)
let d_test = 0
let r_test = 0
let sp_test = StakingModel.Pct.of_int 0  (* no slash *)

(* -------------------------------------------------------------------------- *)

let tc_finalize_then_request_clears_matured () =
  let sigma0 = mk_pool () in
  Alcotest.(check int)
    "pre-finalize: queue has 1 matured entry"
    1
    (List.length sigma0.StakingModel.stk_queue) ;
  (* Step 1: pre-finalize the matured entry (= what F-05 closure
     adds to apply_step_pool's SelfUnstake handler). *)
  let cycle_now_z = StakingModel.Cycle.of_int cycle_new in
  let sigma1 =
    match
      StakingModel.do_finalize
        d_test
        r_test
        sp_test
        baker_addr
        (StakingModel.Cycle.of_int cycle_old)
        cycle_now_z
        sigma0
    with
    | Some s -> s
    | None -> Alcotest.fail "do_finalize on matured entry should succeed"
  in
  Alcotest.(check int)
    "post-pre-finalize: queue cleared of matured entry"
    0
    (List.length sigma1.StakingModel.stk_queue) ;
  (* Step 2: now add the new request. *)
  let sigma2 =
    match
      StakingModel.do_request_unstake
        baker_addr
        baker_addr
        (StakingModel.Mutez.of_int new_request_amount)
        cycle_now_z
        sigma1
    with
    | Some s -> s
    | None -> Alcotest.fail "do_request_unstake should succeed"
  in
  Alcotest.(check int)
    "post-request: queue has only the new entry"
    1
    (List.length sigma2.StakingModel.stk_queue) ;
  (* Verify the surviving entry is the NEW request, not the matured
     one. *)
  match sigma2.StakingModel.stk_queue with
  | [req] ->
      Alcotest.(check int)
        "surviving entry's cycle = cycle_new (= the new request's
         cycle)"
        cycle_new
        (StakingModel.Cycle.to_int req.StakingModel.ureq_cycle) ;
      Alcotest.(check int)
        "surviving entry's amount = new_request_amount"
        new_request_amount
        (StakingModel.Mutez.to_int req.StakingModel.ureq_tez)
  | _ -> Alcotest.fail "unexpected queue shape"

(* -------------------------------------------------------------------------- *)

let tc_unstaked_frz_bucket_arithmetic () =
  let sigma0 = mk_pool () in
  let cycle_old_z = StakingModel.Cycle.of_int cycle_old in
  let cycle_new_z = StakingModel.Cycle.of_int cycle_new in
  let lookup_bucket (cm : StakingModel.cycle_tez_map)
      (c : StakingModel.Cycle.t) : int =
    match
      List.find_opt
        (fun (k, _) ->
          StakingModel.Cycle.to_int k = StakingModel.Cycle.to_int c)
        cm
    with
    | Some (_, v) -> StakingModel.Mutez.to_int v
    | None -> 0
  in
  Alcotest.(check int)
    "pre: bucket[cycle_old] = matured_amount"
    matured_amount
    (lookup_bucket sigma0.StakingModel.stk_unstaked_frz cycle_old_z) ;
  let sigma1 =
    match
      StakingModel.do_finalize
        d_test
        r_test
        sp_test
        baker_addr
        cycle_old_z
        cycle_new_z
        sigma0
    with
    | Some s -> s
    | None -> Alcotest.fail "do_finalize should succeed"
  in
  Alcotest.(check int)
    "post-finalize: bucket[cycle_old] = 0 (matured tez paid out)"
    0
    (lookup_bucket sigma1.StakingModel.stk_unstaked_frz cycle_old_z) ;
  let sigma2 =
    match
      StakingModel.do_request_unstake
        baker_addr
        baker_addr
        (StakingModel.Mutez.of_int new_request_amount)
        cycle_new_z
        sigma1
    with
    | Some s -> s
    | None -> Alcotest.fail "do_request_unstake should succeed"
  in
  Alcotest.(check int)
    "post-request: bucket[cycle_new] = new_request_amount"
    new_request_amount
    (lookup_bucket sigma2.StakingModel.stk_unstaked_frz cycle_new_z) ;
  Alcotest.(check int)
    "post-request: bucket[cycle_old] still = 0"
    0
    (lookup_bucket sigma2.StakingModel.stk_unstaked_frz cycle_old_z)

(* -------------------------------------------------------------------------- *)

let () =
  Alcotest.run
    "staking-regressions-f05"
    [
      ( "f05_atomic_finalize",
        [
          Alcotest.test_case
            "pre-finalize then request clears matured queue entry"
            `Quick
            tc_finalize_then_request_clears_matured;
          Alcotest.test_case
            "stk_unstaked_frz bucket arithmetic across pre-finalize + new \
             request"
            `Quick
            tc_unstaked_frz_bucket_arithmetic;
        ] );
    ]
