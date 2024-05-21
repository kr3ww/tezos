(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2024 TriliTech <contact@trili.tech>                         *)
(*                                                                           *)
(*****************************************************************************)

let get_estimated_time_to_next_level chain_store =
  let open Lwt_result_syntax in
  let*! cur_block = Store.Chain.current_head chain_store in
  let* ctx = Store.Block.context chain_store cur_block in
  let curr_header = Store.Block.shell_header cur_block in
  let* pred_block = Store.Block.read_predecessor chain_store cur_block in
  let pred_header = Store.Block.shell_header pred_block in
  let*! proto_hash = Context_ops.get_protocol ctx in
  let plugin_opt = Protocol_plugin.find_http_cache_headers proto_hash in
  match plugin_opt with
  | None -> return_none
  | Some (module Http_cache_headers) -> (
      let*! round_end_opt =
        Http_cache_headers.get_round_end_time ~curr_header ~pred_header ctx
      in
      let now = Time.System.now () in
      match round_end_opt with
      | Some round_end ->
          if round_end < now then
            (* If the round has ended, then the next level block is late.
               We cannot be sure when it will arrive. *)
            return_none
          else
            let timespan = Ptime.diff round_end now in
            return_some timespan
      | None -> return_none)

let get_estimated_time_to_next_level ~chain_alias node =
  let open Lwt_result_syntax in
  let chain_id = Chain_services.parse_chain chain_alias in
  match chain_id with
  | Ok chain_id -> (
      let store = Node.get_store node in
      let*! res =
        let*! chain_id = Chain_directory.get_chain_id store chain_id in
        let* chain_store = Store.get_chain_store store chain_id in
        get_estimated_time_to_next_level chain_store
      in
      match res with
      | Ok timespan_opt -> Lwt.return timespan_opt
      | Error _ -> Lwt.return None)
  | Error _ -> Lwt.return None

let get_block_hash ~chain_alias ~block_alias node =
  let open Lwt_result_syntax in
  let chain_id = Chain_services.parse_chain chain_alias in
  let block_id = Block_services.parse_block block_alias in
  match (chain_id, block_id) with
  | Ok chain_id, Ok block_id -> (
      let store = Node.get_store node in
      let*! res =
        let*! chain_id = Chain_directory.get_chain_id store chain_id in
        let* chain_store = Store.get_chain_store store chain_id in
        let* block = Store.Chain.block_of_identifier chain_store block_id in
        return (Store.Block.hash block)
      in
      match res with
      | Ok block_hash -> Lwt.return_some block_hash
      | Error _ -> Lwt.return_none)
  | _ -> Lwt.return_none
