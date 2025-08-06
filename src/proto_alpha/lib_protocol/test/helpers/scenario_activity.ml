(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Nomadic Labs, <contact@nomadic-labs.com>               *)
(*                                                                           *)
(*****************************************************************************)

open State
open State_account

(* Returns the total staking power of delegates considered in the
   model using the staking power from the protocol's context *)
let total_staking_power (state : State.t) block activity_cycle =
  let open Lwt_result_syntax in
  String.Map.fold_es
    (fun _ account acc ->
      let* power =
        Context.Delegate.staking_power_for_cycle
          (B block)
          activity_cycle
          account.pkh
      in
      return Tez_helpers.(acc +! of_mutez power))
    state.account_map
    Tez_helpers.zero

(* Returns the tolerated inactivity period depending on the delegate's
   stake *)
let tolerated_inactivity_period ~block ~state name activity_cycle =
  let open Lwt_result_syntax in
  let account = find_account name state in
  let tolerance_threshold =
    state.State.constants.tolerated_inactivity_period_threshold
  in
  let tolerance_low = state.State.constants.tolerated_inactivity_period_low in
  let tolerance_high = state.State.constants.tolerated_inactivity_period_high in
  if Cycle.(activity_cycle = root) then return tolerance_low
  else
    let* staking_power =
      Context.Delegate.staking_power_for_cycle
        (B block)
        activity_cycle
        account.pkh
    in
    let* total_staking_power = total_staking_power state block activity_cycle in
    let compare_stake_ratio_with_threshold =
      Int64.(
        compare
          (div
             (mul 1000L staking_power)
             (Tez_helpers.to_mutez total_staking_power))
          (of_int tolerance_threshold))
    in
    let tolerated_inactivity_period =
      if Compare.Int.(compare_stake_ratio_with_threshold > 0) then tolerance_low
      else tolerance_high
    in
    (* Log.debug *)
    (*   "%s: stake ratio: %f. tolerated_inactivity_period: %d@." *)
    (*   name *)
    (*   (Int64.to_float staking_power *)
    (*   /. Int64.to_float (Tez.to_mutez total_staking_power)) *)
    (*   tolerated_inactivity_period ; *)
    return tolerated_inactivity_period

let update_activity_aux ~block ~state activity_cycle name :
    account_state tzresult Lwt.t =
  let open Lwt_result_syntax in
  let consensus_rights_delay =
    state.constants
      .Protocol.Alpha_context.Constants.Parametric.consensus_rights_delay
  in
  let+ tolerated_inactivity_period =
    tolerated_inactivity_period ~block ~state name activity_cycle
  in
  let account = State.find_account name state in
  match account.last_seen_activity with
  | None ->
      {
        account with
        last_seen_activity =
          Some (Cycle.add activity_cycle consensus_rights_delay);
      }
  | Some last_seen_activity_cycle ->
      let activity_cycle =
        (* When a delegate is initialized or reactivated (either from
           [set_delegate] or participating in the consensus again), we
           put extra [consensus_rights_delay] cycles in the future to
           account for its extended grace period *)
        if
          Cycle.(
            add last_seen_activity_cycle tolerated_inactivity_period
            < activity_cycle)
        then Cycle.add activity_cycle consensus_rights_delay
        else activity_cycle
      in
      {
        account with
        last_seen_activity =
          Some Cycle.(max last_seen_activity_cycle activity_cycle);
      }

let update_activity name block state activity_cycle : State.t tzresult Lwt.t =
  let open Lwt_result_syntax in
  let* baker_acc = update_activity_aux ~block ~state activity_cycle name in
  let account_map = String.Map.add name baker_acc state.account_map in
  return {state with account_map}
