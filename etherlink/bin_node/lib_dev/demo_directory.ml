(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(*****************************************************************************)

let demo_root = Tezos_rpc.Path.(root / "demo")

let inject_service =
  Tezos_rpc.Service.post_service
    ~description:"Inject a transaction"
    ~query:Resto.Query.empty
    ~input:Data_encoding.bytes
    ~output:Ethereum_types.hash_encoding
    Tezos_rpc.Path.(demo_root / "inject")

let register ~service ~impl dir = Tezos_rpc.Directory.register dir service impl

let register_services ~tx_container =
  let open Lwt_result_syntax in
  let failwith fmt =
    Format.kasprintf
      (fun s ->
        Format.eprintf "%s@.%!" s ;
        failwith "%s" s)
      fmt
  in
  let (Services_backend_sig.Demo_tx_container (module Tx_container)) =
    tx_container
  in
  Tezos_rpc.Directory.empty
  |> register ~service:inject_service ~impl:(fun () () raw_tx ->
         let tx_opt =
           Data_encoding.Binary.of_bytes_opt
             L2_types.Demo.Transaction.encoding
             raw_tx
         in
         let* tx =
           match tx_opt with
           | None -> failwith "Demo inject RPC: failed to decode transaction"
           | Some tx -> return tx
         in
         let* res =
           Tx_container.add
             ~next_nonce:(Ethereum_types.Qty tx.tx.counter)
             tx
             ~raw_tx:(Ethereum_types.hex_of_bytes raw_tx)
         in
         match res with
         | Ok hash -> return hash
         | Error str -> failwith "Demo inject RPC: failure: %s" str)
