(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

open Tezt_core
open Tezt_core.Base
open Tezt_tezos

let tz5_checks (state : Tezt_migration_registry.Register.state) current_level =
  let open Lwt_syntax in
  let* () =
    let start_level = state.migration_level + 5 in
    let end_level = state.migration_level + 15 in
    if current_level >= start_level && current_level <= end_level then
      match current_level - (state.migration_level + start_level) with
      | 0 ->
          let* tz5_key =
            Client.gen_and_show_keys
              ~alias:"tz5_key"
              ~sig_alg:"mldsa44"
              state.client
          in
          let* rich = Client.show_address ~alias:"rich" state.client in
          let p_set_consensus_key =
            Client.spawn_set_consensus_key
              ~account:rich.alias
              ~key:tz5_key.alias
              state.client
          in
          (* The key tz5Wuo3AT8h62aAXqBi4H2NJYZSeXBkpENtq cannot be set as a consensus key because it is a ML-DSA-44 key. *)
          let* () = Tezt_wrapper.Process.check_error p_set_consensus_key in
          Client.transfer
            ~amount:(Tez.of_int 10_000)
            ~giver:rich.alias
            ~receiver:tz5_key.alias
            state.client
      | 2 ->
          let* tz5_key = Client.show_address ~alias:"tz5_key" state.client in
          let* rich = Client.show_address ~alias:"rich" state.client in
          let p_set_delegate =
            Client.spawn_set_delegate
              ~src:rich.alias
              ~delegate:tz5_key.alias
              state.client
          in
          (* The account tz5Wuo3AT8h62aAXqBi4H2NJYZSeXBkpENtq cannot be registered as a delegate because it is an ML-DSA-44 public key hash.*)
          let* () = Tezt_wrapper.Process.check_error p_set_delegate in
          let* () =
            Client.set_delegate
              ~simulation:true
              ~src:tz5_key.alias
              ~delegate:rich.alias
              state.client
          in
          return_unit
      | 4 ->
          let* tz5_key = Client.show_address ~alias:"tz5_key" state.client in
          let* rich = Client.show_address ~alias:"rich" state.client in
          Client.transfer
            ~amount:(Tez.of_int 10)
            ~giver:tz5_key.alias
            ~receiver:rich.alias
            state.client
      | _ -> return_unit
    else return_unit
  in
  return_unit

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

      (* Perform specific Alpha checks *)
      return_unit)
    else Lwt.return_unit
  in
  let* () = tz5_checks state current_level in
  Lwt.return state

let () = Tezt_migration_registry.Register.register ~title:"Alpha: checks" checks
