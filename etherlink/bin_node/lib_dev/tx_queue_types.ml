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

let address_encoding =
  let open Data_encoding in
  union
    [
      case
        ~title:"Eth_addr"
        (Tag 0)
        Ethereum_types.address_encoding
        (function Eth_addr addr -> Some addr | _ -> None)
        (fun addr -> Eth_addr addr);
      case
        ~title:"Tez_addr"
        (Tag 1)
        Signature.V2.Public_key_hash.encoding
        (function Tez_addr addr -> Some addr | _ -> None)
        (fun addr -> Tez_addr addr);
    ]

let hash_of_tx_object = function
  | Evm t -> Transaction_object.hash t
  | Michelson t -> Tezos_types.Operation.hash_operation t

let address_to_string = function
  | Eth_addr (Address (Hex s)) -> "eth:" ^ s
  | Tez_addr pkh -> "tez:" ^ Signature.V2.Public_key_hash.to_string pkh

let from_address_of_tx_object = function
  | Evm t -> Eth_addr (Transaction_object.sender t)
  | Michelson (t : Tezos_types.Operation.t) -> Tez_addr t.source

let bitset_add_nonce bitset = function
  | Eth_nonce (Qty nonce) -> Nonce_bitset.add bitset ~nonce
  | Tez_nonce {first; length} ->
      Nonce_bitset.add_many bitset ~nonce:first ~length

let bitset_remove_nonce bitset = function
  | Eth_nonce (Qty nonce) -> Nonce_bitset.remove bitset ~nonce
  | Tez_nonce {first; length} ->
      Nonce_bitset.remove_many bitset ~nonce:first ~length

let next_nonce = function
  | Eth_nonce (Qty nonce) -> Z.succ nonce
  | Tez_nonce {first; length} -> Z.(add first (of_int length))

let nonce_to_z = function
  | Eth_nonce (Qty nonce) -> nonce
  | Tez_nonce {first; _} -> first

let nonce_of_z z = Eth_nonce (Qty z)

let nonce_to_z_opt = function
  | Eth_nonce (Qty nonce) -> Some nonce
  | Tez_nonce _ -> None

let nonce_of_tx_object = function
  | Evm t -> Eth_nonce (Transaction_object.nonce t)
  | Michelson (t : Tezos_types.Operation.t) ->
      Tez_nonce {first = t.first_counter; length = t.length}

module AddressMap = Map.Make (struct
  type t = unified_address

  let compare a b =
    match (a, b) with
    | Eth_addr _, Tez_addr _ -> -1
    | Tez_addr _, Eth_addr _ -> 1
    | Eth_addr (Address (Hex a)), Eth_addr (Address (Hex b)) ->
        String.compare a b
    | Tez_addr a, Tez_addr b -> Signature.V2.Public_key_hash.compare a b
end)

let forward_method = function
  | Evm _ -> Rpc_encodings.Send_raw_transaction.method_
  | Michelson _ -> Rpc_encodings.Send_raw_tezlink_operation.method_

let make_txpool ~pending ~queued : Transaction_object.txqueue_content =
  (* Only include EVM transactions in the txpool content, as the txpool
     format is EVM-specific. *)
  let extract_evm_txs map =
    AddressMap.fold
      (fun addr nonce_map acc ->
        match addr with
        | Eth_addr eth_addr ->
            let evm_nonce_map =
              Ethereum_types.NonceMap.filter_map
                (fun _nonce -> function Evm t -> Some t | Michelson _ -> None)
                nonce_map
            in
            if Ethereum_types.NonceMap.is_empty evm_nonce_map then acc
            else Ethereum_types.AddressMap.add eth_addr evm_nonce_map acc
        | Tez_addr _ -> acc)
      map
      Ethereum_types.AddressMap.empty
  in
  {pending = extract_evm_txs pending; queued = extract_evm_txs queued}
