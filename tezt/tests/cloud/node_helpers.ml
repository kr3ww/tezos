(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Nomadic Labs, <contact@nomadic-labs.com>               *)
(* Copyright (c) 2025 Trilitech <contact@trili.tech>                         *)
(*                                                                           *)
(*****************************************************************************)

open Network
open Scenarios_helpers
open Snapshot_helpers
open Tezos
open Yes_crypto

let may_copy_node_identity_file agent node = function
  | None -> Lwt.return_unit
  | Some source ->
      toplog "Copying the node identity file" ;
      let* _ =
        Agent.copy agent ~source ~destination:(Node.identity_file node)
      in
      Lwt.return_unit

let yes_wallet agent =
  let name = Tezt_cloud.Agent.name agent ^ "-yes-wallet" in
  Yes_wallet.Agent.create ~name agent

(** We are running a private network with yes-crypto enabled.
      We don't want to connect with the real network.
  *)
let isolated_config ~peers ~network ~delay =
  Node.
    [
      No_bootstrap_peers;
      Connections (List.length peers);
      Synchronisation_threshold (if List.length peers < 2 then 1 else 2);
      Network Network.(to_octez_network_options @@ to_public network);
      Expected_pow 0;
      Cors_origin "*";
      Storage_maintenance_delay (string_of_int delay);
    ]

(** [--private-mode] is mainly useful for the bootstrap node
      because it is used first to bootstrap a node with real network peers
      before being disconnected.
      For the other node, it's an extra security but their ip/identity should
      not be advertised to the external world anyway.
  *)
let isolated_args peers =
  Node.(
    Private_mode
    :: List.fold_left
         (fun acc peer -> Peer peer :: acc)
         [Allow_yes_crypto; Force_history_mode_switch]
         peers)

let build_args ?data_dir_opt ?(peers = []) ~private_mode ~network
    ~with_yes_crypto arguments =
  let open Node in
  arguments
  @ (if is_public network then
       [
         Network (to_octez_network_options @@ to_public network);
         Synchronisation_threshold 1;
         Cors_origin "*";
         Expected_pow 26;
       ]
     else [Synchronisation_threshold 0; Cors_origin "*"; No_bootstrap_peers])
  @ (if with_yes_crypto then [Allow_yes_crypto] else [])
  @ (if
       (* We've just imported a rolling snapshot keeping few
          history. To switch to the configured history mode, which
          may have longer history, we need the
          --force-history-mode-switch option. *)
       Option.is_none data_dir_opt
     then [Force_history_mode_switch]
     else [])
  @ (if private_mode then [Private_mode] else [])
  @ List.fold_left (fun acc peer -> Peer peer :: acc) [] peers

let number_of_bakers ~snapshot ~network cloud agent name =
  let* node =
    Node.Agent.create ~metadata_size_limit:false ~name:"tmp-node" cloud agent
  in
  let* snapshot =
    Snapshot_helpers.ensure_snapshot
      ~agent
      ~name
      ~network:(Network.to_public network)
      snapshot
  in
  let* () =
    Node.config_init node (isolated_config ~peers:[] ~network ~delay:0)
  in
  let* () =
    Snapshot_helpers.import_snapshot ~no_check:true ~name node snapshot
  in
  let* () =
    Node.Agent.run
      node
      (build_args ~private_mode:true ~network ~with_yes_crypto:true [])
  in
  let* () = Node.wait_for_ready node in
  let* client =
    Client.Agent.create ~name:"tmp-client" ~endpoint:(Node node) agent
  in
  let* n =
    Client.(
      rpc GET ["chains"; "main"; "blocks"; "head"; "context"; "delegates"])
      client
    |> Lwt.map (fun json -> JSON.(json |> as_list |> List.length))
  in
  let* () = Node.Agent.terminate node in
  Lwt.return n

let add_migration_offset_to_config ?migration_offset ~network node snapshot =
  let* level = get_snapshot_info_level node snapshot in
  match migration_offset with
  | None -> Lwt.return_unit
  | Some migration_offset ->
      let* network_config =
        match network with
        | `Mainnet -> Lwt.return Node.Config_file.mainnet_network_config
        | `Ghostnet -> Lwt.return Node.Config_file.ghostnet_network_config
        | _ ->
            Lwt.fail_with
              "Migration scenarios are only supported for Mainnet and Ghostnet."
      in
      let migration_level = level + migration_offset in
      toplog "Add UAU entry for level : %d" migration_level ;
      Node.Config_file.update node (fun json ->
          JSON.put
            ( "network",
              JSON.annotate
                ~origin:"add_migration_offset_to_config"
                network_config )
            json
          |> Node.Config_file.update_network_with_user_activated_upgrades
               [(migration_level, Protocol.Alpha)])

let may_init_from_snapshot node ?data_dir ?dal_config ~network ~snapshot
    ?migration_offset ~name agent =
  match data_dir with
  | Some _ -> Lwt.return_unit
  | None -> (
      toplog
        "No data dir given, we will attempt to bootstrap the node from a \
         rolling snapshot." ;
      let* snapshot_file_path =
        if is_public network then
          let* snapshot_file_path =
            ensure_snapshot ~agent ~name ~network:(to_public network) snapshot
          in
          Lwt.return_some snapshot_file_path
        else
          let* snapshot_file_path = ensure_snapshot_opt ~agent ~name snapshot in
          let* snapshot_network =
            match snapshot_file_path with
            | Some path ->
                let* network = get_snapshot_info_network node path in
                Lwt.return_some network
            | None -> Lwt.return_none
          in
          (* Set network *)
          let* () =
            Node.Config_file.(
              update
                node
                (match snapshot_network with
                | Some "mainnet" -> set_mainnet_network ()
                | Some "ghostnet" -> set_ghostnet_network ()
                | Some "rionet" -> set_rionet_network ()
                | Some "seoulnet" -> set_seoulnet_network ()
                | _ -> set_sandbox_network))
          in
          let* () =
            match dal_config with
            | None -> Lwt.return_unit
            | Some config ->
                Node.Config_file.(
                  update node (set_network_with_dal_config config))
          in
          Lwt.return snapshot_file_path
      in
      match snapshot_file_path with
      | Some snapshot_file_path ->
          let* () =
            add_migration_offset_to_config
              ?migration_offset
              ~network
              node
              snapshot_file_path
          in
          import_snapshot
            ~delete_snapshot_file:(snapshot = No_snapshot)
            ~no_check:true
            ~name
            node
            snapshot_file_path
      | None -> Lwt.return_unit)

let wait_next_level ?(offset = 1) node =
  Lwt.bind
    (Network.get_level (Node.as_rpc_endpoint node))
    (fun level -> Node.wait_for_level node (level + offset))

(* If trying to only bootstrap the network from a snapshot, you will have
   errors about missing block metadata, which is likely (I guess?) to be
   because of data not included in the snapshot.

   > initializing irmin context at /tmp/tezt-2300623/1/baker-0-node/context
   > successfully migrated nonces: legacy nonces are safe to delete
   > Voting pass for liquidity baking toggle vote
   > Voting pass for adaptive issuance vote
   > failed to forge block for
   > baker_17 (tz1gjJfsjbB2ZwBfG7SiCxXUKWLvyLEEvP7U)
   >   Error:
   >     Unable to find block
   >     BKuTmkDidyuRZbUzKUPy1oyatuN3jQb3Hsbp7ZSdecRSyohKBmx's metadata.

   That's why the bootstrap node first syncs for few levels before being
   disconnected from the real network.
*)
let init_bootstrap_node_from_snapshot ?migration_offset ~peers
    (agent, node, name) snapshot network =
  let* snapshot =
    ensure_snapshot ~agent ~name ~network:(Network.to_public network) snapshot
  in
  let* () =
    let toplog s = toplog "/!\\ %s /!\\" s in
    toplog "Bootstrapping node using the real world" ;
    let config =
      Node.
        [
          Network Network.(to_octez_network_options @@ to_public network);
          Expected_pow 26;
          Cors_origin "*";
          Synchronisation_threshold 1;
        ]
    in
    let* () = Node.config_init node config in
    let* () = import_snapshot ~no_check:true ~name node snapshot in
    let* () =
      (* When bootstrapping from the real network, we want to use the real time. *)
      let env = String_map.(add "FAKETIME" "+0" empty) in
      Node.run ~env node []
    in
    let* () = Node.wait_for_ready node in
    let* _new_level = wait_next_level ~offset:2 node in
    let* () = Node.terminate node in
    Lwt.return_unit
  in
  toplog "Reset node config for private a yes-crypto network" ;
  let config = isolated_config ~peers ~network ~delay:0 in
  let* () = Node.config_reset node config in
  let* () =
    add_migration_offset_to_config ?migration_offset ~network node snapshot
  in
  let arguments = isolated_args peers in
  let* () = Node.run ~env:yes_crypto_env node arguments in
  Node.wait_for_ready node

let init ?(config = []) ?(arguments = []) ?data_dir ?identity_file ?dal_config
    ?env ~rpc_external ~name network ~with_yes_crypto ~snapshot ?peers
    ?(private_mode = false) ?migration_offset ?ppx_profiling cloud agent =
  toplog "Initializing an L1 node for %s" name ;
  let arguments =
    build_args
      ?data_dir_opt:data_dir
      ?peers
      ~private_mode
      ~network
      ~with_yes_crypto
      arguments
  in
  let net_addr =
    if is_public network then
      (* for public networks deployments, we listen on all interfaces on both
         ipv4 and ipv6 *)
      "[::]"
      (* For sandbox deployments, we only listen on local interface, hence
         no connection could be made to us from outside networks. *)
    else "127.0.0.1"
  in
  toplog "Creating the agent %s." name ;
  let* node =
    Node.Agent.create
      ~rpc_external
      ~net_addr
      ~arguments
      ?data_dir
      ~name
      cloud
      agent
  in
  toplog "Initializing node configuration for %s" name ;
  let* () = Node.config_init node config in
  let* () =
    may_init_from_snapshot
      node
      ?data_dir
      ?dal_config
      ~network
      ~snapshot
      ?migration_offset
      ~name
      agent
  in
  let* () = may_copy_node_identity_file agent node identity_file in
  toplog "Launching the node %s." name ;
  let* () = Node.Agent.run ?ppx_profiling ?env node arguments in
  toplog "Waiting for the node %s to be ready." name ;
  let* () = Node.wait_for_ready node in
  toplog "Node %s is ready." name ;
  let* () =
    if is_public network then
      Node.wait_for_synchronisation ~statuses:["synced"; "stuck"] node
    else Lwt.return_unit
  in
  Lwt.return node
