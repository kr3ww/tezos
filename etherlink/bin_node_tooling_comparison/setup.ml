(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(*****************************************************************************)

include Lib
open Caqti_type.Std
open Request

let perm = Read_write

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

let setup path block_number =
  let migration_code _ = return_unit in
  let* store = init ~path ~perm ?max_conn_reuse_count:None migration_code in
  let* base_insert_level =
    use_with_transaction store @@ fun conn ->
    let* level = get_top_level conn in
    return level
  in
  let select_level =
    match block_number with Some x -> x | None -> base_insert_level
  in
  let* block, payload, timestamp, transaction_list, context_hash =
    use_with_transaction store @@ fun conn ->
    let* block, payload, timestamp, transaction_list, context_hash =
      setup_apply_blueprint conn select_level
    in
    return (block, payload, timestamp, transaction_list, context_hash)
  in
  return
    ( store,
      base_insert_level,
      block,
      payload,
      timestamp,
      transaction_list,
      context_hash )
