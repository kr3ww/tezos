(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Functori <contact@functori.com>                        *)
(*                                                                           *)
(*****************************************************************************)

let latency (config : Config.t) =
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
  let host = config.network in
  let port = 443 in

  let endpoint : Client.endpoint = Foreign_endpoint {host; scheme; port} in

  let* client = Tezos.Client.Agent.create ~endpoint agent in
  let* operator = Client.gen_and_show_keys client in

  let* () =
    Scenarios_helpers.faucet
      ~amount:10
      ~network:`Ghostnet
      operator.public_key_hash
  in

  let open Tezt_etherlink in
  let* evm_address = Eth_cli.gen_eth_account ?runner () in
  let* evm_address_reciver = Eth_cli.gen_eth_account ?runner () in

  let endpoint = config.evm_endpoint in

  let* () =
    Tezt_etherlink.Helpers.deposit
      ~giver:operator.public_key_hash
      ~sr_address:config.sr_address
      ~bridge:config.bridge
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
  let* () = wait_balance_eth evm_address.address endpoint in

  let now = Unix.time () in
  let* tx_hash =
    Eth_cli.transaction_send
      ~source_private_key:evm_address.private_key
      ~to_public_key:evm_address_reciver.address
      ~value:(Wei.of_eth_int 1)
      ~endpoint
      ()
  in
  let after = Unix.time () in
  let t = after -. now in
  Printf.printf "Latency : %f sec\n" t ;

  let* receipt = Eth_cli.get_receipt ?runner ~endpoint ~tx:tx_hash () in

  let () =
    match receipt with
    | Some r -> assert r.status
    | None -> failwith "Transaction receipt fail"
  in
  unit

let erc20_latency (config : Config.t) =
  Cloud.register
    ~vms:[Configuration.make ()]
    ~__FILE__
    ~tags:["latency"; "erc20"; Tag.cloud]
    ~title:"erc20 transfer latency"
  @@ fun t ->
  let agents = Cloud.agents t in
  let agent = List.nth agents 0 in
  let runner = Agent.runner agent in

  let scheme = "https" in
  let host = config.network in
  let port = 443 in

  let endpoint : Client.endpoint = Foreign_endpoint {host; scheme; port} in

  let* client = Tezos.Client.Agent.create ~endpoint agent in
  let* operator = Client.gen_and_show_keys client in

  let* () =
    Scenarios_helpers.faucet
      ~amount:10
      ~network:`Ghostnet
      operator.public_key_hash
  in

  let open Tezt_etherlink in
  let* evm_address = Eth_cli.gen_eth_account ?runner () in
  let* evm_address_reciver = Eth_cli.gen_eth_account ?runner () in

  let endpoint = config.evm_endpoint in

  let* () =
    Tezt_etherlink.Helpers.deposit
      ~giver:operator.public_key_hash
      ~sr_address:config.sr_address
      ~bridge:config.bridge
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
  let* () = wait_balance_eth evm_address.address endpoint in

  let* _tx_hash =
    Eth_cli.transaction_send
      ?runner
      ~source_private_key:evm_address.private_key
      ~to_public_key:evm_address_reciver.address
      ~value:(Wei.of_eth_int 1)
      ~endpoint
      ~data:""
      ()
  in

  let abi = read_file "etherlink/tezt/tests/evm_kernel_inputs/erc20.abi" in

  let label = "erc20" in

  let* () = Eth_cli.add_abi ~label ~abi () in

  let* _tx =
    Eth_cli.contract_send
      ?runner
      ~source_private_key:evm_address.private_key
      ~endpoint
      ~abi_label:label
      ~address:"0xB1Ea698633d57705e93b0E40c1077d46CD6A51d8"
      ~method_call:"deposit()"
      ~value:(Wei.of_eth_int 1)
      ()
  in

  (* eth contract:send --pk 0xe037c3417711e6bfc24c1d44f3fde12a2263554fbbdfe5bbb40f36ee379feb7a --value 10 --gas 1000000 -n https://node.ghostnet.etherlink.com erc20.abi@0xB1Ea698633d57705e93b0E40c1077d46CD6A51d8 'deposit()' *)

  (* let now = Unix.time () in

     let after = Unix.time () in
     let t = after -. now in
     Printf.printf "Latency : %f sec\n" t ;

     let* receipt = Eth_cli.get_receipt ?runner ~endpoint ~tx:tx_hash () in

     let () =
       match receipt with
       | Some r -> assert r.status
       | None -> failwith "Transaction receipt fail"
     in *)
  unit

let register () =
  let path =
    Cli.get_string ~default:"tezt/tests/cloud/config.json" "configuration"
  in
  let config = Config.get_config path in
  latency config ;
  erc20_latency config
