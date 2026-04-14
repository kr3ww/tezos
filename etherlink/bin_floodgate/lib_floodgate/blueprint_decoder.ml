(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(*****************************************************************************)

let debug fmt = Debug.log ("blueprint_decoder: " ^^ fmt)

let hash_raw_tx (type f) ~(chain_family : f L2_types.chain_family) raw_tx =
  match chain_family with
  | L2_types.EVM -> Ethereum_types.hash_raw_tx raw_tx
  | L2_types.Michelson ->
      let hash = Operation_hash.hash_string [raw_tx] in
      let (`Hex hex) = Operation_hash.to_hex hash in
      Ethereum_types.Hash (Ethereum_types.Hex hex)

let decode_transactions ~chain_family ~strip_prefix transactions =
  List.map_e
    (function
      | Rlp.Value bytes ->
          let raw_tx = Bytes.unsafe_to_string bytes in
          (* In V1 blueprints each transaction has a 1-byte runtime-id prefix
             (\000 for Michelson, \001 for EVM) that must be stripped before
             hashing so the result matches the hash stored by the Tx_queue. *)
          let raw_tx =
            if strip_prefix && String.length raw_tx > 0 then
              String.sub raw_tx 1 (String.length raw_tx - 1)
            else raw_tx
          in
          Ok (hash_raw_tx ~chain_family raw_tx)
      | _ -> Error [Sequencer_blueprint.Not_a_blueprint])
    transactions

let from_rlp ~chain_family =
  let open Result_syntax in
  let open Rlp in
  function
  (* Legacy blueprint: [parent_hash; delayed_txs; transactions; timestamp] *)
  | List
      [
        Value _parent_hash;
        List _delayed_transactions;
        List transactions;
        Value _timestamp;
      ] ->
      debug "from_rlp legacy transactions_count=%d" (List.length transactions) ;
      decode_transactions ~chain_family ~strip_prefix:false transactions
  (* V1 blueprint: [version; parent_hash; delayed_txs; transactions; timestamp] *)
  | List
      [
        Value version;
        Value _parent_hash;
        List _delayed_transactions;
        List transactions;
        Value _timestamp;
      ]
    when Bytes.length version = 1 && Bytes.get_uint8 version 0 = 1 ->
      debug "from_rlp v1 transactions_count=%d" (List.length transactions) ;
      decode_transactions ~chain_family ~strip_prefix:true transactions
  | rlp ->
      debug "from_rlp unrecognized format: %a" pp rlp ;
      fail [Sequencer_blueprint.Not_a_blueprint]

let transaction_hashes ~(chain_family : 'f L2_types.chain_family)
    Blueprint_types.{blueprint = {payload; _}; _} =
  let open Result_syntax in
  debug "transaction_hashes start" ;
  let* rlp_content = Sequencer_blueprint.to_rlp payload in
  from_rlp ~chain_family rlp_content
