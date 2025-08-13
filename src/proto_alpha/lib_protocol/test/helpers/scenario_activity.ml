(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Nomadic Labs, <contact@nomadic-labs.com>               *)
(*                                                                           *)
(*****************************************************************************)

open State_account
open State

(* Returns the tolerated inactivity period depending on the delegate's
   stake *)
let tolerated_inactivity_period ~block ~state _activity_cycle account =
  let open Lwt_result_syntax in
  let tolerance_threshold =
    state.State.constants.tolerated_inactivity_period_threshold
  in
  let tolerance_low = state.State.constants.tolerated_inactivity_period_low in
  let tolerance_high = state.State.constants.tolerated_inactivity_period_high in
  let current_cycle = Block.current_cycle block in
  if Cycle.(current_cycle = root) then return tolerance_low
  else
    let* total_stake, delegate_stake =
      Context.Delegate.stake_info (B block) account.pkh
    in
    match delegate_stake with
    | None -> return tolerance_low
    | Some delegate_stake ->
        let compare_stake_ratio_with_threshold =
          Int64.(
            compare
              (div (mul 1000L delegate_stake) total_stake)
              (of_int tolerance_threshold))
        in
        let tolerated_inactivity_period =
          if Compare.Int.(compare_stake_ratio_with_threshold > 0) then
            tolerance_low
          else tolerance_high
        in
        Log.info
          ~color:Log.Color.FG.blue
          "%a: [stake_info: delegate_stake = %Ld; total_stake = %Ld] stake \
           ratio: %f. tolerated_inactivity_period: %d@."
          Signature.Public_key_hash.pp_short
          account.pkh
          delegate_stake
          total_stake
          (Int64.to_float delegate_stake /. Int64.to_float total_stake)
          tolerated_inactivity_period ;
        return tolerated_inactivity_period

let has_minimal_stake ~block account =
  let open Lwt_result_syntax in
  let+ current_baking_power =
    Context.get_current_baking_power (B block) account.pkh
  in
  let total_baking_power = Tez.of_mutez current_baking_power in
  let res = total_baking_power >= block.constants.minimal_stake in
  Log.debug
    ~color:Log.Color.FG.green
    "has_minimal_stake = %s@."
    (if res then "True" else "False") ;
  res

let has_minimal_frozen_stake ~(block : Block.t) account =
  let total_staked_after_limits =
    current_total_frozen_deposits_with_limits account
  in
  let res = total_staked_after_limits >= block.constants.minimal_frozen_stake in
  Log.debug
    ~color:Log.Color.FG.green
    "has_minimal_frozen_stake = %s@."
    (if res then "True" else "False") ;
  res

let has_minimal_frozen_stake_and_stake ~(block : Block.t) account =
  let open Lwt_result_syntax in
  let+ has_minimal_stake = has_minimal_stake ~block account in
  has_minimal_stake && has_minimal_frozen_stake ~block account

let is_inactive ~block ~state current_activity_cycle account =
  let open Lwt_result_syntax in
  let+ tolerated_inactivity_period =
    tolerated_inactivity_period ~block ~state current_activity_cycle account
  in
  Log.debug
    ~color:Log.Color.FG.green
    "tolerated_inactivity_period = %d@."
    tolerated_inactivity_period ;
  match account.last_seen_activity with
  | None -> assert false (* delegates have a minimum activity cycle *)
  | Some last_seen_activity_cycle ->
      Cycle.(
        add last_seen_activity_cycle tolerated_inactivity_period
        < current_activity_cycle)

(* let is_active_with_minimal_stake ~block ~state current_activity_cycle account = *)
(*   let open Lwt_result_syntax in *)
(*   let* is_inactive = is_inactive ~block ~state current_activity_cycle account in *)
(*   if is_inactive then return false *)
(*   else *)
(*     (\* it is active but does not have enough stake => tolerated_inactivity_period = 12 *\) *)
(*     has_minimal_stake ~block account *)

let update_activity_account ~block ~state current_activity_cycle name :
    account_state tzresult Lwt.t =
  let open Lwt_result_syntax in
  let consensus_rights_delay =
    state.constants
      .Protocol.Alpha_context.Constants.Parametric.consensus_rights_delay
  in
  let account = State.find_account name state in
  let* last_seen_activity =
    (* When a delegate is initialized or reactivated (either from
       [set_delegate] or participating in the consensus again), we put
       extra [consensus_rights_delay] cycles in the future to account
       for its extended grace period *)
    match account.last_seen_activity with
    | None -> return @@ Cycle.add current_activity_cycle consensus_rights_delay
    | Some last_seen_activity_cycle ->
        let* is_inactive =
          is_inactive ~block ~state current_activity_cycle account
        in
        let updated =
          if is_inactive then
            Cycle.add current_activity_cycle consensus_rights_delay
          else current_activity_cycle
        in
        return @@ Cycle.max last_seen_activity_cycle updated
  in
  return {account with last_seen_activity = Some last_seen_activity}

let update_activity ~block ~state current_activity_cycle name :
    State.t tzresult Lwt.t =
  let open Lwt_result_syntax in
  let* baker_acc =
    update_activity_account ~block ~state current_activity_cycle name
  in
  let account_map = String.Map.add name baker_acc state.account_map in
  return {state with account_map}
