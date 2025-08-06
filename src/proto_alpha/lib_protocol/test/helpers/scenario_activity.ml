(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Nomadic Labs, <contact@nomadic-labs.com>               *)
(*                                                                           *)
(*****************************************************************************)

open State
open State_account

let update_activity_aux constants activity_cycle account =
  let consensus_rights_delay =
    constants.Protocol.Alpha_context.Constants.Parametric.consensus_rights_delay
  in
  let tolerated_inactivity_period =
    constants
      .Protocol.Alpha_context.Constants.Parametric
       .tolerated_inactivity_period_low
  in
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

let update_activity name _block state activity_cycle : State.t =
  State.update_account_f
    name
    (update_activity_aux state.constants activity_cycle)
    state
