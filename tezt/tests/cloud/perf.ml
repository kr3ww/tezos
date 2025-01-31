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

  let* evm_address =
    Scenarios_helpers.etherlink_provided_account
      agent
      config
      endpoint
      2
      `Ghostnet
  in
  let open Tezt_etherlink in
  let* evm_address_reciver = Eth_cli.gen_eth_account ?runner () in
  let now = Unix.time () in
  let* tx_hash =
    Eth_cli.transaction_send
      ~source_private_key:evm_address.private_key
      ~to_public_key:evm_address_reciver.address
      ~value:(Wei.of_eth_int 1)
      ~endpoint:config.evm_endpoint
      ()
  in
  let after = Unix.time () in
  let t = after -. now in
  Printf.printf "Latency : %f sec\n" t ;

  let* receipt =
    Eth_cli.get_receipt ?runner ~endpoint:config.evm_endpoint ~tx:tx_hash ()
  in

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

  let* evm_address =
    Scenarios_helpers.etherlink_provided_account
      agent
      config
      endpoint
      10
      `Ghostnet
  in
  let source = "etherlink/tezt/tests/evm_kernel_inputs/erc20.abi" in
  let* abi_path = Agent.copy agent ~source in

  let wxtz_wrapper =
    match config.xtz_wrapper with
    | Some addr -> addr
    | None -> failwith "XTZ Wrapper needed in config file"
  in

  let open Tezt_etherlink in
  let now = Unix.time () in
  let* tx =
    Eth_cli.contract_send
      ?runner
      ~source_private_key:evm_address.private_key
      ~endpoint:config.evm_endpoint
      ~abi_label:abi_path
      ~address:wxtz_wrapper
      ~method_call:"deposit()"
      ~gas:3000000
      ~value:(Wei.of_eth_int 1)
      ()
  in

  let after = Unix.time () in
  let t = after -. now in
  Printf.printf "ERC20 latency : %f sec\n" t ;

  let* receipt =
    Eth_cli.get_receipt ?runner ~endpoint:config.evm_endpoint ~tx ()
  in
  let () =
    match receipt with
    | Some r -> assert r.status
    | None -> failwith "Transaction receipt fail"
  in
  unit

let register () =
  let path =
    Cli.get_string ~default:"tezt/tests/cloud/config.json" "configuration"
  in
  let config = Config.get_config path in
  latency config ;
  erc20_latency config
