(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(*****************************************************************************)

let init ~rollup_node_data_dir =
  let open Octez_smart_rollup_node_store in
  Store.init Read_only ~data_dir:rollup_node_data_dir

let close store =
  let open Octez_smart_rollup_node_store in
  Store.close store

let open_irmin_context ~rollup_node_data_dir =
  let context_dir = Filename.concat rollup_node_data_dir "context" in
  Pvm.Context.load
    (module Pvm.Irmin_context)
    ~cache_size:100_000
    Read_only
    context_dir

let fetch_l2_block_info store level =
  let open Lwt_result_syntax in
  let open Octez_smart_rollup_node_store in
  let* l2_block = Store.L2_blocks.find_by_level store level in
  match l2_block with
  | None -> return_none
  | Some block ->
      let context_hash = block.header.context in
      let* messages_opt =
        Store.Messages.find store block.header.inbox_witness
      in
      let messages = Option.value ~default:[] messages_opt in
      return_some (context_hash, messages)
