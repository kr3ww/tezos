(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Nomadic Labs, <contact@nomadic-labs.com>               *)
(*                                                                           *)
(*****************************************************************************)

module Store = Storage.Dal

let get_past_parameters ctxt =
  let open Lwt_result_syntax in
  let+ cell = Store.Past_parameters.find ctxt in
  Option.value ~default:[] cell

let save_parameters ctxt
    (previous_parameters : Constants_parametric_previous_repr.dal)
    ~next_protocol_activation =
  let open Lwt_result_syntax in
  let* past_parameters = get_past_parameters ctxt in
  let previous_parameters : Constants_parametric_repr.dal =
    let Constants_parametric_previous_repr.
          {
            feature_enable;
            incentives_enable;
            number_of_slots;
            attestation_lag;
            attestation_threshold;
            cryptobox_parameters;
            minimal_participation_ratio;
            rewards_ratio;
            traps_fraction;
          } =
      previous_parameters
    in
    {
      feature_enable;
      incentives_enable;
      dynamic_lag_enable = false;
      number_of_slots;
      attestation_lag;
      attestation_lags = [attestation_lag];
      attestation_threshold;
      cryptobox_parameters;
      minimal_participation_ratio;
      rewards_ratio;
      traps_fraction;
    }
  in
  let*! ctxt =
    Store.Past_parameters.add
      ctxt
      (Constants_parametric_repr.
         {dal_parameters = previous_parameters; next_protocol_activation}
      :: past_parameters)
  in
  return ctxt

type parameters_for_level = {
  dal : Constants_parametric_repr.dal;
  effective_attestation_lag : int;
}

(* Internal helper to get DAL parameters without effective_attestation_lag *)
let get_dal_params ctxt level past_parameters =
  let params =
    List.find_map
      (fun Constants_parametric_repr.{dal_parameters; next_protocol_activation}
         ->
        if Raw_level_repr.(level <= next_protocol_activation) then
          Some dal_parameters
        else None)
      (List.rev past_parameters)
  in
  match params with
  | Some params -> params
  | None ->
      let constants = Constants_storage.parametric ctxt in
      constants.dal

(* Compute the effective attestation lag for a given published_level.

   During protocol migrations where the attestation lag decreases (e.g., from 8
   to 5), slots published in the "migration window" are backfilled with
   synthetic lags. For such slots, the effective lag differs from the protocol
   parameters.

   Migration window: For a migration at level n (last block of previous
   protocol) where lag decreases from prev_lag to curr_lag, the window is
   [n - prev_lag + 1, n - curr_lag]. For a slot at published_level P in this
   window, the effective lag is (n + 1) - P.

   Example: T->Alpha migration at level n, lag 8->5:
   - P = n-7: effective_lag = n+1 - (n-7) = 8
   - P = n-6: effective_lag = n+1 - (n-6) = 7
   - P = n-5: effective_lag = n+1 - (n-5) = 6
   - P = n-4: effective_lag = n+1 - (n-4) = 5 *)
let compute_effective_attestation_lag ctxt published_level past_parameters =
  let current_constants = Constants_storage.parametric ctxt in
  let curr_lag = current_constants.dal.attestation_lag in
  (* Check each migration (from newest to oldest) for a decreasing lag *)
  let rec find_effective_lag next_lag = function
    | [] ->
        (* No migration window applies, use normal protocol lag *)
        let dal = get_dal_params ctxt published_level past_parameters in
        dal.attestation_lag
    | Constants_parametric_repr.{dal_parameters; next_protocol_activation}
      :: rest ->
        let prev_lag = dal_parameters.attestation_lag in
        if Compare.Int.(prev_lag > next_lag) then
          (* Lag decreased at this migration - check if published_level is in
             the migration window [n - prev_lag + 1, n - next_lag] *)
          let migration_level = Raw_level_repr.succ next_protocol_activation in
          let window_start =
            Raw_level_repr.sub next_protocol_activation (prev_lag - 1)
          in
          let window_end =
            Raw_level_repr.sub next_protocol_activation next_lag
          in
          match (window_start, window_end) with
          | Some start, Some end_
            when Raw_level_repr.(
                   start <= published_level && published_level <= end_) ->
              (* Effective lag = migration_level - published_level *)
              Int32.to_int (Raw_level_repr.diff migration_level published_level)
          | _ ->
              (* Not in this migration window, check older migrations *)
              find_effective_lag prev_lag rest
        else
          (* Lag did not decrease, check older migrations *)
          find_effective_lag prev_lag rest
  in
  find_effective_lag curr_lag (List.rev past_parameters)

let parameters ctxt level =
  let open Lwt_result_syntax in
  let* past_parameters = get_past_parameters ctxt in
  let dal = get_dal_params ctxt level past_parameters in
  let effective_attestation_lag =
    compute_effective_attestation_lag ctxt level past_parameters
  in
  return {dal; effective_attestation_lag}
