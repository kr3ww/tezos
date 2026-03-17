(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

open Tezt_core
open Tezt_core.Base
open Tezt_tezos

let parameter_check ~next json name expected =
  let value = JSON.(json |-> name |> as_int) in
  if value <> expected then
    Test.fail
      "%s: unexpected %s value, got %d, expected %d"
      (if next then "Next proto" else "Current proto")
      name
      value
      expected

let check_ff json name expected =
  let value = JSON.(json |-> name |> as_bool) in
  if value <> expected then Test.fail "%s should be %b" name expected

let list_parameter_check json name expected =
  let value = JSON.(json |-> name |> as_list |> List.map as_int) in
  if value <> expected then
    Test.fail
      "Next proto: unexpected %s value, got [%s], expected [%s]"
      name
      (String.concat "; " (List.map string_of_int value))
      (String.concat "; " (List.map string_of_int expected))

let parameters_checks (state : Tezt_migration_registry.Register.state) =
  match state.network with
  | `Mainnet -> (
      match (state.protocol_parameters, state.next_protocol_parameters) with
      | Some parameters, Some next_parameters ->
          (* Feature flag checks *)
          check_ff next_parameters "tz5_account_enable" false ;
          check_ff next_parameters "native_contracts_enable" false ;
          check_ff next_parameters "swrr_new_baker_lottery_enable" false ;
          (* DAL parameter checks: before migration (protocol T) *)
          let dal_before = JSON.(parameters |-> "dal_parametric") in
          parameter_check ~next:false dal_before "attestation_lag" 8 ;
          parameter_check ~next:false dal_before "number_of_slots" 32 ;
          (* DAL parameter checks: after migration (protocol Alpha) *)
          let dal_after = JSON.(next_parameters |-> "dal_parametric") in
          parameter_check ~next:true dal_after "attestation_lag" 5 ;
          list_parameter_check dal_after "attestation_lags" [1; 2; 3; 4; 5] ;
          check_ff dal_after "dynamic_lag_enable" true ;
          parameter_check ~next:true dal_after "number_of_slots" 160
      | None, _ ->
          Test.fail
            "Current protocol parameters not retrieved, impossible to do the \
             checks"
      | _, None ->
          Test.fail
            "Next protocol parameters not retrieved, impossible to do the \
             checks")
  | _ -> ()

let checks (state : Tezt_migration_registry.Register.state) current_level =
  let open Lwt_syntax in
  let* () =
    (* Store the content of the 10 blocks before and after the migration block *)
    if
      current_level >= state.migration_level - 10
      && current_level <= state.migration_level + 10
    then (
      Log.info "Retrieving block %d data." current_level ;
      RPC.get_chain_block ()
      |> RPC_core.call_json (Node.as_rpc_endpoint state.node)
      |> Lwt.map (fun {RPC_core.body; _} ->
             JSON.encode_to_file
               (state.artifacts_dir_path // sf "%d.json" current_level)
               body))
    else Lwt.return_unit
  in
  let* () =
    if current_level = state.migration_level - 10 then (
      Log.info "Retrieving current protocol constants." ;
      let* parameters =
        RPC.get_chain_block_context_constants_parametric ()
        |> RPC_core.call_json (Node.as_rpc_endpoint state.node)
        |> Lwt.map (fun {RPC_core.body; _} -> body)
      in
      state.protocol_parameters <- Some parameters ;
      JSON.encode_to_file
        (state.artifacts_dir_path // "protocol_constants_before_migration.json")
        parameters ;
      Lwt.return_unit)
    else Lwt.return_unit
  in
  let* () =
    if current_level = state.migration_level + 10 then (
      Log.info "Retrieving next protocol constants." ;
      let* parameters =
        RPC.get_chain_block_context_constants_parametric ()
        |> RPC_core.call_json (Node.as_rpc_endpoint state.node)
        |> Lwt.map (fun {RPC_core.body; _} -> body)
      in
      state.next_protocol_parameters <- Some parameters ;
      JSON.encode_to_file
        (state.artifacts_dir_path // "protocol_constants_after_migration.json")
        parameters ;
      parameters_checks state ;
      (* Perform specific Alpha checks *)
      return_unit)
    else Lwt.return_unit
  in
  Lwt.return state

let () = Tezt_migration_registry.Register.register ~title:"Alpha: checks" checks
