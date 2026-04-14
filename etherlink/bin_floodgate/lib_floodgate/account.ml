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
      Tezos_crypto.Signature.V2.secret_key
      -> L2_types.michelson_chain_family signer

type 'f address =
  | Eth_address : Ethereum_types.address -> L2_types.evm_chain_family address
  | Mich_address :
      Signature.V2.Public_key_hash.t
      -> L2_types.michelson_chain_family address

type 'f t = {
  mutable nonce : Z.t;
  mutable balance : Z.t;
  signer : 'f signer;
  address : 'f address;
  mutable revealed : bool;
}

type ex_address = Ex_address : 'f address -> ex_address

let address_encoding =
  let open Data_encoding in
  union
    [
      case
        (Tag 0)
        ~title:"eth_address"
        Ethereum_types.address_encoding
        (function Ex_address (Eth_address addr) -> Some addr | _ -> None)
        (fun addr -> Ex_address (Eth_address addr));
      case
        (Tag 1)
        ~title:"tezos_pkh"
        Tezos_crypto.Signature.V2.Public_key_hash.encoding
        (function Ex_address (Mich_address pkh) -> Some pkh | _ -> None)
        (fun pkh -> Ex_address (Mich_address pkh));
    ]

let pp_ex_address fmt (Ex_address address) =
  match address with
  | Eth_address addr ->
      Format.pp_print_string fmt (Ethereum_types.Address.to_string addr)
  | Mich_address pkh -> Signature.V2.Public_key_hash.pp fmt pkh

let ex_address_of_t a = Ex_address a.address

let timeout = 10.

let debug fmt = Debug.log ("account: " ^^ fmt)

let with_timeout name k =
  let open Lwt_result_syntax in
  debug "from_mich_signer fetch_%s start" name ;
  let* res = Misc.with_timeout (int_of_float timeout) k in
  debug "from_mich_signer fetch_%s done" name ;
  return res

let fresh : type f. f L2_types.chain_family -> f t = function
  | EVM ->
      let s = Eth_signer.fresh () in
      let account =
        {
          nonce = Z.zero;
          balance = Z.zero;
          signer = Eth_signer s;
          address = Eth_address (Eth_signer.to_address s);
          revealed = true;
        }
      in
      let (Eth_address addr) = account.address in
      debug "fresh evm address=%s" (Ethereum_types.Address.to_string addr) ;
      account
  | Michelson ->
      let seed = Mirage_crypto_rng.generate 32 |> Bytes.of_string in
      let pkh, _pk, sk = Signature.V2.generate_key ~seed () in
      let account =
        {
          nonce = Z.zero;
          balance = Z.zero;
          signer = Mich_signer sk;
          address = Mich_address pkh;
          revealed = false;
        }
      in
      debug "fresh michelson address=%a" Signature.V2.Public_key_hash.pp pkh ;
      account

let increment_nonce a = a.nonce <- Z.succ a.nonce

let credit a x = a.balance <- Z.add a.balance x

let debit a x = a.balance <- Z.sub a.balance x

let mark_revealed a = a.revealed <- true

let address_et a = match a.signer with Eth_signer s -> Eth_signer.to_address s

let address a =
  let (Address (Hex address)) = address_et a in
  Efunc_core.Types.a address

let pp_pkh : type f. Format.formatter -> f t -> unit =
 fun fmt a ->
  match a.address with
  | Eth_address addr ->
      Format.pp_print_string fmt (Ethereum_types.Address.to_string addr)
  | Mich_address pkh -> Signature.V2.Public_key_hash.pp fmt pkh

let pp_full : type f. Format.formatter -> f t -> unit =
 fun fmt a ->
  let signer_kind =
    match a.signer with Eth_signer _ -> "eth" | Mich_signer _ -> "michelson"
  in
  Format.fprintf
    fmt
    "{signer=%s; address=%a; nonce=%a; balance=%a}"
    signer_kind
    pp_pkh
    a
    Z.pp_print
    a.nonce
    Z.pp_print
    a.balance

let from_eth_signer ~evm_node_endpoint (signer : Eth_signer.t) =
  let open Lwt_result_syntax in
  debug "from_eth_signer endpoint=%s" (Uri.to_string evm_node_endpoint) ;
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
  let account =
    {nonce; balance; signer = Eth_signer signer; address; revealed = true}
  in
  debug "from_eth_signer loaded=%a" pp_full account ;
  account

let from_mich_signer ~cctxt sk =
  let open Lwt_result_syntax in
  let pk = Signature.V2.Secret_key.to_public_key sk in
  let pkh = Signature.V2.Public_key.hash pk in
  let chain = `Main in
  let block = `Head 0 in
  let contract = Contract.of_implicit pkh in
  let* tez =
    with_timeout "balance" @@ fun () ->
    Imported_protocol_plugin.Contract_services.balance
      cctxt
      (chain, block)
      contract
  in
  let balance = Tez.to_mutez_z tez in

  let* counter =
    with_timeout "counter" @@ fun () ->
    Imported_protocol_plugin.Contract_services.counter cctxt (chain, block) pkh
  in

  let*? nonce = Operation.counter_to_z counter in

  let* manager_key_opt =
    with_timeout "manager_key" @@ fun () ->
    Imported_protocol_plugin.Contract_services.manager_key
      cctxt
      (chain, block)
      pkh
  in

  let revealed = Option.is_some manager_key_opt in

  let account =
    {
      nonce;
      balance;
      signer = Mich_signer sk;
      address = Mich_address pkh;
      revealed;
    }
  in
  debug "from_mich_signer loaded=%a" pp_full account ;
  return account

let fetch_counter ~cctxt pkh =
  let open Lwt_result_syntax in
  let chain = `Main in
  let block = `Head 0 in
  let* counter =
    with_timeout "counter" @@ fun () ->
    Imported_protocol_plugin.Contract_services.counter cctxt (chain, block) pkh
  in
  let*? nonce = Operation.counter_to_z counter in
  return nonce
