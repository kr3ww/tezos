(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2024 Functori <contact@functori.com>                        *)
(* Copyright (c) 2025 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(*****************************************************************************)

open Evm_node_lib_dev_tezlink.Tezlink_imports
open Evm_node_lib_dev_tezlink.Tezos_types

type 'f signer =
  | Eth_signer : Eth_signer.t -> L2_types.evm_chain_family signer
  | Mich_signer :
      Tezos_crypto.Signature.V3.secret_key
      -> L2_types.michelson_chain_family signer

type 'f address =
  | Eth_address : Ethereum_types.address -> L2_types.evm_chain_family address
  | Mich_address :
      Signature.V3.Public_key_hash.t
      -> L2_types.michelson_chain_family address

type 'f t = {
  mutable nonce : Z.t;
  mutable balance : Z.t;
  signer : 'f signer;
  address : 'f address;
  mutable revealed : bool;
}

type ex_address = Ex_address : 'f address -> ex_address

(* The Michelson case must come first: [Ethereum_types.address_encoding] accepts
   any string in JSON, so it would otherwise decode a base58 pkh as an Ethereum
   address. *)
let address_encoding =
  let open Data_encoding in
  union
    [
      case
        (Tag 0)
        ~title:"tezos_pkh"
        Tezos_crypto.Signature.V3.Public_key_hash.encoding
        (function Ex_address (Mich_address pkh) -> Some pkh | _ -> None)
        (fun pkh -> Ex_address (Mich_address pkh));
      case
        (Tag 1)
        ~title:"eth_address"
        Ethereum_types.address_encoding
        (function Ex_address (Eth_address addr) -> Some addr | _ -> None)
        (fun addr -> Ex_address (Eth_address addr));
    ]

let pp_ex_address fmt (Ex_address address) =
  match address with
  | Eth_address addr ->
      Format.pp_print_string fmt (Ethereum_types.Address.to_string addr)
  | Mich_address pkh -> Signature.V3.Public_key_hash.pp fmt pkh

let ex_address_of_t a = Ex_address a.address

let timeout = 10.

let with_timeout k = Misc.with_timeout (int_of_float timeout) k

let fresh : type f. f L2_types.chain_family -> f t = function
  | EVM ->
      let s = Eth_signer.fresh () in
      {
        nonce = Z.zero;
        balance = Z.zero;
        signer = Eth_signer s;
        address = Eth_address (Eth_signer.to_address s);
        revealed = true;
      }
  | Michelson ->
      let seed = Mirage_crypto_rng.generate 32 |> Bytes.of_string in
      let pkh, _pk, sk = Signature.V3.generate_key ~seed () in
      {
        nonce = Z.zero;
        balance = Z.zero;
        signer = Mich_signer sk;
        address = Mich_address pkh;
        revealed = false;
      }

let increment_nonce a = a.nonce <- Z.succ a.nonce

let credit a x = a.balance <- Z.add a.balance x

let debit a x = a.balance <- Z.sub a.balance x

let mark_revealed a = a.revealed <- true

let address_et a = match a.signer with Eth_signer s -> Eth_signer.to_address s

let address a =
  let (Address (Hex address)) = address_et a in
  Efunc_core.Types.a address

let pp_pkh : type f. Format.formatter -> f t -> unit =
 fun fmt a -> pp_ex_address fmt (ex_address_of_t a)

let from_eth_signer ~evm_node_endpoint (signer : Eth_signer.t) =
  let open Lwt_result_syntax in
  let* (Qty nonce) =
    Batch.call
      (module Rpc_encodings.Get_transaction_count)
      ~keep_alive:true
      ~timeout
      ~evm_node_endpoint
      (Eth_signer.to_address signer, Block_parameter Latest)
  in
  let+ (Qty balance) =
    Batch.call
      (module Rpc_encodings.Get_balance)
      ~keep_alive:true
      ~timeout
      ~evm_node_endpoint
      (Eth_signer.to_address signer, Block_parameter Latest)
  in
  let address = Eth_address (Eth_signer.to_address signer) in
  {nonce; balance; signer = Eth_signer signer; address; revealed = true}

let fetch_counter ~cctxt pkh =
  let open Lwt_result_syntax in
  let chain = `Main in
  let block = `Head 0 in
  let* counter =
    with_timeout @@ fun () ->
    Imported_protocol_plugin.Contract_services.counter cctxt (chain, block) pkh
  in
  let*? nonce = Operation.counter_to_z counter in
  return nonce

let fetch_balance ~cctxt pkh =
  let open Lwt_result_syntax in
  let chain = `Main in
  let block = `Head 0 in
  let* tez =
    with_timeout @@ fun () ->
    Imported_protocol_plugin.Contract_services.balance
      cctxt
      (chain, block)
      (Contract.of_implicit pkh)
  in
  return (Tez.to_mutez_z tez)

let from_mich_signer ~cctxt sk =
  let open Lwt_result_syntax in
  let pk = Signature.V3.Secret_key.to_public_key sk in
  let pkh = Signature.V3.Public_key.hash pk in
  let chain = `Main in
  let block = `Head 0 in
  let* balance = fetch_balance ~cctxt pkh in

  let* nonce = fetch_counter ~cctxt pkh in

  let* manager_key_opt =
    with_timeout @@ fun () ->
    Imported_protocol_plugin.Contract_services.manager_key
      cctxt
      (chain, block)
      pkh
  in

  let revealed = Option.is_some manager_key_opt in
  return
    {
      nonce;
      balance;
      signer = Mich_signer sk;
      address = Mich_address pkh;
      revealed;
    }
