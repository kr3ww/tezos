(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Functori <contact@functori.com>                        *)
(*                                                                           *)
(*****************************************************************************)

module Imported_protocol = Tezos_protocol_021_PsQuebec

type block = {
  number : Ethereum_types.quantity;
  hash : Ethereum_types.block_hash;
  timestamp : Ethereum_types.quantity;
  parent_hash : Ethereum_types.block_hash;
}

val decode_block_hash : bytes -> Ethereum_types.block_hash

val genesis_parent_hash : Ethereum_types.block_hash

val block_from_binary : bytes -> block

type address = Signature.V1.public_key_hash

val address_to_string : address -> string

val address_of_string : string -> address

module Tez = Imported_protocol.Protocol.Alpha_context.Tez
