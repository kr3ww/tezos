open Scenarios_helpers
open Tezos

type etherlink_operator_setup = {
  node : Node.t;
  client : Client.t;
  sc_rollup_node : Sc_rollup_node.t;
  evm_node : Tezt_etherlink.Evm_node.t;
  sc_rollup_address : string;
  account : Account.key;
  produce_block : unit -> (int, Tezt_etherlink.Rpc.error) result Lwt.t;
}

let init_etherlink_operator_setup ?data_dir ~name agent =
  let account = Constant.bootstrap1 in
  let name = Format.asprintf "etherlink-%s-node" name in
  let data_dir = data_dir |> Option.map (fun data_dir -> data_dir // name) in
  let* node = Node.Agent.init ?data_dir ~name agent in
  let* () = Node.wait_for_ready node in

  let* client = Client.Agent.create ~node agent in
  let () = toplog "Init Etherlink: importing the sequencer secret key" in
  let* () =
    Client.import_secret_key
      client
      ~endpoint:(Node node)
      account.Account.secret_key
      ~alias:account.Account.alias
  in

  (* let*! () =
       Client.reveal client ~endpoint:(Node node) ~src:account.Account.alias
     in *)
  let process =
    Client.spawn_command
      ~endpoint:(Client.Node node)
      client
      (["--wait"; "none"] @ ["reveal"; "key"; "for"; account.Account.alias])
  in

  let* out1, out2 = Process.check_and_read_both process in
  let () = toplog "== %s, %s@." out1 out2 in

  let output_config = Temp.file "config.yaml" in
  let bootstrap_accounts =
    Tezt_etherlink.Eth_account.bootstrap_accounts |> Array.to_list
    |> List.map (fun account -> account.Tezt_etherlink.Eth_account.address)
  in
  let*! () =
    let () = toplog "Init Etherlink: configuring the kernel" in
    Tezt_etherlink.Evm_node.make_kernel_installer_config
      ~bootstrap_accounts
      ~output:output_config
      ()
  in

  let* sc_rollup_node =
    Sc_rollup_node.Agent.create
      ~name:(Format.asprintf "etherlink-%s-rollup-node" name)
      ~base_dir:(Client.base_dir client)
      ~default_operator:account.Account.alias
      agent
      Operator
      node
  in
  let preimages_dir =
    Filename.concat (Sc_rollup_node.data_dir sc_rollup_node) "wasm_2_0_0"
  in
  let* remote_output_config = Agent.copy agent ~source:output_config in
  let* {output; _} =
    Sc_rollup_helpers.Agent.prepare_installer_kernel
      ~config:(`Path remote_output_config)
      ~preimages_dir
      Constant.WASM.evm_kernel
      agent
  in

  let pvm_kind = "wasm_2_0_0" in
  let () = toplog "Init Etherlink: originating the rollup" in

  (* let process =
          Process.spawn ?runner:(Agent.runner agent) "ls" [Client.base_dir client]
        in
     let* ls_output = Process.check_and_read_stdout process in
     let () = toplog "== %s@." ls_output in *)
  let* sc_rollup_address =
    Sc_rollup_helpers.Agent.originate_sc_rollup
      ~kind:pvm_kind
      ~boot_sector:output
      ~parameters_ty:Tezt_etherlink.Helpers.evm_type
      ~src:account.alias
      client
  in

  let () = toplog "Init Etherlink: launching the rollup node" in
  let* () =
    Sc_rollup_node.run sc_rollup_node sc_rollup_address [Log_kernel_debug]
  in

  let endpoint = Sc_rollup_node.endpoint sc_rollup_node in
  let mode = Evm_node.Proxy in
  let* evm_node =
    Tezos.Evm_node.Agent.init
      ~name:(Format.asprintf "etherlink-%s-evm-node" name)
      ~mode
      endpoint
      agent
  in

  let produce_block () =
    let* l =
      Tezt_etherlink.Helpers.next_rollup_node_level ~sc_rollup_node ~client
    in
    return (Ok l)
  in

  return
    {
      node;
      client;
      sc_rollup_node;
      evm_node;
      account;
      sc_rollup_address;
      produce_block;
    }
