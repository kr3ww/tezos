(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2024 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

open Tezos
open Common

let yes_crypto_env =
  String_map.add
    Tezos_crypto.Helpers.yes_crypto_environment_variable
    "y"
    String_map.empty

module Node = struct
  let runner_of_agent = Agent.runner

  include Node

  (** If a local snapshot file is present, upload it to the agent.
      Then, the agent checks if a snapshot file is present
      and download a fresh one if not. *)
  let ensure_snapshot agent network =
    let filename = "." // (Network.to_string network ^ ".snapshot") in
    let runner = runner_of_agent agent in
    let* () =
      if Sys.file_exists filename then
        Tezt_cloud.Agent.copy agent ~destination:filename ~source:filename
        |> Lwt.map ignore
      else Lwt.return_unit
    in
    let* () =
      if Runner.Sys.file_exists ?runner filename then (
        toplog "Reusing existing snapshot" ;
        Lwt.return_unit)
      else (
        toplog "Downloading a rolling snapshot" ;
        Process.spawn
          ?runner
          "wget"
          ["-O"; filename; sf "%s/rolling" (Network.snapshot_service network)]
        |> Process.check)
    in
    Lwt.return filename

  (** We are running a network with yes-crypto.
      We don't want to connect with the real network.
  *)
  let isolated_config ~peers ~network =
    [
      No_bootstrap_peers;
      Connections (List.length peers);
      Synchronisation_threshold 0;
      Network (Network.to_octez_network_options network);
      Expected_pow 0;
      Cors_origin "*";
    ]

  (** [--private-mode] is mainly useful for the bootstrap node
      because it is used first to bootstrap a node with real network peers
      before being disconnected.
      For the other node, it's an extra security but their ip/identity should
      not be advertised to the external world anyway.
  *)
  let isolated_args peers =
    Private_mode
    :: List.fold_left
         (fun acc peer -> Peer peer :: acc)
         [Allow_yes_crypto; Force_history_mode_switch]
         peers

  (* When trying to only bootstrap the network from a snapshot, I had errors
     about missing block metadata, which is likely (I guess?) to be because
     of data not included in the snapshot.

     > initializing irmin context at /tmp/tezt-2300623/1/baker-0-node/context
     > successfully migrated nonces: legacy nonces are safe to delete
     > Voting pass for liquidity baking toggle vote
     > Voting pass for adaptive issuance vote
     > failed to forge block for baker_17 (tz1gjJfsjbB2ZwBfG7SiCxXUKWLvyLEEvP7U) --
     >   Error:
     >     Unable to find block BKuTmkDidyuRZbUzKUPy1oyatuN3jQb3Hsbp7ZSdecRSyohKBmx's metadata.

     That's why the bootstrap node first sync for few levels before being disconnected
     from the real network.
  *)
  let init_bootstrap_node_from_snapshot ~peers (agent, node) network =
    let* snapshot = ensure_snapshot agent network in
    let* () =
      let toplog s = toplog "/!\\ %s /!\\" s in
      toplog "Bootstrapping node using the real world" ;
      let config =
        [
          Network (Network.to_octez_network_options network);
          Expected_pow 26;
          Cors_origin "*";
          Synchronisation_threshold 1;
        ]
      in
      let* () = Node.config_init node config in
      let* () = Node.snapshot_import ~no_check:false node snapshot in
      let* () = run node [] in
      let* level = get_level node in
      let* () = wait_for_ready node in
      toplog __LOC__ ;
      let* _new_level = wait_for_level node (level + 2) in
      toplog __LOC__ ;
      let* () = terminate node in
      Lwt.return_unit
    in
    toplog "Reset node config for private a yes-crypto network" ;
    let config = isolated_config ~peers ~network in
    let* () = Node.config_reset node config in
    let arguments = isolated_args peers in
    let* () = run ~env:yes_crypto_env node arguments in
    wait_for_ready node

  (** Initialize a node, which means:
      - configure it for a private network with yes-crypto enabled
      - import the relevant snapshot
      - run it with yes-crypto enabled and allowed peer lists
  *)
  let init_node_from_snapshot ~peers (agent, node) network =
    let* snapshot = ensure_snapshot agent network in
    let config = isolated_config ~peers ~network in
    let* () = Node.config_init node config in
    let* () = Node.snapshot_import ~no_check:false node snapshot in
    let arguments = isolated_args peers in
    let* () = run ~env:yes_crypto_env node arguments in
    (* Everybody starts with the same snapshot and will be considered sync
       (and almost is), no need to wait for synchronisation. *)
    wait_for_ready node

  (** Initialize the node,
      create the associated client,
      create the yes-wallet (with provided aliases if any).
  *)
  let init ?(bootstrap = false) ?aliases ~peers network (agent, node, name) =
    toplog "Inititializing a L1 node (public network): %s" name ;
    let* () =
      if bootstrap then
        init_bootstrap_node_from_snapshot ~peers (agent, node) network
      else init_node_from_snapshot ~peers (agent, node) network
    in
    let* client =
      let name = name ^ "-client" in
      Client.Agent.create ~name agent
    in
    let* yes_wallet =
      let name = name ^ "-yes-wallet" in
      Yes_wallet.Agent.create ~name agent
    in
    let* _filename =
      Yes_wallet.create_from_context
        ?aliases
        ~node
        ~client
        ~network:(Network.to_string network)
        yes_wallet
    in
    Lwt.return client
end

module Cli = struct
  include Cli

  let section =
    Clap.section
      ~description:
        "All the options related to running L1 scenarions onto the cloud"
      "Cloud L1"

  let network_typ : [`Mainnet | `Ghostnet] Clap.typ =
    Clap.typ
      ~name:"network"
      ~dummy:`Ghostnet
      ~parse:(function
        | "mainnet" -> Some `Mainnet | "ghostnet" -> Some `Ghostnet | _ -> None)
      ~show:Network.to_string

  let network =
    Clap.default
      ~section
      ~long:"network"
      ~placeholder:"<mainnet|ghostnet>"
      ~description:"Allow to specify a network to use for the scenario"
      network_typ
      `Ghostnet

  let stake =
    Clap.default
      ~section
      ~long:"stake"
      ~placeholder:"<integer>,<integer>,<integer>,..."
      ~description:
        "By default, each delegate will run its own baker node. You can \
         aggregate delegates into pools by specifyinf the expected stake \
         repartition. Each number specify the number of shares old by one \
         baker. The total stake is given by the sum of all shares. Delegates \
         will be distributed amongs pools in order to (approximately) respect \
         the given stake distribution."
      (Cli.list_of_int ~dummy:[] "stake")
      []

  let stake_machine_type =
    let stake_machine_type_typ =
      Cli.list ~name:"stake_machine_type" ~dummy:["foo"] Fun.id Fun.id
    in
    Clap.optional
      ~section
      ~long:"stake-machine-type"
      ~placeholder:"<machine_type>,<machine_type>,<machine_type>, ..."
      ~description:
        "Specify the machine type used by the stake. The nth machine type will \
         be assigned to the nth stake specified with [--stake]. If less \
         machine types are specified, the default one will be used."
      stake_machine_type_typ
      ()

  let octez_release =
    Clap.optional_string
      ~section
      ~long:"octez-release"
      ~placeholder:"<tag>"
      ~description:
        "Use the octez release <tag> instead of local octez binaries."
      ()

  let tps =
    Clap.default_int
      ~section
      ~long:"tps"
      ~description:"Transactions per second generated by stresstest"
      1
end

type configuration = {
  stake : int list;
  stake_machine_type : string list option;
  network : [`Mainnet | `Ghostnet];
  tps : int;
}

type bootstrap = {node : Node.t; node_p2p_endpoint : string; client : Client.t}

type baker = {node : Node.t; baker : Baker.t; accounts : Account.key list}

type t = {
  configuration : configuration;
  cloud : Cloud.t;
  bootstrap : bootstrap;
  bakers : baker list;
}

let init_baker ?aliases ~peers (configuration : configuration) accounts
    (agent, node, name) =
  let* client =
    toplog "init_baker: Initialize node" ;
    let name = name ^ "-node" in
    Node.init ?aliases ~peers configuration.network (agent, node, name)
  in
  let* baker =
    toplog "init_baker: Initialize baker" ;
    let name = name ^ "-baker" in
    let* baker =
      let protocol =
        Network.default_protocol (configuration.network :> Network.t)
      in
      Baker.Agent.init
        ~env:yes_crypto_env
        ~name
        ~delegates:(List.map (fun account -> account.Account.alias) accounts)
        ~protocol
        ~client
        node
        agent
    in
    let* () = Baker.wait_for_ready baker in
    toplog "init_baker: %s is ready!" name ;
    Lwt.return baker
  in
  Lwt.return {node; baker; accounts}

let init_network ?aliases ~peers cloud (configuration : configuration) teztale
    ((agent, node, _) as resources) =
  let* bootstrap =
    let () = toplog "init_network: Initializing the bootstrap node" in
    let* client =
      Node.init ?aliases ~bootstrap:true ~peers configuration.network resources
    in
    let* () =
      let () = toplog "init_network: Add a Teztale archiver" in
      Teztale.add_archiver
        teztale
        agent
        ~node_name:(Node.name node)
        ~node_port:(Node.rpc_port node)
    in
    let* () = add_prometheus_source ~node cloud agent (Node.name node) in
    let bootstrap = {node; node_p2p_endpoint = Node.point_str node; client} in
    Lwt.return bootstrap
  in
  let* baker_accounts =
    let* addreses = Client.list_known_addresses bootstrap.client in
    let* accounts =
      toplog "init_network: Fetching baker accounts from client" ;
      Lwt_list.map_s
        (fun (alias, _key) -> Client.show_address ~alias bootstrap.client)
        addreses
    in
    let* accounts =
      toplog "init_network: Fetching baker accounts baking power from client" ;
      Lwt_list.map_s
        (fun account ->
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
                  account.Account.public_key_hash;
                  "current_baking_power";
                ]
                bootstrap.client)
          in
          Lwt.return (account, power |> JSON.as_string |> int_of_string))
        accounts
    in
    toplog "init_network: %d baker accounts" (List.length accounts) ;
    Lwt.return accounts
  in
  Lwt.return (bootstrap, baker_accounts)

(** Reserves resources for later usage. *)
let agent_and_node next_agent ~name =
  let* agent = next_agent ~name in
  let* node = Node.Agent.create ~name agent in
  Lwt.return (agent, node, name)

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
    List.sort (fun a b -> Int.compare a b) stake
    |> List.map (fun s -> (s, []))
    |> Array.of_list
  in
  (* [missing i] is the baking power still needed to match the expected target *)
  let missing i = fst distribution.(i) in
  let switch i j =
    let tmp = distribution.(i) in
    distribution.(i) <- distribution.(j) ;
    distribution.(j) <- tmp
  in
  (* [update_order i] update the place of i-th element in order to keep the array
     in ascending order of missing baking power to match the target *)
  let rec update_order i =
    if i > 0 then
      if missing (i - 1) > missing i then (
        switch (i - 1) i ;
        update_order (i - 1))
      else ()
    else if i < Array.length distribution - 1 then
      if missing (i + 1) < missing i then (
        switch (i + 1) i ;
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

let init ~(configuration : configuration) cloud next_agent =
  let () = toplog "Init" in
  (* First, we allocate agents and node address/port in order to have the
     peer list known when initializing. *)
  let* ((bootstrap_agent, bootstrap_node, _) as bootstrap) =
    agent_and_node next_agent ~name:"bootstrap"
  in
  let* bakers_with_alias =
    let () = toplog "Fetching bakers info from tzkt" in
    Network.get_baker_aliases configuration.network
  in
  let aliases =
    List.filter_map
      (function
        | None, _, _ -> None
        | Some alias, address, public_key ->
            Some Yes_wallet.{alias; address; public_key})
      bakers_with_alias
  in
  let* baker_agents =
    let n =
      if configuration.stake = [] then List.length bakers_with_alias
      else List.length configuration.stake
    in
    List.init n (fun i -> i)
    |> Lwt_list.map_s @@ fun i ->
       agent_and_node next_agent ~name:(sf "baker-%d" i)
  in
  let* teztale = init_teztale cloud bootstrap_agent in
  let* () = init_explorus cloud bootstrap_node in
  let* bootstrap, baker_accounts =
    let peers : string list =
      List.map (fun (_, node, _) -> Node.point_str node) baker_agents
    in
    let aliases = Yes_wallet.List aliases in
    init_network ~aliases ~peers cloud configuration teztale bootstrap
  in
  let* bakers =
    toplog "Initializing bakers" ;
    let distribution =
      match configuration.stake with
      | [] -> List.map (fun (a, _) -> [a]) baker_accounts
      | stake -> distribute_delegates stake baker_accounts
    in
    Lwt_list.mapi_p
      (fun i accounts ->
        let agent = List.nth baker_agents i in
        let peers =
          Node.point_str bootstrap_node
          :: List.filter_map
               (fun ((_, n, _) as a) ->
                 if a == agent then None else Some (Node.point_str n))
               baker_agents
        in
        let aliases =
          List.filter
            (fun Yes_wallet.{public_key; _} ->
              List.exists (fun a -> a.Account.public_key = public_key) accounts)
            aliases
        in
        let aliases = Yes_wallet.List aliases in
        init_baker ~aliases ~peers configuration accounts agent)
      distribution
  in
  toplog "%s" __LOC__ ;
  let* () =
    Client.stresstest
      ~source_accounts:(List.map fst baker_accounts)
      ~tps:configuration.tps
      bootstrap.client
  in
  Lwt.return {cloud; configuration; bootstrap; bakers}

let wait_for_level t level =
  let* _ = Node.wait_for_level t.bootstrap.node level in
  Lwt.return_unit

let on_level t level =
  let* () = wait_for_level t level in
  toplog "Start process level %d" level ;
  Lwt.return t

let rec loop t level =
  let p = on_level t level in
  let* t = p in
  loop t (level + 1)

let configuration =
  let stake = Cli.stake in
  let stake_machine_type = Cli.stake_machine_type in
  let network = Cli.network in
  let tps = Cli.tps in
  {stake; stake_machine_type; network; tps}

let benchmark () =
  toplog "Parsing CLI done" ;
  let vms = `Bootstrap :: List.map (fun i -> `Baker i) configuration.stake in
  let docker_image =
    Option.map (fun tag -> Configuration.Octez_release {tag}) Cli.octez_release
  in
  let default_vm_configuration = Configuration.make ?docker_image () in
  let vms =
    vms
    |> List.map (function
           | `Bootstrap -> default_vm_configuration
           | `Baker i -> (
               match configuration.stake_machine_type with
               | None -> default_vm_configuration
               | Some list -> (
                   try
                     let machine_type = List.nth list i in
                     Configuration.make ?docker_image ~machine_type ()
                   with _ -> default_vm_configuration)))
  in
  Cloud.register
  (* docker images are pushed before executing the test in case binaries are modified locally. This way we always use the latest ones. *)
    ~vms
    ~proxy_files:[Uses.path Constant.yes_wallet]
    ~__FILE__
    ~title:"L1 simulation"
    ~tags:[Tag.cloud; "l1"]
    (fun cloud ->
      toplog "Creating the agents" ;
      let agents = Cloud.agents cloud in
      toplog "Created the agents %d" (List.length agents) ;
      (* We give to the [init] function a sequence of agents (and cycle if
         they were all consumed). We set their name only if the number of
         agents is the computed one. Otherwise, the user has mentioned
         explicitely a reduced number of agents and it is not clear how to give
         them proper names. *)
      let set_name agent name =
        if List.length agents = List.length vms then
          Cloud.set_agent_name cloud agent name
        else Lwt.return_unit
      in
      let next_agent =
        let f = List.to_seq agents |> Seq.cycle |> Seq.to_dispenser in
        fun ~name ->
          let agent = f () |> Option.get in
          let* () = set_name agent name in
          Lwt.return agent
      in
      let* t = init ~configuration cloud next_agent in
      toplog "Starting main loop" ;
      let* l = Network.get_level (Node.as_rpc_endpoint t.bootstrap.node) in
      loop t (l + 1))

let register () = benchmark ()
