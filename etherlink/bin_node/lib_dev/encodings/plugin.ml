(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2023 Nomadic Labs, <contact@nomadic-labs.com>               *)
(* Copyright (c) 2024 Functori, <contact@functori.com>                       *)
(*                                                                           *)
(*****************************************************************************)
open Ethereum_types

(* RLP Block *)
let block_to_string bytes =
  let decoded = Ethereum_types.block_from_rlp bytes in
  Data_encoding.Json.(
    construct Ethereum_types.block_encoding decoded |> to_string)

let () =
  Octez_smart_rollup_wasm_debugger_plugin.Encodings.register
    "evm.block"
    block_to_string

(* RLP Transaction Receipt *)
let transaction_receipt_to_string bytes =
  let block_hash = Block_hash (Hex (String.make 64 '0')) in
  let decoded = Ethereum_types.transaction_receipt_from_rlp block_hash bytes in
  Data_encoding.Json.(
    construct Ethereum_types.transaction_receipt_encoding decoded |> to_string)

let () =
  Octez_smart_rollup_wasm_debugger_plugin.Encodings.register
    "evm.transaction.receipt"
    transaction_receipt_to_string

(* RLP Transaction Object *)
let transaction_object_to_string bytes =
  let block_hash = Block_hash (Hex (String.make 64 '0')) in
  let decoded = Ethereum_types.transaction_object_from_rlp block_hash bytes in
  Data_encoding.Json.(
    construct Ethereum_types.transaction_object_encoding decoded |> to_string)

let () =
  Octez_smart_rollup_wasm_debugger_plugin.Encodings.register
    "evm.transaction.object"
    transaction_object_to_string
