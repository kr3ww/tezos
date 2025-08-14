(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(*****************************************************************************)

include Lib
open Caqti_type.Std
open Request

let select_block =
  (int ->! string) @@ {eos|SELECT block FROM blocks WHERE level=?|eos}

let get_block conn level =
  with_connection conn @@ fun conn -> Db.find conn select_block level

let select_blueprint =
  (int ->! t2 string int64)
  @@ {eos|SELECT payload, timestamp FROM blueprints WHERE id=?|eos}

let get_blueprint conn level =
  with_connection conn @@ fun conn -> Db.find conn select_blueprint level

let select_transactions =
  (int ->* t6 string string string (option string) string string)
  @@ {eos|SELECT block_hash, index_, from_, to_, receipt_fields, object_fields FROM transactions WHERE block_number=?|eos}

let get_transactions conn level =
  with_connection conn @@ fun conn ->
  Db.collect_list conn select_transactions level

let get_top_level =
  (unit ->! int) @@ {|SELECT id FROM blueprints ORDER BY id DESC LIMIT 1|}

let get_top_level conn =
  with_connection conn @@ fun conn -> Db.find conn get_top_level ()

let select_context_hash =
  (int ->! string)
  @@ {eos|SELECT context_hash FROM context_hashes WHERE id=?|eos}

let get_context_hash conn level =
  with_connection conn @@ fun conn -> Db.find conn select_context_hash level

let setup_apply_blueprint conn level =
  let _ = Random.init level in
  let* block = get_block conn level in
  let* payload, timestamp = get_blueprint conn level in
  let* transaction_list = get_transactions conn level in
  let* context_hash = get_context_hash conn level in
  return (block, payload, timestamp, transaction_list, context_hash)

let setup data_dir block_number =
  let config =
    {Octez_telemetry.Opentelemetry_config.default with enable = true}
  in
  let*! () =
    Octez_telemetry.Opentelemetry_setup.setup
      ~data_dir
      ~service_namespace:"evm_node_tooling_benchmark"
      ~service_name:"bench"
      config
  in
  let read_perm = Read_only {pool_size = 1} in
  let* read_store =
    Evm_store.init ?max_conn_reuse_count:None ~data_dir ~perm:read_perm ()
  in
  let* base_insert_level =
    use_with_transaction read_store @@ fun conn ->
    let* level = get_top_level conn in
    return level
  in
  let select_level =
    match block_number with Some x -> x | None -> base_insert_level
  in
  let* block, payload, timestamp, transaction_list, context_hash =
    use_with_transaction read_store @@ fun conn ->
    let* block, payload, timestamp, transaction_list, context_hash =
      setup_apply_blueprint conn select_level
    in
    return (block, payload, timestamp, transaction_list, context_hash)
  in
  let* history_mode =
    use_with_transaction read_store @@ fun conn ->
    let* history_mode = Evm_store.Metadata.get_history_mode conn in
    return history_mode
  in
  let benchmark_perm = Read_write in
  let benchmark_data_dir = data_dir ^ "/benchmark" in
  let*! _ = Lwt_utils_unix.create_dir benchmark_data_dir in
  let* write_store =
    Evm_store.init
      ?max_conn_reuse_count:None
      ~data_dir:benchmark_data_dir
      ~perm:benchmark_perm
      ()
  in
  let* _ =
    use_with_transaction write_store @@ fun conn ->
    let* () = Evm_store.Metadata.store_history_mode conn history_mode in
    return_unit
  in
  return
    ( write_store,
      base_insert_level,
      block,
      payload,
      timestamp,
      transaction_list,
      context_hash )
