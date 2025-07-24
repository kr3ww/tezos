(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Nomadic Labs, <contact@nomadic-labs.com>               *)
(* Copyright (c) 2025 Trilitech <contact@trili.tech>                         *)
(*                                                                           *)
(*****************************************************************************)

open Agent_kind
open Scenarios_cli
open Scenarios_helpers
open Tezos
open Yes_crypto

type baker_account = {
  delegate : Account.key;
  consensus_key : Account.key option;
}

type baker = {
  node : Node.t;
  dal_node : Dal_node.t option;
  baker : Agnostic_baker.t;
  accounts : baker_account list;
  stake : int;
}

type per_baker_dal_summary = {
  attestable_slots : int;
  attested_slots : int;
  in_committee : bool;
  attestation_with_dal : bool;
}

(** Distribute the delegate accounts according to stake specification *)
let distribute_delegates stake baker_accounts =
  let sum list = List.fold_left ( + ) 0 list |> float_of_int in
  let baker_accounts =
    (* Order delegates from the most powerful to the least powerful *)
    List.sort (fun (_, p) (_, p') -> Int.compare p' p) baker_accounts
  in
  let total_baking_power =
    List.fold_left (fun acc (_, p) -> acc + p) 0 baker_accounts |> float_of_int
  in
  let stake =
    (* Convert targets list in actual baking power needed *)
    let total_stake = sum stake in
    List.map
      (fun s ->
        int_of_float
        @@ Float.ceil (total_baking_power *. float_of_int s /. total_stake))
      stake
  in
  let distribution =
    (* Order each target from the lowest to the highest *)
    (* Associate each target with an empty set of delegates *)
    (* Convert this list to array for easier update *)
    List.sort Int.compare stake |> List.map (fun s -> (s, [])) |> Array.of_list
  in
  (* [missing i] is the baking power still needed to match the expected target *)
  let missing i = fst distribution.(i) in
  let swap i j =
    let tmp = distribution.(i) in
    distribution.(i) <- distribution.(j) ;
    distribution.(j) <- tmp
  in
  (* [update_order i] update the place of i-th element in order to keep the array
     in ascending order of missing baking power to match the target *)
  let rec update_order i =
    if i > 0 then
      if missing (i - 1) > missing i then (
        swap (i - 1) i ;
        update_order (i - 1))
      else ()
    else if i < Array.length distribution - 1 then
      if missing (i + 1) < missing i then (
        swap (i + 1) i ;
        update_order (i + 1))
      else ()
  in
  (* Find the best place to distribute the baking power [p] which is the place
     where adding this baking power would leave the smallest gap between effective
     power and target while remaining less or equal to the target.
     If no option allow to keep the sum less or equal to the target, we add the
     delegate to the set where the gap would be the smallest in absolute value. *)
  let rec find_best_place p acc i =
    if i = Array.length distribution then acc
    else if missing i >= p then find_best_place p (Some i) (i + 1)
    else acc
  in
  let find_best_place p =
    match find_best_place p None 0 with
    | Some i -> i
    | None -> Array.length distribution - 1
  in
  (* For each delegate, find the best suited place according to its baking power
     while keeping the array order *)
  List.iter
    (fun (a, p) ->
      let i = find_best_place p in
      let target, set = distribution.(i) in
      distribution.(i) <- (target - p, (a, p) :: set) ;
      update_order i)
    baker_accounts ;
  let print_list s list =
    toplog
      "%s: [%s]"
      s
      (List.map
         (fun s -> Printf.sprintf "%.4f" (s /. total_baking_power))
         (List.sort compare list)
      |> String.concat "; ")
  in
  let distribution = Array.to_list distribution |> List.map snd in
  List.map float_of_int stake |> print_list "Target" ;
  List.map (fun s -> sum (List.map snd s)) distribution
  |> print_list "Distribution" ;
  List.map (List.map fst) distribution

let fetch_and_distribute ~client ~stake baker_accounts =
  let* accounts =
    toplog "Fetching baker accounts baking power from client" ;
    Lwt_list.map_s
      (fun pkh ->
        let* power =
          Client.(
            rpc
              GET
              [
                "chains";
                "main";
                "blocks";
                "head";
                "context";
                "delegates";
                pkh;
                "current_baking_power";
              ]
              client)
        in
        Lwt.return (pkh, power |> JSON.as_string |> int_of_string))
      baker_accounts
  in
  distribute_delegates stake accounts |> Lwt.return

let fetch_consensus_keys ~client distribution =
  Lwt_list.map_s
    (fun accounts ->
      Lwt_list.fold_left_s
        (fun acc pkh ->
          (* FIXME: "pendings" keys if it exists *)
          let* consensus_key =
            Client.rpc
              RPC_core.GET
              [
                "chains";
                "main";
                "blocks";
                "head";
                "context";
                "delegates";
                pkh;
                "consensus_key";
              ]
              client
          in
          let active = JSON.(consensus_key |-> "active") in
          let pkh' = JSON.(active |-> "pkh" |> as_string) in
          let pk = JSON.(active |-> "pk" |> as_string) in
          Lwt.return ({pk; pkh = pkh'} :: acc))
        []
        accounts)
    distribution

let init_baker ?stake ~configuration_stake ~data_dir ~simulate_network
    ~external_rpc ~network ~snapshot ~ppx_profiling ~ppx_profiling_backends
    ~memtrace ~with_dal ~disable_shard_validation ~node_p2p_endpoint
    ~dal_node_p2p_endpoint cloud teztale ~baker_accounts i agent =
  (* Use the consensus keys when available. *)
  let baking_keys =
    List.map
      (fun {delegate; consensus_key} ->
        match consensus_key with
        | Some ck ->
            {
              delegate with
              public_key_hash = ck.public_key_hash;
              public_key = ck.public_key;
            }
        | None -> delegate)
      baker_accounts
  in
  let* stake =
    (* As simulate_network and stake are mutually exclusive, the stake is used
       only when the simulation is Disabled. *)
    match simulate_network with
    | Disabled -> (
        match stake with
        | None -> return (List.nth configuration_stake i)
        | Some stake -> return stake)
    | Scatter _ | Map _ -> Lwt.return 0
  in
  let name = name_of_daemon (Baker_l1_node i) in
  let data_dir = data_dir |> Option.map (fun data_dir -> data_dir // name) in
  let env, with_yes_crypto = may_set_yes_crypto_env simulate_network in
  let* node =
    Node_helpers.init
      ?env
      ?data_dir
      ~peers:[node_p2p_endpoint]
      ~name
      ~rpc_external:external_rpc
      network
      ~with_yes_crypto
      ~snapshot
      ~ppx_profiling
      cloud
      agent
  in
  let* dal_node =
    if not with_dal then Lwt.return_none
    else
      let* dal_node =
        Dal_node.Agent.create
          ~name:(name_of_daemon (Baker_dal_node i))
          ~node
          ~disable_shard_validation
          cloud
          agent
      in
      let attester_profiles =
        List.map
          (fun {delegate; _} -> delegate.Account.public_key_hash)
          baker_accounts
      in
      let* () =
        Dal_node.init_config
          ~expected_pow:(Network.expected_pow network)
          ~attester_profiles
          ~peers:[dal_node_p2p_endpoint |> Option.get]
          (* Invariant: Option.get don't fail because t.dal is true *)
          dal_node
      in
      let otel = Cloud.open_telemetry_endpoint cloud in
      let* () =
        Dal_node.Agent.run
          ~prometheus:Tezt_cloud_cli.prometheus
          ?otel
          ~memtrace
          ~event_level:`Notice
          ~disable_shard_validation
          ~ppx_profiling
          ~ppx_profiling_backends
          dal_node
      in
      Lwt.return_some dal_node
  in
  let* () =
    match teztale with
    | None -> Lwt.return_unit
    | Some teztale ->
        let* () =
          Teztale.add_archiver
            teztale
            cloud
            agent
            ~node_name:(Node.name node)
            ~node_port:(Node.rpc_port node)
        in
        Lwt_list.iter_s
          (fun {delegate; _} ->
            Teztale.update_alias
              teztale
              ~address:delegate.public_key_hash
              ~alias:delegate.alias)
          baker_accounts
  in
  let* client = Client.Agent.create ~endpoint:(Node node) agent in
  let* () =
    match simulate_network with
    | Scatter _ | Map _ ->
        let* yes_wallet = Node_helpers.yes_wallet agent in
        let* () =
          Lwt_list.iter_s
            (fun account ->
              Client.import_public_key
                client
                ~public_key:account.Account.public_key
                ~alias:account.alias)
            baking_keys
        in
        let* () = Yes_wallet.convert_wallet_inplace ~client yes_wallet in
        Lwt.return_unit
    | Disabled ->
        Lwt_list.iter_s
          (fun account ->
            Client.import_secret_key
              client
              account.Account.secret_key
              ~alias:account.alias)
          baking_keys
  in
  let delegates = List.map (fun account -> account.Account.alias) baking_keys in
  let* baker =
    let dal_node_rpc_endpoint = Option.map Dal_node.as_rpc_endpoint dal_node in
    Agnostic_baker.Agent.init
      ?env
      ~name:(Format.asprintf "baker-%d" i)
      ~delegates
      ~client
      ?dal_node_rpc_endpoint
      ~ppx_profiling
      node
      cloud
      agent
  in
  let* () =
    add_prometheus_source
      ~node
      ?dal_node
      cloud
      agent
      (Format.asprintf "baker-%d" i)
  in
  Lwt.return {node; dal_node; baker; accounts = baker_accounts; stake}

let init_bakers ~bakers ~stake ~data_dir ~simulate_network ~external_rpc
    ~network ~snapshot ~ppx_profiling ~ppx_profiling_backends ~memtrace
    ~with_dal ~disable_shard_validation ~node_p2p_endpoint
    ~dal_node_p2p_endpoint cloud teztale ~baker_accounts next_agent =
  let* stake in
  let* attesters_agents =
    (* As simulate_network and stake are mutually exclusive, the stake is used
       only when the simulation is Disabled. *)
    match simulate_network with
    | Scatter (_, baker_count) ->
        Lwt_list.mapi_s
          (fun i _ ->
            let name = name_of (Baker i) in
            next_agent ~name)
          (List.init baker_count Fun.id)
    | Map (_, single_baker_count, multiple_baker_count) ->
        Lwt_list.mapi_s
          (fun i _ ->
            let name = name_of (Baker i) in
            next_agent ~name)
          (List.init (single_baker_count + multiple_baker_count) Fun.id)
    | Disabled ->
        Lwt_list.mapi_s
          (fun i _stake ->
            let name = name_of (Baker i) in
            next_agent ~name)
          stake
  in
  let* bakers_agents =
    Lwt_list.mapi_s
      (fun i _stake ->
        let name = name_of (Baker i) in
        next_agent ~name)
      (match simulate_network with
      | Scatter (_selected_baker_count, baker_daemon_count) ->
          List.init baker_daemon_count string_of_int
      | Map
          ( _selected_baker_count,
            single_baker_daemon_count,
            multiple_baker_daemon_count ) ->
          List.init
            (single_baker_daemon_count + multiple_baker_daemon_count)
            string_of_int
      | Disabled -> bakers)
  in
  match simulate_network with
  | Scatter _ | Map _ ->
      Lwt_list.mapi_p
        (fun i (agent, accounts) ->
          init_baker
            ~configuration_stake:stake
            ~data_dir
            ~simulate_network
            ~external_rpc
            ~network
            ~snapshot
            ~ppx_profiling
            ~ppx_profiling_backends
            ~memtrace
            ~with_dal
            ~disable_shard_validation
            ~node_p2p_endpoint
            ~dal_node_p2p_endpoint
            cloud
            teztale
            ~baker_accounts:accounts
            i
            agent)
        (List.combine attesters_agents baker_accounts)
  | Disabled ->
      let* fresh_bakers =
        Lwt_list.mapi_p
          (fun i (agent, accounts) ->
            init_baker
              ~configuration_stake:stake
              ~data_dir
              ~simulate_network
              ~external_rpc
              ~network
              ~snapshot
              ~ppx_profiling
              ~ppx_profiling_backends
              ~memtrace
              ~with_dal
              ~disable_shard_validation
              ~node_p2p_endpoint
              ~dal_node_p2p_endpoint
              cloud
              teztale
              ~baker_accounts:accounts
              i
              agent)
          (List.combine attesters_agents baker_accounts)
      in
      let* bakers_with_secret_keys =
        Lwt_list.mapi_p
          (fun i (agent, sk) ->
            let sk = Account.Unencrypted sk in
            let client = Client.create () in
            let alias = Format.asprintf "baker-%02d" i in
            let* () = Client.import_secret_key client sk ~alias in
            let* accounts =
              let* addresses = Client.list_known_addresses client in
              Lwt_list.map_s
                (fun (alias, _) ->
                  let* delegate = Client.show_address ~alias client in
                  return {delegate; consensus_key = None})
                addresses
            in
            (* A bit random, to fix later. *)
            init_baker
              ~stake:1
              ~configuration_stake:stake
              ~data_dir
              ~simulate_network
              ~external_rpc
              ~network
              ~snapshot
              ~ppx_profiling
              ~ppx_profiling_backends
              ~memtrace
              ~with_dal
              ~disable_shard_validation
              ~node_p2p_endpoint
              ~dal_node_p2p_endpoint
              cloud
              teztale
              ~baker_accounts:accounts
              i
              agent)
          (List.combine bakers_agents bakers)
      in
      Lwt.return (fresh_bakers @ bakers_with_secret_keys)
