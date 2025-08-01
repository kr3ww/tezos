(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(*****************************************************************************)

include Lib
open Caqti_type.Std
open Request

let delete_blocks = (int ->. unit) @@ {eos|DELETE FROM blocks WHERE level>?|eos}

let clear_blocks conn level =
  with_connection conn @@ fun conn -> Db.exec conn delete_blocks level

let delete_blueprints =
  (int ->. unit) @@ {eos|DELETE FROM blueprints WHERE id>?|eos}

let clear_blueprints conn level =
  with_connection conn @@ fun conn -> Db.exec conn delete_blueprints level

let delete_transactions =
  (int ->. unit) @@ {eos|DELETE FROM transactions WHERE block_number>?|eos}

let clear_transactions conn level =
  with_connection conn @@ fun conn -> Db.exec conn delete_transactions level

let delete_context_hashes =
  (int ->. unit) @@ {eos|DELETE FROM context_hashes WHERE id>?|eos}

let clear_context_hashes conn level =
  with_connection conn @@ fun conn -> Db.exec conn delete_context_hashes level

let cleanup_apply_blueprint conn level =
  let* _ = clear_blocks conn level in
  let* _ = clear_blueprints conn level in
  let* _ = clear_transactions conn level in
  let* _ = clear_context_hashes conn level in
  return_unit

let cleanup store base_level =
  let* _ =
    use_with_transaction store @@ fun conn ->
    let* _ = cleanup_apply_blueprint conn base_level in
    return_unit
  in
  return_unit
