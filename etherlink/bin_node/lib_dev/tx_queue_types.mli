(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(*****************************************************************************)

type transaction_object_t =
  | Evm of Transaction_object.t
  | Michelson of Tezos_types.Operation.t

type tezlink_batch_nonces = {first : Z.t; length : int}

type unified_address =
  | Eth_addr of Ethereum_types.address
  | Tez_addr of Signature.V2.public_key_hash

type unified_nonce =
  | Eth_nonce of Ethereum_types.quantity
  | Tez_nonce of tezlink_batch_nonces

val address_encoding : unified_address Data_encoding.t

val hash_of_tx_object : transaction_object_t -> Ethereum_types.hash

val address_to_string : unified_address -> string

val from_address_of_tx_object : transaction_object_t -> unified_address

val bitset_add_nonce :
  Nonce_bitset.t -> unified_nonce -> Nonce_bitset.t tzresult

val bitset_remove_nonce :
  Nonce_bitset.t -> unified_nonce -> Nonce_bitset.t tzresult

val next_nonce : unified_nonce -> Z.t

(** [nonce_to_z nonce] extracts the Z.t value from a nonce. *)
val nonce_to_z : unified_nonce -> Z.t

(** [nonce_of_z z] wraps a Z.t value into a nonce. *)
val nonce_of_z : Z.t -> unified_nonce

(* Used only for the [Content] request. *)
val nonce_to_z_opt : unified_nonce -> Z.t option

val nonce_of_tx_object : transaction_object_t -> unified_nonce

module AddressMap : Map.S with type key = unified_address

val forward_method : transaction_object_t -> string

val make_txpool :
  pending:transaction_object_t Ethereum_types.NonceMap.t AddressMap.t ->
  queued:transaction_object_t Ethereum_types.NonceMap.t AddressMap.t ->
  Transaction_object.txqueue_content
