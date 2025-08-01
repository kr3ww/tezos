(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(*****************************************************************************)

include Lib
open Caqti_type.Std
open Request

let select_pending_confirmation =
  (int ->? string) @@ {|SELECT hash FROM pending_confirmations WHERE level = ?|}

let get_pending_confirmation conn level =
  with_connection conn @@ fun conn ->
  Db.find_opt conn select_pending_confirmation level

let insert_blueprint =
  (t3 int string int64 ->. unit)
  @@ {eos|INSERT INTO blueprints (id, payload, timestamp) VALUES (?, ?, ?)|eos}

let store_blueprint conn level payload timestamp =
  with_connection conn @@ fun conn ->
  Db.exec conn insert_blueprint (level, payload, timestamp)

let insert_block =
  (t3 int string string ->. unit)
  @@ {eos|INSERT INTO blocks (level, hash, block) VALUES (?, ?, ?)|eos}

let store_block conn level hash block =
  with_connection conn @@ fun conn ->
  Db.exec conn insert_block (level, hash, block)

let insert_transaction =
  (t8 string int string string string (option string) string string ->. unit)
  @@ {eos|INSERT INTO transactions (block_hash, block_number, index_, hash, from_, to_, receipt_fields, object_fields) VALUES (?, ?, ?, ?, ?, ?, ?, ?)|eos}

let store_transaction conn tx =
  with_connection conn @@ fun conn -> Db.exec conn insert_transaction tx

let insert_context_hash =
  (t2 int string ->. unit)
  @@ {eos|REPLACE INTO context_hashes (id, context_hash) VALUES (?, ?)|eos}

let store_context_hash conn level hash =
  with_connection conn @@ fun conn ->
  Db.exec conn insert_context_hash (level, hash)

let select_history_mode =
  (unit ->! string) @@ {|SELECT value from metadata WHERE key = 'history_mode'|}

let get_history_mode conn =
  with_connection conn @@ fun conn -> Db.find conn select_history_mode ()

let rec iter_transactions conn transactions =
  match transactions with
  | tx :: list ->
      let* _ = store_transaction conn tx in
      iter_transactions conn list
  | [] -> return_unit

let random_string_32 () =
  let gen_char () = char_of_int (Random.int 256) in
  Bytes.init 32 (fun _ -> gen_char ()) |> Bytes.to_string

let add_tx_hash_and_block_n block_hash level index_ from_ to_ receipt_fields
    object_fields =
  ( block_hash,
    level,
    index_,
    random_string_32 (),
    from_,
    to_,
    receipt_fields,
    object_fields )

let rec add_tx_hashes_and_block_n transaction_list level =
  match transaction_list with
  | tx :: list ->
      let block_hash, index_, from_, to_, receipt_fields, object_fields = tx in
      let tx_with_hash =
        add_tx_hash_and_block_n
          block_hash
          level
          index_
          from_
          to_
          receipt_fields
          object_fields
      in
      tx_with_hash :: add_tx_hashes_and_block_n list level
  | [] -> []

let apply_blueprint conn level blueprint block transactions context_hash =
  let* _ = get_pending_confirmation conn level in
  let payload, timestamp = blueprint in
  let* _ = store_blueprint conn level payload timestamp in
  let block_hash = random_string_32 () in
  let* _ = store_block conn level block_hash block in
  let transaction_list = add_tx_hashes_and_block_n transactions level in
  let* _ = iter_transactions conn transaction_list in
  let* _ = store_context_hash conn level context_hash in
  let* _ = get_history_mode conn in
  return_unit

let bench store level blueprint block transaction_list context_hash =
  let* _ =
    use_with_transaction store @@ fun conn ->
    let* _ =
      apply_blueprint
        conn
        (!level + 1)
        blueprint
        block
        transaction_list
        context_hash
    in
    let () = level := !level + 1 in
    return_unit
  in
  return_unit
