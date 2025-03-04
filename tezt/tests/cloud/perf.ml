(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2024 Functori <contact@functori.com>                        *)
(*                                                                           *)
(*****************************************************************************)

let latency () =
  Cloud.register
    ~vms:[Configuration.make ()]
    ~__FILE__
    ~tags:["latency"; Tag.cloud]
    ~title:"Test transaction latency"
  @@ fun t ->
  let agents = Cloud.agents t in
  let agent = List.nth agents 0 in
  let runner = Agent.runner agent in

  let scheme = "https" in
  let host = "rpc.ghostnet.teztnets.com" in
  let port = 443 in

  let endpoint : Client.endpoint = Foreign_endpoint {host; scheme; port} in

  let* client = Tezos.Client.Agent.create ~endpoint agent in
  let* operator = Client.gen_and_show_keys client in

  let* () =
    Scenarios_helpers.faucet
      ~amount:10
      ~network:`Ghostnet
      ~client
      operator.public_key_hash
  in

  let open Tezt_etherlink in
  let* evm_address = Eth_cli.gen_eth_account ?runner () in
  let* evm_address_reciver = Eth_cli.gen_eth_account ?runner () in

  let evm_endpoint = "https://node.ghostnet.etherlink.com" in
  let bridge = "KT1VEjeQfDBSfpDH5WeBM5LukHPGM2htYEh3" in
  let sr_address = "sr18wx6ezkeRjt1SZSeZ2UQzQN3Uc3YLMLqg" in

  let* () =
    Tezt_etherlink.Helpers.deposit
      ~giver:operator.public_key_hash
      ~sr_address
      ~bridge
      ~l2_address:evm_address.address
      ~amount:(Tez.of_int 2)
      ~burn_cap:(Tez.of_int 7)
      client
  in

  let rec wait_balance_eth account endpoint =
    let* wei = Eth_cli.balance ?runner ~account ~endpoint () in
    if wei >= Wei.of_eth_int 2 then unit
    else (
      Unix.sleep 2 ;
      wait_balance_eth account endpoint)
  in
  let* () = wait_balance_eth evm_address.address evm_endpoint in

  let now = Unix.time () in
  let* tx_hash =
    Eth_cli.transaction_send
      ~source_private_key:evm_address.private_key
      ~to_public_key:evm_address_reciver.address
      ~value:(Wei.of_eth_int 1)
      ~endpoint:evm_endpoint
      ()
  in
  let after = Unix.time () in
  let t = after -. now in
  Printf.printf "Latency : %f sec\n" t ;

  let* receipt =
    Eth_cli.get_receipt ?runner ~endpoint:evm_endpoint ~tx:tx_hash ()
  in

  let () =
    match receipt with
    | Some r -> assert r.status
    | None -> failwith "Transaction receipt fail"
  in
  unit

let register () = latency ()
