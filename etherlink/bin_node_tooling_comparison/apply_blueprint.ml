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
  (int ->? string) ~name:__FUNCTION__
  @@ {|SELECT hash FROM pending_confirmations WHERE level = ?|}

let get_pending_confirmation conn level =
  with_connection conn @@ fun conn ->
  Db.find_opt conn select_pending_confirmation level

let insert_blueprint =
  (t3 int string int64 ->. unit) ~name:__FUNCTION__
  @@ {eos|INSERT INTO blueprints (id, payload, timestamp) VALUES (?, ?, ?)|eos}

let store_blueprint conn level payload timestamp =
  with_connection conn @@ fun conn ->
  Db.exec conn insert_blueprint (level, payload, timestamp)

let insert_block =
  (t3 int string string ->. unit) ~name:__FUNCTION__
  @@ {eos|INSERT INTO blocks (level, hash, block) VALUES (?, ?, ?)|eos}

let store_block conn level hash block =
  with_connection conn @@ fun conn ->
  Db.exec conn insert_block (level, hash, block)

let transaction_caqti_type =
  t8 string int string string string (option string) string string

let insert_transaction =
  (transaction_caqti_type ->. unit) ~name:__FUNCTION__
  @@ {eos|INSERT INTO transactions (block_hash, block_number, index_, hash, from_, to_, receipt_fields, object_fields) VALUES (?, ?, ?, ?, ?, ?, ?, ?)|eos}

let store_transaction conn tx =
  with_connection conn @@ fun conn -> Db.exec conn insert_transaction tx

let insert_two_transactions =
  (t2 transaction_caqti_type transaction_caqti_type ->. unit) ~name:__FUNCTION__
  @@ {eos|INSERT INTO transactions (block_hash, block_number, index_, hash, from_, to_, receipt_fields, object_fields) 
  VALUES (?, ?, ?, ?, ?, ?, ?, ?),(?, ?, ?, ?, ?, ?, ?, ?)|eos}

let store_two_transactions conn tx1 tx2 =
  with_connection conn @@ fun conn ->
  Db.exec conn insert_two_transactions (tx1, tx2)

let insert_three_transactions =
  (t3 transaction_caqti_type transaction_caqti_type transaction_caqti_type
  ->. unit)
    ~name:__FUNCTION__
  @@ {eos|INSERT INTO transactions (block_hash, block_number, index_, hash, from_, to_, receipt_fields, object_fields) 
  VALUES (?, ?, ?, ?, ?, ?, ?, ?),(?, ?, ?, ?, ?, ?, ?, ?),(?, ?, ?, ?, ?, ?, ?, ?)|eos}

let store_three_transactions conn tx1 tx2 tx3 =
  with_connection conn @@ fun conn ->
  Db.exec conn insert_three_transactions (tx1, tx2, tx3)

let insert_four_transactions =
  (t4
     transaction_caqti_type
     transaction_caqti_type
     transaction_caqti_type
     transaction_caqti_type
  ->. unit)
    ~name:__FUNCTION__
  @@ {eos|INSERT INTO transactions (block_hash, block_number, index_, hash, from_, to_, receipt_fields, object_fields) 
  VALUES (?, ?, ?, ?, ?, ?, ?, ?),(?, ?, ?, ?, ?, ?, ?, ?),(?, ?, ?, ?, ?, ?, ?, ?),
  (?, ?, ?, ?, ?, ?, ?, ?)|eos}

let store_four_transactions conn tx1 tx2 tx3 tx4 =
  with_connection conn @@ fun conn ->
  Db.exec conn insert_four_transactions (tx1, tx2, tx3, tx4)

let insert_five_transactions =
  (t5
     transaction_caqti_type
     transaction_caqti_type
     transaction_caqti_type
     transaction_caqti_type
     transaction_caqti_type
  ->. unit)
    ~name:__FUNCTION__
  @@ {eos|INSERT INTO transactions (block_hash, block_number, index_, hash, from_, to_, receipt_fields, object_fields) 
  VALUES (?, ?, ?, ?, ?, ?, ?, ?),(?, ?, ?, ?, ?, ?, ?, ?),(?, ?, ?, ?, ?, ?, ?, ?),
  (?, ?, ?, ?, ?, ?, ?, ?),(?, ?, ?, ?, ?, ?, ?, ?)|eos}

let store_five_transactions conn tx1 tx2 tx3 tx4 tx5 =
  with_connection conn @@ fun conn ->
  Db.exec conn insert_five_transactions (tx1, tx2, tx3, tx4, tx5)

let insert_six_transactions =
  (t6
     transaction_caqti_type
     transaction_caqti_type
     transaction_caqti_type
     transaction_caqti_type
     transaction_caqti_type
     transaction_caqti_type
  ->. unit)
    ~name:__FUNCTION__
  @@ {eos|INSERT INTO transactions (block_hash, block_number, index_, hash, from_, to_, receipt_fields, object_fields) 
  VALUES (?, ?, ?, ?, ?, ?, ?, ?),(?, ?, ?, ?, ?, ?, ?, ?),(?, ?, ?, ?, ?, ?, ?, ?),
  (?, ?, ?, ?, ?, ?, ?, ?),(?, ?, ?, ?, ?, ?, ?, ?),(?, ?, ?, ?, ?, ?, ?, ?)|eos}

let store_six_transactions conn tx1 tx2 tx3 tx4 tx5 tx6 =
  with_connection conn @@ fun conn ->
  Db.exec conn insert_six_transactions (tx1, tx2, tx3, tx4, tx5, tx6)

let insert_seven_transactions =
  (t7
     transaction_caqti_type
     transaction_caqti_type
     transaction_caqti_type
     transaction_caqti_type
     transaction_caqti_type
     transaction_caqti_type
     transaction_caqti_type
  ->. unit)
    ~name:__FUNCTION__
  @@ {eos|INSERT INTO transactions (block_hash, block_number, index_, hash, from_, to_, receipt_fields, object_fields) 
  VALUES (?, ?, ?, ?, ?, ?, ?, ?),(?, ?, ?, ?, ?, ?, ?, ?),(?, ?, ?, ?, ?, ?, ?, ?),
  (?, ?, ?, ?, ?, ?, ?, ?),(?, ?, ?, ?, ?, ?, ?, ?), (?, ?, ?, ?, ?, ?, ?, ?), 
  (?, ?, ?, ?, ?, ?, ?, ?)|eos}

let store_seven_transactions conn tx1 tx2 tx3 tx4 tx5 tx6 tx7 =
  with_connection conn @@ fun conn ->
  Db.exec conn insert_seven_transactions (tx1, tx2, tx3, tx4, tx5, tx6, tx7)

let insert_eight_transactions =
  (t8
     transaction_caqti_type
     transaction_caqti_type
     transaction_caqti_type
     transaction_caqti_type
     transaction_caqti_type
     transaction_caqti_type
     transaction_caqti_type
     transaction_caqti_type
  ->. unit)
    ~name:__FUNCTION__
  @@ {eos|INSERT INTO transactions (block_hash, block_number, index_, hash, from_, to_, receipt_fields, object_fields) 
  VALUES (?, ?, ?, ?, ?, ?, ?, ?),(?, ?, ?, ?, ?, ?, ?, ?),(?, ?, ?, ?, ?, ?, ?, ?),
  (?, ?, ?, ?, ?, ?, ?, ?),(?, ?, ?, ?, ?, ?, ?, ?),(?, ?, ?, ?, ?, ?, ?, ?),
  (?, ?, ?, ?, ?, ?, ?, ?),(?, ?, ?, ?, ?, ?, ?, ?)|eos}

let store_eight_transactions conn tx1 tx2 tx3 tx4 tx5 tx6 tx7 tx8 =
  with_connection conn @@ fun conn ->
  Db.exec conn insert_eight_transactions (tx1, tx2, tx3, tx4, tx5, tx6, tx7, tx8)

let insert_nine_transactions =
  (t9
     transaction_caqti_type
     transaction_caqti_type
     transaction_caqti_type
     transaction_caqti_type
     transaction_caqti_type
     transaction_caqti_type
     transaction_caqti_type
     transaction_caqti_type
     transaction_caqti_type
  ->. unit)
    ~name:__FUNCTION__
  @@ {eos|INSERT INTO transactions (block_hash, block_number, index_, hash, from_, to_, receipt_fields, object_fields) 
  VALUES (?, ?, ?, ?, ?, ?, ?, ?),(?, ?, ?, ?, ?, ?, ?, ?),(?, ?, ?, ?, ?, ?, ?, ?),
  (?, ?, ?, ?, ?, ?, ?, ?),(?, ?, ?, ?, ?, ?, ?, ?),(?, ?, ?, ?, ?, ?, ?, ?),
  (?, ?, ?, ?, ?, ?, ?, ?),(?, ?, ?, ?, ?, ?, ?, ?),(?, ?, ?, ?, ?, ?, ?, ?)|eos}

let store_nine_transactions conn tx1 tx2 tx3 tx4 tx5 tx6 tx7 tx8 tx9 =
  with_connection conn @@ fun conn ->
  Db.exec
    conn
    insert_nine_transactions
    (tx1, tx2, tx3, tx4, tx5, tx6, tx7, tx8, tx9)

let insert_ten_transactions =
  (t10
     transaction_caqti_type
     transaction_caqti_type
     transaction_caqti_type
     transaction_caqti_type
     transaction_caqti_type
     transaction_caqti_type
     transaction_caqti_type
     transaction_caqti_type
     transaction_caqti_type
     transaction_caqti_type
  ->. unit)
    ~name:__FUNCTION__
  @@ {eos|INSERT INTO transactions (block_hash, block_number, index_, hash, from_, to_, receipt_fields, object_fields) 
  VALUES (?, ?, ?, ?, ?, ?, ?, ?),(?, ?, ?, ?, ?, ?, ?, ?),(?, ?, ?, ?, ?, ?, ?, ?),
  (?, ?, ?, ?, ?, ?, ?, ?),(?, ?, ?, ?, ?, ?, ?, ?),(?, ?, ?, ?, ?, ?, ?, ?),
  (?, ?, ?, ?, ?, ?, ?, ?),(?, ?, ?, ?, ?, ?, ?, ?),(?, ?, ?, ?, ?, ?, ?, ?),
  (?, ?, ?, ?, ?, ?, ?, ?)|eos}

let store_ten_transactions conn tx1 tx2 tx3 tx4 tx5 tx6 tx7 tx8 tx9 tx10 =
  with_connection conn @@ fun conn ->
  Db.exec
    conn
    insert_ten_transactions
    (tx1, tx2, tx3, tx4, tx5, tx6, tx7, tx8, tx9, tx10)

let insert_eleven_transactions =
  (t11
     transaction_caqti_type
     transaction_caqti_type
     transaction_caqti_type
     transaction_caqti_type
     transaction_caqti_type
     transaction_caqti_type
     transaction_caqti_type
     transaction_caqti_type
     transaction_caqti_type
     transaction_caqti_type
     transaction_caqti_type
  ->. unit)
    ~name:__FUNCTION__
  @@ {eos|INSERT INTO transactions (block_hash, block_number, index_, hash, from_, to_, receipt_fields, object_fields) 
  VALUES (?, ?, ?, ?, ?, ?, ?, ?),(?, ?, ?, ?, ?, ?, ?, ?),(?, ?, ?, ?, ?, ?, ?, ?),
  (?, ?, ?, ?, ?, ?, ?, ?),(?, ?, ?, ?, ?, ?, ?, ?),(?, ?, ?, ?, ?, ?, ?, ?),
  (?, ?, ?, ?, ?, ?, ?, ?),(?, ?, ?, ?, ?, ?, ?, ?),(?, ?, ?, ?, ?, ?, ?, ?),
  (?, ?, ?, ?, ?, ?, ?, ?),(?, ?, ?, ?, ?, ?, ?, ?)|eos}

let store_eleven_transactions conn tx1 tx2 tx3 tx4 tx5 tx6 tx7 tx8 tx9 tx10 tx11
    =
  with_connection conn @@ fun conn ->
  Db.exec
    conn
    insert_eleven_transactions
    (tx1, tx2, tx3, tx4, tx5, tx6, tx7, tx8, tx9, tx10, tx11)

let insert_twelve_transactions =
  (t12
     transaction_caqti_type
     transaction_caqti_type
     transaction_caqti_type
     transaction_caqti_type
     transaction_caqti_type
     transaction_caqti_type
     transaction_caqti_type
     transaction_caqti_type
     transaction_caqti_type
     transaction_caqti_type
     transaction_caqti_type
     transaction_caqti_type
  ->. unit)
    ~name:__FUNCTION__
  @@ {eos|INSERT INTO transactions (block_hash, block_number, index_, hash, from_, to_, receipt_fields, object_fields) 
  VALUES (?, ?, ?, ?, ?, ?, ?, ?),(?, ?, ?, ?, ?, ?, ?, ?),(?, ?, ?, ?, ?, ?, ?, ?),
  (?, ?, ?, ?, ?, ?, ?, ?),(?, ?, ?, ?, ?, ?, ?, ?),(?, ?, ?, ?, ?, ?, ?, ?),
  (?, ?, ?, ?, ?, ?, ?, ?),(?, ?, ?, ?, ?, ?, ?, ?),(?, ?, ?, ?, ?, ?, ?, ?),
  (?, ?, ?, ?, ?, ?, ?, ?),(?, ?, ?, ?, ?, ?, ?, ?),(?, ?, ?, ?, ?, ?, ?, ?)|eos}

let store_twelve_transactions conn tx1 tx2 tx3 tx4 tx5 tx6 tx7 tx8 tx9 tx10 tx11
    tx12 =
  with_connection conn @@ fun conn ->
  Db.exec
    conn
    insert_twelve_transactions
    (tx1, tx2, tx3, tx4, tx5, tx6, tx7, tx8, tx9, tx10, tx11, tx12)

let rec insert_n_transactions conn transactions_list =
  (* match transactions_list with
     | tx :: txs ->
         let* _ = store_transaction conn tx in
         insert_n_transactions conn txs
     | [] -> return_unit *)
  match transactions_list with
  | tx1 :: tx2 :: tx3 :: tx4 :: tx5 :: tx6 :: tx7 :: tx8 :: tx9 :: tx10 :: tx11
    :: tx12 :: txs ->
      let* _ =
        store_twelve_transactions
          conn
          tx1
          tx2
          tx3
          tx4
          tx5
          tx6
          tx7
          tx8
          tx9
          tx10
          tx11
          tx12
      in
      insert_n_transactions conn txs
  | [tx1; tx2; tx3; tx4; tx5; tx6; tx7; tx8; tx9; tx10; tx11] ->
      store_eleven_transactions
        conn
        tx1
        tx2
        tx3
        tx4
        tx5
        tx6
        tx7
        tx8
        tx9
        tx10
        tx11
  | [tx1; tx2; tx3; tx4; tx5; tx6; tx7; tx8; tx9; tx10] ->
      store_ten_transactions conn tx1 tx2 tx3 tx4 tx5 tx6 tx7 tx8 tx9 tx10
  | [tx1; tx2; tx3; tx4; tx5; tx6; tx7; tx8; tx9] ->
      store_nine_transactions conn tx1 tx2 tx3 tx4 tx5 tx6 tx7 tx8 tx9
  | [tx1; tx2; tx3; tx4; tx5; tx6; tx7; tx8] ->
      store_eight_transactions conn tx1 tx2 tx3 tx4 tx5 tx6 tx7 tx8
  | [tx1; tx2; tx3; tx4; tx5; tx6; tx7] ->
      store_seven_transactions conn tx1 tx2 tx3 tx4 tx5 tx6 tx7
  | [tx1; tx2; tx3; tx4; tx5; tx6] ->
      store_six_transactions conn tx1 tx2 tx3 tx4 tx5 tx6
  | [tx1; tx2; tx3; tx4; tx5] ->
      store_five_transactions conn tx1 tx2 tx3 tx4 tx5
  | [tx1; tx2; tx3; tx4] -> store_four_transactions conn tx1 tx2 tx3 tx4
  | [tx1; tx2; tx3] -> store_three_transactions conn tx1 tx2 tx3
  | [tx1; tx2] -> store_two_transactions conn tx1 tx2
  | tx :: [] -> store_transaction conn tx
  | [] -> return_unit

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
  let* _ = insert_n_transactions conn transaction_list in
  let* _ = store_context_hash conn level context_hash in
  let* _ = get_history_mode conn in
  return_unit

let bench store level blueprint block transaction_list context_hash =
  Octez_telemetry.Trace.with_tzresult "Apply blueprint" @@ fun _ ->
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
