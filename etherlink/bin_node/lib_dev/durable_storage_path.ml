(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2023 Nomadic Labs <contact@nomadic-labs.com>                *)
(* Copyright (c) 2023 Marigold <contact@marigold.dev>                        *)
(* Copyright (c) 2023-2024 Functori <contact@functori.com>                   *)
(* Copyright (c) 2023 Trilitech <contact@trili.tech>                         *)
(*                                                                           *)
(*****************************************************************************)

open Ethereum_types

type path = string

let evm_node_flag = "/__evm_node"

module EVM = struct
  let root = "/evm"

  let make s = root ^ s
end

module Previous_state = struct
  let root = "/previous_states"

  let make s = EVM.make (root ^ s)
end

module World_state = struct
  let root = "/world_state"

  let make s = EVM.make (root ^ s)
end

let previous_num_of_block = Previous_state.make "/num_of_block"

let chain_id = EVM.make "/chain_id"

let base_fee_per_gas = World_state.make "/fees/base_fee_per_gas"

let kernel_version = EVM.make "/kernel_version"

let kernel_root_hash = EVM.make "/kernel_root_hash"

let kernel_upgrade = EVM.make "/kernel_upgrade"

let sequencer_upgrade = EVM.make "/sequencer_upgrade"

let delayed_inbox = EVM.make "/delayed-inbox"

let balance = "/balance"

let nonce = "/nonce"

let code = "/code"

let storage = "/storage"

module Accounts = struct
  let accounts = World_state.make "/eth_accounts"

  let account (Address (Hex s)) = accounts ^ "/" ^ s

  let balance address = account address ^ balance

  let nonce address = account address ^ nonce

  let code address = account address ^ code

  let storage address index = account address ^ storage ^ "/" ^ index
end

module Old_accounts = struct
  let accounts = "/eth_accounts"

  let account (Address (Hex s)) = "/" ^ s

  let block_num block_height = "/" ^ Z.to_string block_height

  let balance address block_height =
    Previous_state.make
      (block_num block_height ^ accounts ^ account address ^ balance)

  let nonce address block_height =
    Previous_state.make
      (block_num block_height ^ accounts ^ account address ^ nonce)

  let code address block_height =
    Previous_state.make
      (block_num block_height ^ accounts ^ account address ^ code)

  let storage address index block_height =
    Previous_state.make
      (block_num block_height ^ accounts ^ account address ^ storage ^ "/"
     ^ index)
end

module Block = struct
  type number = Current | Nth of Z.t

  let blocks = World_state.make "/blocks"

  let number = "/number"

  let by_hash (Block_hash (Hex hash)) = blocks ^ "/" ^ hash

  let current_number = blocks ^ "/current" ^ number

  let current_hash = blocks ^ "/current/hash"
end

module Indexes = struct
  let indexes = World_state.make "/indexes"

  let blocks = "/blocks"

  let blocks = indexes ^ blocks

  let number_to_string = function
    | Block.Current -> "current"
    | Nth i -> Z.to_string i

  let block_by_number number = blocks ^ "/" ^ number_to_string number
end

module Transaction_receipt = struct
  let receipts = World_state.make "/transactions_receipts"

  let receipt (Hash (Hex tx_hash)) = receipts ^ "/" ^ tx_hash
end

module Transaction_object = struct
  let objects = World_state.make "/transactions_objects"

  let object_ (Hash (Hex tx_hash)) = objects ^ "/" ^ tx_hash
end

module Delayed_transaction = struct
  let hashes = EVM.make "/delayed-inbox"

  let transaction (Hash (Hex tx_hash)) = hashes ^ "/" ^ tx_hash ^ "/data"
end

module Evm_events = struct
  let events = EVM.make "/events"

  let length = events ^ "/" ^ "length"

  let nth_event i = events ^ "/" ^ string_of_int i
end
