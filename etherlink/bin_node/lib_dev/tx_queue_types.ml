(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(*****************************************************************************)

type transaction_object_t =
  | Evm of Transaction_object.t
  | Michelson of Tezos_types.Operation.t
  | Demo of L2_types.Demo.Transaction.t

module type L2_transaction = sig
  type t

  type address

  type nonce

  val address_encoding : address Data_encoding.t

  val hash_of_tx_object : t -> Ethereum_types.hash

  val address_to_string : address -> string

  val from_address_of_tx_object : t -> address

  val bitset_add_nonce : Nonce_bitset.t -> nonce -> Nonce_bitset.t tzresult

  val bitset_remove_nonce : Nonce_bitset.t -> nonce -> Nonce_bitset.t tzresult

  val next_nonce : nonce -> Z.t

  val nonce_to_z_opt : nonce -> Z.t option

  val nonce_of_tx_object : t -> nonce

  val to_transaction_object_t : t -> transaction_object_t

  module AddressMap : Map.S with type key = address

  val make_txpool :
    pending:t Ethereum_types.NonceMap.t AddressMap.t ->
    queued:t Ethereum_types.NonceMap.t AddressMap.t ->
    Transaction_object.txqueue_content
end

module Eth_transaction_object :
  L2_transaction
    with type t = Transaction_object.t
     and type address = Ethereum_types.address
     and module AddressMap = Ethereum_types.AddressMap
     and type nonce = Ethereum_types.quantity = struct
  open Ethereum_types

  type t = Transaction_object.t

  type nonrec address = address

  type nonce = quantity

  let address_encoding = address_encoding

  let hash_of_tx_object (tx_object : t) = Transaction_object.hash tx_object

  let address_to_string (Address (Hex s)) = s

  let from_address_of_tx_object (tx_object : t) =
    Transaction_object.sender tx_object

  let bitset_add_nonce bitset (Qty nonce) = Nonce_bitset.add bitset ~nonce

  let bitset_remove_nonce bitset (Qty nonce) = Nonce_bitset.remove bitset ~nonce

  let next_nonce (Qty nonce) = Z.succ nonce

  let nonce_to_z_opt (Qty nonce) = Some nonce

  let nonce_of_tx_object (tx_object : t) = Transaction_object.nonce tx_object

  let to_transaction_object_t t = Evm t

  module AddressMap = AddressMap

  let make_txpool ~pending ~queued : Transaction_object.txqueue_content =
    {pending; queued}
end

type tezlink_batch_nonces = {first : Z.t; length : int}

module Tezlink_operation :
  L2_transaction
    with type t = Tezos_types.Operation.t
     and type nonce = tezlink_batch_nonces = struct
  type t = Tezos_types.Operation.t

  type address = Signature.public_key_hash

  type nonce = tezlink_batch_nonces

  let address_encoding = Signature.Public_key_hash.encoding

  let hash_of_tx_object = Tezos_types.Operation.hash_operation

  let address_to_string = Signature.Public_key_hash.to_string

  let from_address_of_tx_object (op : Tezos_types.Operation.t) = op.source

  let bitset_add_nonce bitset {first; length} =
    Nonce_bitset.add_many bitset ~nonce:first ~length

  let bitset_remove_nonce bitset {first; length} =
    Nonce_bitset.remove_many bitset ~nonce:first ~length

  let next_nonce {first; length} = Z.(add first (of_int length))

  (* This function is only called in the handler of the [Content]
     request which is never called in the case of Tezlink. *)
  let nonce_to_z_opt _nonce = None

  let nonce_of_tx_object (op : Tezos_types.Operation.t) =
    {first = op.first_counter; length = op.length}

  let to_transaction_object_t t = Michelson t

  module AddressMap = Map.Make (Signature.Public_key_hash)

  let make_txpool ~pending:_ ~queued:_ : Transaction_object.txqueue_content =
    {
      pending = Ethereum_types.AddressMap.empty;
      queued = Ethereum_types.AddressMap.empty;
    }
end

module Demo_transaction :
  L2_transaction with type t = L2_types.Demo.Transaction.t and type nonce = Z.t =
struct
  type t = L2_types.Demo.Transaction.t

  type address = Signature.public_key

  type nonce = Z.t

  let address_encoding = Signature.Public_key.encoding

  let hash_of_tx_object (tx : t) =
    let bytes =
      Data_encoding.Binary.to_bytes_exn L2_types.Demo.Transaction.encoding tx
    in
    let hash = Tezos_crypto.Hashed.Operation_hash.hash_bytes [bytes] in
    let (`Hex hex) = Operation_hash.to_hex hash in
    Ethereum_types.Hash (Ethereum_types.Hex hex)

  let address_to_string = Signature.Public_key.to_b58check

  let from_address_of_tx_object (tx : t) = tx.tx.sender

  let bitset_add_nonce bitset counter = Nonce_bitset.add bitset ~nonce:counter

  let bitset_remove_nonce bitset counter =
    Nonce_bitset.remove bitset ~nonce:counter

  let next_nonce counter = Z.succ counter

  let nonce_to_z_opt counter = Some counter

  let nonce_of_tx_object (tx : t) = tx.tx.counter

  let to_transaction_object_t t = Demo t

  module AddressMap = Map.Make (Signature.Public_key)

  let make_txpool ~pending:_ ~queued:_ : Transaction_object.txqueue_content =
    {
      pending = Ethereum_types.AddressMap.empty;
      queued = Ethereum_types.AddressMap.empty;
    }
end
