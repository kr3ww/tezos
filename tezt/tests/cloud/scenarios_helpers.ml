(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2024 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

let toplog (fmt : ('a, Format.formatter, unit, unit) format4) : 'a =
  Log.info ~prefix:"TOP" ~color:Log.Color.FG.green fmt

let init_teztale cloud agent =
  let () = toplog "Initialize Teztale server" in
  let* teztale = Tezos.Teztale.run_server agent in
  let* () = Tezos.Teztale.wait_server teztale in
  let () = toplog "Teztale server is ready" in
  let* () =
    let domain = Agent.point agent |> Option.fold ~none:"localhost" ~some:fst in
    let port = teztale.server.conf.interface.port in
    let url = sf "http://%s:%d" domain port in
    let () = toplog "Teztale server URL is '%s'" url in
    Cloud.add_service cloud ~name:"teztale" ~url
  in
  Lwt.return teztale

let add_prometheus_source ?dal_node ?sc_rollup_node ?evm_node ?node cloud agent
    name =
  let agent_name = Agent.name agent in
  let target port app_name =
    Cloud.{agent; port; app_name = Format.asprintf "%s:%s" agent_name app_name}
  in
  let node_metric_target =
    Option.map
      (fun node -> target (Node.metrics_port node) (Node.name node))
      node
  in
  let dal_node_metric_target =
    Option.map
      (fun dal_node ->
        target (Dal_node.metrics_port dal_node) (Dal_node.name dal_node))
      dal_node
  in
  let sc_rollup_node_metric_target =
    Option.map
      (fun sc_rollup_node ->
        target
          (Sc_rollup_node.metrics sc_rollup_node |> snd)
          (Sc_rollup_node.name sc_rollup_node))
      sc_rollup_node
  in
  let evm_node_metric_target =
    Option.map
      (fun evm_node ->
        target
          (Tezos.Evm_node.rpc_port evm_node)
          (Tezt_etherlink.Evm_node.name evm_node))
      evm_node
  in
  let targets =
    List.filter_map
      Fun.id
      [
        node_metric_target;
        dal_node_metric_target;
        sc_rollup_node_metric_target;
        evm_node_metric_target;
      ]
  in
  Cloud.add_prometheus_source cloud ~name targets

let init_explorus cloud node =
  Cloud.add_service
    cloud
    ~name:"Explorus"
    ~url:(sf "http://explorus.io?network=%s" (Node.rpc_endpoint node))

let network_to_string = function
  | `Ghostnet -> "ghostnet"
  | `Weeklynet -> "weeklynet"

let faucet ?(amount = 11_000) ~network address =
  let amount = string_of_int amount in
  let npx_fun network =
    Printf.printf "Faucet %s found" network ;
    Process.run
      "npx"
      ["@tacoinfra/get-tez"; address; "--amount"; amount; "--network"; network]
  in
  npx_fun (network_to_string network)

let check_etherlink_balance ?runner account endpoint amount =
  let open Tezt_etherlink in
  let rec wait_balance_eth account endpoint =
    let* wei = Eth_cli.balance ?runner ~account ~endpoint () in
    if wei >= Wei.of_eth_int amount then unit
    else (
      Unix.sleep 2 ;
      wait_balance_eth account endpoint)
  in
  wait_balance_eth account endpoint

let etherlink_provided_account agent (config : Config.t) endpoint amount network
    =
  let open Tezt_etherlink in
  let runner = Agent.runner agent in

  let* client = Tezos.Client.Agent.create ~endpoint agent in
  let* operator = Client.gen_and_show_keys client in

  let* () = faucet ~amount:(amount + 1) ~network operator.public_key_hash in

  let* evm_address = Eth_cli.gen_eth_account ?runner () in
  let endpoint = config.evm_endpoint in

  let* () =
    Tezt_etherlink.Helpers.deposit
      ~giver:operator.public_key_hash
      ~sr_address:config.sr_address
      ~bridge:config.bridge
      ~l2_address:evm_address.address
      ~amount:(Tez.of_int amount)
      ~burn_cap:(Tez.of_int 10)
      client
  in

  let* () = check_etherlink_balance evm_address.address endpoint amount in

  return evm_address
