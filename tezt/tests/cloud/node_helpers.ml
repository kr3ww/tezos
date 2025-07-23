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

let build_args ?data_dir_opt ~network ~with_yes_crypto arguments =
  let open Node in
  arguments
  @ (if is_public network then
       [
         Network (to_octez_network_options @@ to_public network);
         Synchronisation_threshold 1;
         Cors_origin "*";
         Expected_pow 26;
       ]
     else
       (if with_yes_crypto then [Allow_yes_crypto] else [])
       @ [Synchronisation_threshold 0; Cors_origin "*"; No_bootstrap_peers])
  @
  if
    (* We've just imported a rolling snapshot keeping few
       history. To switch to the configured history mode, which
       may have longer history, we need the
       --force-history-mode-switch option. *)
    Option.is_none data_dir_opt
  then [Force_history_mode_switch]
  else []

let may_init_from_snapshot node ?data_dir ?dal_config ~network ~snapshot ~name
    agent =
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
          import_snapshot
            ~delete_snapshot_file:(snapshot = No_snapshot)
            ~no_check:true
            ~name
            node
            snapshot_file_path
      | None -> Lwt.return_unit)

let init ?(arguments = []) ?data_dir ?identity_file ?dal_config ?env
    ~rpc_external ~name network ~with_yes_crypto ~snapshot ?ppx_profiling cloud
    agent =
  toplog "Initializing an L1 node for %s" name ;
  let arguments =
    build_args ?data_dir_opt:data_dir ~network ~with_yes_crypto arguments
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
  let* () = Node.config_init node [Cors_origin "*"] in
  match network with
  | #Network.public -> (
      match data_dir with
      | Some _ ->
          let* () = may_copy_node_identity_file agent node identity_file in
          let* () = Node.Agent.run ?ppx_profiling ?env node arguments in
          let* () = Node.wait_for_ready node in
          Lwt.return node
      | None ->
          toplog
            "No data dir given, we will attempt to bootstrap the node from a \
             rolling snapshot." ;
          let* () = may_copy_node_identity_file agent node identity_file in
          let* () =
            may_init_from_snapshot
              node
              ?data_dir
              ?dal_config
              ~network
              ~snapshot
              ~name
              agent
          in
          toplog "Launching the node %s." name ;
          let* () = Node.Agent.run ?ppx_profiling ?env node arguments in
          toplog "Waiting for the node %s to be ready." name ;
          let* () = Node.wait_for_ready node in
          toplog "Node %s is ready." name ;
          let* () = Node.wait_for_synchronisation ~statuses:["synced"] node in
          toplog "Node %s is bootstrapped" name ;
          Lwt.return node)
  | _ (* private network *) -> (
      match data_dir with
      | None ->
          let* () =
            may_init_from_snapshot
              node
              ?data_dir
              ?dal_config
              ~network
              ~snapshot
              ~name
              agent
          in
          let* () = Node.Agent.run ?ppx_profiling ?env node arguments in
          let* () = Node.wait_for_ready node in
          Lwt.return node
      | Some _ ->
          let* () = may_copy_node_identity_file agent node identity_file in
          let* () = Node.Agent.run ?env ?ppx_profiling node arguments in
          let* () = Node.wait_for_ready node in
          Lwt.return node)
