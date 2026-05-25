(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Monolith-driven coverage-guided exploration of the SymbolicMachine.

    Unlike `test_staking_monolith.ml` (arithmetic differential), this
    executable uses Monolith as a **coverage-guided invariant checker**
    on the extracted model.  Reference and candidate are both
    `SymbolicMachine.apply_step`.  After every operation we assert
    `model_wf` properties at runtime; any Monolith-found path that
    violates the invariant points to either an extraction bug or a
    spec/proof mismatch.

    Value proposition: AFL (or Monolith's internal random mode) explores
    operation sequences at ~100 K ops/sec, 1000× the current stateful
    PBT budget.  A 4 h nightly run covers ~1.4 B step applications —
    orders of magnitude above the current 50 K × 20 = 1 M baseline.

    Complements the 13 Alcotest cases in `test_staking_pbt.exe`
    (baseline + differential).  Any invariant violation surfaced here
    becomes a permanent regression test in `staking_differential.ml`.

    Scope: the 6 non-protocol-dependent step types
    (SelfStake, ExternalStake, SelfUnstake, ExternalUnstake, TickCycle,
    Finalize).  Denounce is excluded because it affects `stk_initial_frz`
    snapshots and interacts with multi-step drain sequences that are
    better exercised by the ValidationMachine.  ChangeDelegate 0 is
    excluded because the SymbolicMachine's variant is a no-op placeholder. *)

open Monolith
module SM = StakingModel
module Mut = SM.Mutez
module Shr = SM.Shares
module Cyc = SM.Cycle
module Pct = SM.Pct

(* ========================================================================= *)
(*  Fixed environment / params for the symbolic run                          *)
(* ========================================================================= *)

(** Protocol-like parameters — match the values in staking_machine.ml. *)
let params : Staking_machine.params = Staking_machine.default_params

let env : Staking_machine.env = Staking_generator.make_sym_env ~params ()

(** Initial state: baker self-stake + one external staker, seeded so
    [sf > 0] and [ts > 0] from the start (the interesting regime). *)
let specs : Staking_machine.specs =
  {baker_self_stake = 500_000_000; staker_amount = 200_000_000}

let sigma0 : SM.staking_state = Staking_generator.init_sigma ~params specs

(* ========================================================================= *)
(*  Invariant check — mirrors ValidationMachine.check_model_wf               *)
(* ========================================================================= *)

(** Returns [None] if sigma satisfies the runtime model_wf invariants;
    [Some error_string] otherwise.  Monolith considers any non-None
    return as a property violation and minimises the scenario. *)
let wf_check (sigma : SM.staking_state) : string option =
  let open SM in
  if Mut.(sigma.stk_staked_frozen < zero) then Some "stk_staked_frozen < 0"
  else if Shr.(sigma.stk_total_shares < zero) then Some "stk_total_shares < 0"
  else if Mut.(sigma.stk_self_stake < zero) then Some "stk_self_stake < 0"
  else if
    Shr.(sigma.stk_total_shares = zero) && Mut.(sigma.stk_staked_frozen > zero)
  then Some "stk_total_shares = 0 but staked_frozen > 0"
  else
    let pct100 = Pct.of_int 100 in
    let bad_hist =
      List.exists
        (fun (_, p) -> Pct.(p < zero) || Pct.(pct100 < p))
        sigma.stk_slash_hist
    in
    if bad_hist then Some "stk_slash_hist entry outside [0, 100]"
    else
      let bad_pending =
        List.exists (fun (_, p) -> Pct.(p < zero)) sigma.stk_pending
      in
      if bad_pending then Some "stk_pending entry < 0"
      else
        let bad_queue =
          List.exists
            (fun r ->
              Mut.(r.SM.ureq_tez < zero) || Cyc.(r.SM.ureq_cycle < zero))
            sigma.stk_queue
        in
        if bad_queue then Some "unstake queue entry has negative field"
        else None

(* ========================================================================= *)
(*  Monolith spec                                                            *)
(* ========================================================================= *)

(** Abstract type [staking_state] — Monolith tracks instances, both ref
    and cand use the same [SymbolicMachine.apply_step].  The [check]
    runs [wf_check] on the candidate state after every operation; any
    violation raises and Monolith shrinks the failing scenario. *)
let check (_ref_sigma : SM.staking_state) : (SM.staking_state -> unit) * _ =
  ( (fun cand_sigma ->
      match wf_check cand_sigma with
      | None -> ()
      | Some msg -> Stdlib.failwith ("WF-VIOLATION: " ^ msg)),
    constant "wf_check" )

let staking_state_t = declare_abstract_type ~check ()

(** Step arguments — bounded to reasonable magnitudes. *)
let delta = lt 1_000_000_000
(** stake amount in mutez *)

(** unstake amount in mutez *)
let tau = lt 1_000_000_000

(** Apply one SymbolicMachine step, catching [Failure] exceptions
    (which signal model-guard-None).  We convert into a silent
    rejection so Monolith backtracks without reporting spurious
    failures on valid-but-rejected inputs (e.g. SelfUnstake below
    minimal_stake).  Real crashes still surface. *)
let apply_safe (step : Staking_machine.step) (sigma : SM.staking_state) :
    SM.staking_state =
  (* Phase 6.2: SymbolicMachine state is now [network_state]; this probe
     keeps a pool-level signature.  Wrap-unwrap baker_0's pool. *)
  try
    let n =
      SM.net_update Staking_machine.baker_addr sigma SM.initial_network_state
    in
    let n' = Staking_machine.SymbolicMachine.apply_step env n step in
    SM.net_lookup Staking_machine.baker_addr n'
  with Failure _ -> raise PleaseBackOff

let apply_self_stake d sigma = apply_safe (Staking_machine.SelfStake d) sigma

let apply_external_stake d sigma =
  apply_safe (Staking_machine.ExternalStake (0, d)) sigma

let apply_self_unstake t sigma =
  apply_safe (Staking_machine.SelfUnstake t) sigma

let apply_external_unstake t sigma =
  apply_safe (Staking_machine.ExternalUnstake (0, t)) sigma

let apply_tick_cycle sigma = apply_safe Staking_machine.TickCycle sigma

let apply_finalize sigma = apply_safe Staking_machine.Finalize sigma

(** Seed the Monolith engine with the initial sigma as a producer. *)
let apply_seed () = sigma0

let () =
  (* Expose [sigma0] as a nullary producer so Monolith has a starting
     instance to feed into other declared ops. *)
  declare "seed" (unit ^> staking_state_t) apply_seed apply_seed ;

  declare
    "self_stake"
    (delta ^> staking_state_t ^> staking_state_t)
    apply_self_stake
    apply_self_stake ;

  declare
    "external_stake"
    (delta ^> staking_state_t ^> staking_state_t)
    apply_external_stake
    apply_external_stake ;

  declare
    "self_unstake"
    (tau ^> staking_state_t ^> staking_state_t)
    apply_self_unstake
    apply_self_unstake ;

  declare
    "external_unstake"
    (tau ^> staking_state_t ^> staking_state_t)
    apply_external_unstake
    apply_external_unstake ;

  declare
    "tick_cycle"
    (staking_state_t ^> staking_state_t)
    apply_tick_cycle
    apply_tick_cycle ;

  declare
    "finalize"
    (staking_state_t ^> staking_state_t)
    apply_finalize
    apply_finalize

(* ========================================================================= *)
(*  Engine                                                                   *)
(* ========================================================================= *)

let () =
  (* Fuel = max scenario length in operations.  20 keeps scenarios
     shorter than the QCheck sym_no_crash test's 20-step budget and
     lets Monolith find minimal counterexamples faster. *)
  let fuel = 20 in
  main fuel
