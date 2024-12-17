let perf_rps () =
  Cloud.register
    ~vms:[Configuration.make ()]
    ~__FILE__
    ~tags:["perf"; "rps"; Tag.cloud]
    ~title:"Test RPS performance"
  @@ fun t ->
  let agents = Cloud.agents t in
  let agent = List.hd agents in

  (* let* {evm_node; produce_block; endpoint; client; _} =
       Etherlink.setup_evm_kernel agent
     in *)
  let* {client; evm_node; produce_block; _} =
    Etherlink.init_etherlink_operator_setup ~name:"1" agent
  in
  let endpoint = Tezos.Evm_node.endpoint evm_node in
  let open Tezt_etherlink in
  let send_tx tx =
    let request =
      Evm_node.
        {method_ = "eth_sendRawTransaction"; parameters = `A [`String tx]}
    in
    let* json = Evm_node.call_evm_rpc evm_node request in
    let transaction_hash = JSON.as_string @@ Evm_node.extract_result json in

    let* receipt =
      Helpers.wait_for_application
        ~produce_block
        (Helpers.wait_for_transaction_receipt ~evm_node ~transaction_hash)
    in
    return (transaction_hash, receipt)
  in

  let data =
    "6080604052348015600e575f5ffd5b506101298061001c5f395ff3fe6080604052348015600e575f5ffd5b50600436106030575f3560e01c806360fe47b11460345780636d4ce63c14604c575b5f5ffd5b604a60048036038101906046919060a9565b6066565b005b6052606f565b604051605d919060dc565b60405180910390f35b805f8190555050565b5f5f54905090565b5f5ffd5b5f819050919050565b608b81607b565b81146094575f5ffd5b50565b5f8135905060a3816084565b92915050565b5f6020828403121560bb5760ba6077565b5b5f60c6848285016097565b91505092915050565b60d681607b565b82525050565b5f60208201905060ed5f83018460cf565b9291505056fea26469706673582212206ce9af499e9a944f156e5733b1a6d5fade33ab4ae41d4de0860ec94f93dda58e64736f6c634300081b0033"
  in

  let* raw_tx =
    Cast.craft_deploy_tx
      ~source_private_key:Eth_account.bootstrap_accounts.(0).private_key
      ~chain_id:1337
      ~nonce:0
      ~gas_price:1_000_000_000
      ~gas:30000000
      ~data
      ()
  in

  let* raw_tx_to_send =
    Cast.craft_deploy_tx
      ~source_private_key:Eth_account.bootstrap_accounts.(0).private_key
      ~chain_id:1337
      ~nonce:1
      ~gas_price:1_000_000_000
      ~gas:30000000
      ~data
      ()
  in

  let* tx_hash, receipt = send_tx raw_tx in

  let contract_address =
    match receipt.contractAddress with
    | Some add -> add
    | None -> failwith "Contract address needed"
  in

  let* block_number = Rpc.block_number evm_node in

  let block_number =
    match block_number with
    | Ok b -> b
    | Error _ -> failwith "Fail rpc block number"
  in

  let block_id = Int32.to_string block_number in

  let* () = Client.bake_for_and_wait ~keys:[] client in

  let account_address = Eth_account.bootstrap_accounts.(0).address in

  let* block = Eth_cli.get_block ~block_id ~endpoint in
  let block_num = Int32.to_string block.number in
  let block_hash = block.hash in

  let open Locust in
  let config_locust =
    {
      account_address;
      block_num;
      block_hash;
      tx_hash;
      contract_address;
      raw_tx = raw_tx_to_send;
      rpc = None;
    }
  in

  let* () = write_config_file config_locust in

  let* () = run ~spawn_rate:10000 ~users:100 endpoint ~time:"20s" in

  unit

let register () = perf_rps ()
