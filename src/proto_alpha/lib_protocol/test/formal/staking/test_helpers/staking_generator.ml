(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Model-driven generator for staking scenarios.

    Generator state IS [StakingModel.staking_state]: every step is validated
    against the model before being emitted, so no [None] guard failure can
    occur during scenario execution.

    Two entry points:
    - [gen_symbolic_steps env sigma size]: pure model generator (no Lwt).
      Use for high-count SymbolicMachine PBT (~50_000 tests).
    - [gen_validation_steps env sigma size]: same generator but the resulting
      [step list] is intended to be replayed through ValidationMachine.
      Count tuned after measuring wall-clock (target < 60 s). *)

open Staking_machine
open Protocol
open Alpha_context
open QCheck2.Gen

(* =========================================================================
   Helpers
   ========================================================================= *)

type 'a optgen = 'a option QCheck2.Gen.t

let ( let*? ) (m : 'a optgen) (f : 'a -> 'b optgen) : 'b optgen =
  let* x = m in
  match x with None -> return None | Some x -> f x

(** Shuffle the list and try each generator in turn.  Retry up to 100 times.
    Returns [None] only when every retry exhausted all generators. *)
let genopt_oneof (l : 'a optgen list) : 'a optgen =
  let* l = QCheck2.Gen.shuffle_l l in
  let rec aux n = function
    | [] -> if n = 0 then pure None else aux (n - 1) l
    | g :: rest -> (
        let* x = g in
        match x with None -> aux n rest | Some x -> pure (Some x))
  in
  aux 100 l

(** Shrink a list by dropping elements from the tail.
    A prefix of a valid scenario is always a valid scenario. *)
let rec shrink_list l =
  if l = [] then Seq.empty
  else
    let l' = List.filteri (fun i _ -> i < List.length l - 1) l in
    Seq.cons l' (shrink_list l')

(* =========================================================================
   Per-step optional generators  (all guard against model state)
   ========================================================================= *)

(** Generate SelfStake delta: baker is not forbidden and there is remaining
    capacity under the staking cap. *)
let genopt_self_stake (env : env) (sigma : StakingModel.staking_state) :
    step optgen =
  if sigma.StakingModel.stk_forbidden then return None
  else
    let open StakingModel in
    let remaining = Mutez.(env.params.k - sigma.stk_self_stake) in
    let max_delta = min 1_000_000_000 (Mutez.to_int remaining) in
    if max_delta <= 0 then return None
    else
      let+ delta = int_range 1 max_delta in
      Some (SelfStake delta)

(** Generate ExternalStake (i, delta) for some delegated staker [i].
    Guards (A.3 Session 3 multi-staker, 2026-04-23):
    - not forbidden;
    - k > 0;
    - sf > 0 || ts = 0 (do_mint crashes if sf=0 with ts>0);
    - ∃ i such that [staker_addrs.(i) ∈ stk_delegated_set] — at least one
      staker currently delegates.  Of those, pick one uniformly.  Without
      a caller in [stk_delegated_set], [do_stake]'s external case returns
      None (per the Finding 6 spec extension). *)
let genopt_external_stake (env : env) (sigma : StakingModel.staking_state) :
    step optgen =
  let open StakingModel in
  let sf = sigma.stk_staked_frozen in
  let ts = sigma.stk_total_shares in
  if sigma.stk_forbidden then return None
  else if Mutez.(env.params.k = zero) then return None
  else if Mutez.(sf = zero) && Shares.(ts > zero) then return None
  else
    let eligible =
      Stdlib.List.filter
        (fun i -> Stdlib.List.mem (nth_staker_addr i) sigma.stk_delegated_set)
        (Stdlib.List.init n_stakers Fun.id)
    in
    match eligible with
    | [] -> return None
    | is ->
        let* i = oneofl is in
        let max_delta = min 500_000_000 (Mutez.to_int env.params.k) in
        let+ delta = int_range 1 max_delta in
        Some (ExternalStake (i, delta))

(** Generate SelfUnstake tau: baker has some self-stake to withdraw. *)
let genopt_self_unstake (_env : env) (sigma : StakingModel.staking_state) :
    step optgen =
  let open StakingModel in
  let self = sigma.stk_self_stake in
  let max_tau = Mutez.(self - minimal_stake_mutez) in
  if Mutez.(max_tau <= zero) then return None
  else
    let+ tau = int_range 1 (Mutez.to_int max_tau) in
    Some (SelfUnstake tau)

(** Generate ExternalUnstake (i, tau_tez) for some staker [i] holding shares.
    A.3 Session 3: picks uniformly from stakers with [bal > 0].
    Maximum tez = [do_redeem(bal_i, sf, ts)]. *)
let genopt_external_unstake (_env : env) (sigma : StakingModel.staking_state) :
    step optgen =
  let open StakingModel in
  let sf = sigma.stk_staked_frozen in
  let ts = sigma.stk_total_shares in
  if Mutez.(sf <= zero) || Shares.(ts <= zero) then return None
  else
    let eligible =
      Stdlib.List.filter
        (fun i ->
          let bal = staker_lookup (nth_staker_addr i) sigma.stk_ledger in
          Shares.(bal > zero))
        (Stdlib.List.init n_stakers Fun.id)
    in
    match eligible with
    | [] -> return None
    | is ->
        let* i = oneofl is in
        let bal = staker_lookup (nth_staker_addr i) sigma.stk_ledger in
        let max_tez = do_redeem bal sf ts in
        if Mutez.(max_tez <= zero) then return None
        else
          let+ tau_tez = int_range 1 (Mutez.to_int max_tez) in
          Some (ExternalUnstake (i, tau_tez))

(** TickCycle requires baker >= minimal_stake_mutez so the baking distribution
    remains non-empty when cycle_end computes rights for the next period.
    (Strictly [minimal_stake_mutez] is enough here; baking_safe_minimum_mutez
    is only needed by unstake generators.) *)
let genopt_tick_cycle (_env : env) (sigma : StakingModel.staking_state) :
    step optgen =
  if StakingModel.Mutez.(sigma.stk_self_stake >= minimal_stake_mutez) then
    return (Some TickCycle)
  else return None

(** Finalize is only valid when there are matured queue entries.  Stage
    A+C (2026-04-30): [cycle] is now an explicit argument (was
    [sigma.stk_cycle]). *)
let genopt_finalize (env : env) (cycle : StakingModel.Cycle.t)
    (sigma : StakingModel.staking_state) : step optgen =
  if SymbolicMachine.has_matured env cycle sigma then return (Some Finalize)
  else return None

(** Generate ChangeDelegate (T7) for some staker holding shares.
    A.3 Session 3: picks uniformly from stakers with [bal > 0]. *)
let genopt_change_delegate (_env : env) (sigma : StakingModel.staking_state) :
    step optgen =
  let open StakingModel in
  let eligible =
    Stdlib.List.filter
      (fun i ->
        let bal = staker_lookup (nth_staker_addr i) sigma.stk_ledger in
        Shares.(bal > zero))
      (Stdlib.List.init n_stakers Fun.id)
  in
  match eligible with
  | [] -> return None
  | is ->
      let+ i = oneofl is in
      Some (ChangeDelegate i)

(** Generate SetDelegate (T8) for some staker NOT yet registered.
    Guards (A.3 Session 3, 2026-04-23):
    - ∃ i such that [staker_addrs.(i) ∉ stk_delegated_set] — avoid no-op
      re-registration; pick a fresh staker uniformly among unregistered;
    - ¬(stk_staked_frozen = 0 ∧ stk_total_shares > 0) — C14 fully-slashed. *)
let genopt_set_delegate (_env : env) (sigma : StakingModel.staking_state) :
    step optgen =
  let open StakingModel in
  let fully_slashed =
    Mutez.(sigma.stk_staked_frozen = zero)
    && Shares.(sigma.stk_total_shares > zero)
  in
  if fully_slashed then return None
  else
    let eligible =
      Stdlib.List.filter
        (fun i ->
          not (Stdlib.List.mem (nth_staker_addr i) sigma.stk_delegated_set))
        (Stdlib.List.init n_stakers Fun.id)
    in
    match eligible with
    | [] -> return None
    | is ->
        let+ i = oneofl is in
        Some (SetDelegate (i, 0))

(** Generate Denounce m: pick a cycle m within the denounce window
    [cycle - r + 1, cycle].  Symbolic-only — not used in gen_steps.
    Stage A+C (2026-04-30): [cycle] threaded explicitly. *)
let genopt_denounce (env : env) (cycle : StakingModel.Cycle.t)
    (sigma : StakingModel.staking_state) : step optgen =
  let r = env.params.r in
  let cycle_i = StakingModel.Cycle.to_int cycle in
  (* Valid: m + r > cycle  ↔  m >= cycle - r + 1 *)
  let m_min = max 0 (cycle_i - r + 1) in
  let m_max = cycle_i in
  if sigma.StakingModel.stk_forbidden || sigma.StakingModel.stk_deactivated then
    return None
  else if m_min > m_max then return None
  else
    let+ m = int_range m_min m_max in
    Some (Denounce m)

(** Generate Denounce for the CURRENT cycle (m = sigma.stk_cycle).
    Guards: baker not already forbidden; [self_stake >= baking_safe_minimum_mutez]
    so the fork blocks can find a round-0 slot in the two-baker setup;
    [slash_hist[m] < 100]; snapshot at [m] is non-zero (otherwise the
    Denounce would be a no-op).

    Arithmetic correctness: the model is Zarith-widened and
    [SharesProtocol.v] proves all slash-related formulas match the
    protocol; no overflow gate is needed. *)
let genopt_denounce_val (_env : env) (cycle : StakingModel.Cycle.t)
    (sigma : StakingModel.staking_state) : step optgen =
  let open StakingModel in
  if sigma.stk_forbidden then return None
  else if sigma.stk_deactivated then return None
  else if Mutez.(sigma.stk_self_stake < baking_safe_minimum_mutez) then
    (* Fork baking needs baker1 to find a round-0 slot within
       default_max_round = 64; below ~15B self-stake the search may fail
       due to baker2's 200B dominance. *)
    return None
  else
    (* Stage A+C (2026-04-30): [m] is now [cycle] (network-supplied). *)
    let m = cycle in
    if Pct.(cmap_get_pct m sigma.stk_slash_hist >= of_int 10000) then return None
    else
      let b = cmap_get_tez m sigma.stk_initial_frz in
      if Mutez.(b = zero) then return None
      else return (Some (Denounce (Cycle.to_int m)))
(* Retired 2026-04-21 session 6: the gate was a proxy for Finding 3,
         which turned out to be a test-harness bug (double [shares_of_tez]
         in [SymbolicMachine.apply_step] for ExternalUnstake).  Fixed at
         the source; Zarith widening + [SharesProtocol.v] proofs (mint,
         redeem, shares_of_tez [uncapped], allowed_ext, slash_split,
         slash_pct_db, slash_pct_da_exact, slash_pct_da_bounded) now
         cover the arithmetic correctness.  Any new divergence should be
         investigated and recorded in
         [project_staking_differential_findings.md]. *)

(** Step generators for validation scenarios (includes Denounce when
    overflow-safe; ChangeDelegate enabled 2026-04-23 after Finding 6
    spec extension and subsequent master merge).

    Guards interacting to keep lockstep valid when ChangeDelegate
    fires in random PBT:
    - [genopt_change_delegate] self-gates on [bal > 0] (staker has
      shares); returns None post-CD so the step emits at most once
      per scenario.
    - [genopt_external_stake] self-gates on [staker_addr ∈ stk_delegated_set]
      (Finding 6 + A.3 multi-staker).  Scenarios that emit ChangeDelegate
      then stop emitting ExternalStake for the remainder, matching proto's
      undelegated-stake rejection. *)
let genopt_step (env : env) (cycle : StakingModel.Cycle.t)
    (sigma : StakingModel.staking_state) : step optgen =
  genopt_oneof
    [
      genopt_self_stake env sigma;
      genopt_self_stake env sigma;
      genopt_external_stake env sigma;
      genopt_external_stake env sigma;
      genopt_self_unstake env sigma;
      genopt_external_unstake env sigma;
      genopt_tick_cycle env sigma;
      genopt_tick_cycle env sigma;
      genopt_finalize env cycle sigma;
      genopt_denounce_val env cycle sigma;
      genopt_change_delegate env sigma;
      genopt_set_delegate env sigma;
    ]

(** Combined step generator for symbolic scenarios (includes Denounce).
    Used by gen_steps_sym and test_sym_no_crash. *)
let genopt_step_sym (env : env) (cycle : StakingModel.Cycle.t)
    (sigma : StakingModel.staking_state) : step optgen =
  genopt_oneof
    [
      genopt_self_stake env sigma;
      genopt_self_stake env sigma;
      genopt_external_stake env sigma;
      genopt_external_stake env sigma;
      genopt_self_unstake env sigma;
      genopt_external_unstake env sigma;
      genopt_tick_cycle env sigma;
      genopt_tick_cycle env sigma;
      genopt_finalize env cycle sigma;
      genopt_denounce env cycle sigma;
      genopt_change_delegate env sigma;
      genopt_set_delegate env sigma;
    ]

(* =========================================================================
   Scenario-level generators
   ========================================================================= *)

(** Generate a step list of length at most [size] starting from [sigma]
    at [cycle].  Uses [genopt_step] which includes Denounce (subject to
    overflow guard).  Stage A+C (2026-04-30): cycle is threaded
    explicitly through the recursion (was [sigma.stk_cycle]); the
    intermediate network_state is built with [current_cycle] tracked
    via [SymbolicMachine.apply_step]'s output. *)
let gen_steps (env : env) (cycle0 : StakingModel.Cycle.t)
    (sigma : StakingModel.staking_state) (size : int) : step list QCheck2.Gen.t
    =
  let rec inner (n : StakingModel.network_state) size rand =
    if size <= 0 then []
    else
      let sigma_n = StakingModel.net_lookup baker_addr n in
      let cycle_n = n.StakingModel.current_cycle in
      let s_opt =
        QCheck2.Gen.generate1 ~rand (genopt_step env cycle_n sigma_n)
      in
      match s_opt with
      | None -> []
      | Some s ->
          let n' = SymbolicMachine.apply_step env n s in
          s :: inner n' (size - 1) rand
  in
  let n0 =
    StakingModel.net_update
      baker_addr
      sigma
      {
        StakingModel.bakers = [];
        current_cycle = cycle0;
        net_selection = [];
        net_consensus = [];
      }
  in
  QCheck2.Gen.make_primitive ~gen:(inner n0 size) ~shrink:shrink_list

(** Like [gen_steps] but uses [genopt_step_sym] (includes Denounce + ChangeDelegate).
    Only safe for SymbolicMachine — never feed to ValidationMachine. *)
let gen_steps_sym (env : env) (cycle0 : StakingModel.Cycle.t)
    (sigma : StakingModel.staking_state) (size : int) : step list QCheck2.Gen.t
    =
  let rec inner (n : StakingModel.network_state) size rand =
    if size <= 0 then []
    else
      let sigma_n = StakingModel.net_lookup baker_addr n in
      let cycle_n = n.StakingModel.current_cycle in
      let s_opt =
        QCheck2.Gen.generate1 ~rand (genopt_step_sym env cycle_n sigma_n)
      in
      match s_opt with
      | None -> []
      | Some s ->
          let n' = SymbolicMachine.apply_step env n s in
          let rest = inner n' (size - 1) rand in
          s :: rest
  in
  let n0 =
    StakingModel.net_update
      baker_addr
      sigma
      {
        StakingModel.bakers = [];
        current_cycle = cycle0;
        net_selection = [];
        net_consensus = [];
      }
  in
  QCheck2.Gen.make_primitive ~gen:(inner n0 size) ~shrink:shrink_list

(** Build a dummy env for symbolic-only tests (no concrete block needed).
    [SymbolicMachine.apply_step] uses only [env.params]. *)
let make_sym_env ?(params = default_params) () : env =
  let acct = Account.new_account () in
  let contract = Contract.Implicit acct.pkh in
  (* A.3 Session 3: env.stakers is a list; for symbolic-only scenarios we
     repeat the same dummy account n_stakers times (the SymbolicMachine
     never touches [env.stakers], so this is fine). *)
  let stakers_acct = Stdlib.List.init n_stakers (fun _ -> acct) in
  let stakers = Stdlib.List.init n_stakers (fun _ -> contract) in
  {
    baker = contract;
    baker_pkh = acct.pkh;
    second_baker_pkh = acct.pkh;
    (* unused in symbolic tests *)
    third_baker_pkh = acct.pkh;
    (* Phase 6.1: unused in symbolic tests *)
    bakers = Stdlib.List.init 3 (fun _ -> contract);
    baker_pkhs = Stdlib.List.init 3 (fun _ -> acct.pkh);
    stakers;
    stakers_acct;
    params;
    (* Phase 6.6.2.b: SymbolicMachine doesn't bake blocks, so test_constants
       is a placeholder here — the [ValidationMachine.apply_step] reward
       injection that uses it never runs in symbolic-only paths. *)
    test_constants;
  }

(** Build the initial symbolic state from [specs].
    Baker's total stake = genesis_baker_stake_mutez + specs.baker_self_stake,
    matching the concrete initial state in [build]. *)
let init_sigma ?(params = default_params) (specs : specs) :
    StakingModel.staking_state =
  let open StakingModel in
  let total_baker =
    Mutez.(genesis_baker_stake_mutez + Mutez.of_int specs.baker_self_stake)
  in
  (* A.3 Session 2 (2026-04-23): explicit T8 emission replaces the Session 1
     pre-seed.  [do_set_delegate] registers the staker with [stk_delegated_set],
     which is required before any external [do_stake]. *)
  let sigma =
    match
      do_stake params.k baker_addr baker_addr total_baker initial_staking_state
    with
    | Some s -> s
    | None ->
        raise
          (Failure
             (Format.asprintf
                "init_sigma: baker total_stake %a failed"
                Mutez.pp
                total_baker))
  in
  let sigma =
    match do_set_delegate baker_addr staker_addr sigma with
    | Some s -> s
    | None -> raise (Failure "init_sigma: do_set_delegate failed")
  in
  match
    do_stake
      params.k
      baker_addr
      staker_addr
      (Mutez.of_int specs.staker_amount)
      sigma
  with
  | Some s -> s
  | None ->
      raise
        (Failure
           (Format.asprintf
              "init_sigma: staker_amount %d failed"
              specs.staker_amount))

(** Generate a [specs] with amounts suitable for the default params. *)
let gen_specs : specs QCheck2.Gen.t =
  let+ baker_self_stake = int_range 200_000_000 2_000_000_000
  and+ staker_amount = int_range 100_000_000 500_000_000 in
  {baker_self_stake; staker_amount}

(** Full symbolic scenario: (specs, initial sigma, env, step list).
    Uses [gen_steps_sym] so Denounce steps can appear. *)
let gen_symbolic_scenario ?(size = 20) () :
    (specs * StakingModel.staking_state * env * step list) QCheck2.Gen.t =
  let* specs = gen_specs in
  let env = make_sym_env () in
  let sigma0 = init_sigma specs in
  (* Stage A+C (2026-04-30): symbolic-only path uses cycle 0 as the
     initial network cycle; the SymbolicMachine doesn't need lockstep
     with proto, so any nonneg starting cycle is fine. *)
  let+ steps = gen_steps_sym env StakingModel.Cycle.zero sigma0 size in
  (specs, sigma0, env, steps)

(** Pretty-print a step list for QCheck2 output. *)
let pp_scenario fmt steps =
  Format.(
    fprintf
      fmt
      "@[<v>[@ %a@ ]@]"
      (pp_print_list ~pp_sep:(fun fmt () -> fprintf fmt "@ ; ") pp_step)
      steps)

let print_scenario = Format.asprintf "%a" pp_scenario
