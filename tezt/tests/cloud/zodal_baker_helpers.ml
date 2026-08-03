(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>       *)
(*                                                                           *)
(*****************************************************************************)

open Agent_kind
open Scenarios_helpers
open Tezos

type baker = {
  node : Node.t;
  dal_node : Zodal_node.t option;
  baker : Agnostic_baker.t;
  accounts : Baker_helpers.baker_account list;
}

let init_baker cloud ~data_dir ~external_rpc ~network ~memtrace
    ~ppx_profiling_verbosity ~ppx_profiling_backends ~with_dal
    ~node_p2p_endpoint ~dal_node_p2p_endpoint ~baker_accounts i agent =
  let name = name_of_daemon (Baker_l1_node i) in
  toplog "Init baker %s: L1 node" name ;
  let data_dir = data_dir |> Option.map (fun data_dir -> data_dir // name) in
  let* node =
    Node_helpers.init
      ?data_dir
      ~arguments:Node.[Peer node_p2p_endpoint]
      ~name
      ~rpc_external:external_rpc
      network
      ~with_yes_crypto:false
      ~snapshot:Snapshot_helpers.No_snapshot
      ~ppx_profiling_verbosity
      ~ppx_profiling_backends
      cloud
      agent
  in
  let* dal_node =
    if not with_dal then Lwt.return_none
    else (
      toplog "Init baker %s: ZODA attester DAL node" name ;
      (* The attester serves this baker's delegates, so the daemon's
         monitor-attestable-slots worker gets their per-pkh verdicts. *)
      let attesters =
        List.map
          (fun {Baker_helpers.delegate; _} -> delegate.Account.public_key_hash)
          baker_accounts
      in
      let* dal_node =
        Zodal_node.Agent.create
          ~name:(name_of_daemon (Baker_dal_node i))
          ~node
          ~attesters
          ~peers:(Option.to_list dal_node_p2p_endpoint)
          cloud
          agent
      in
      let* () =
        Zodal_node.Agent.run
          ~prometheus:Tezt_cloud_cli.prometheus
          ~memtrace
          ~event_level:`Notice
          ~ppx_profiling_verbosity
          ~ppx_profiling_backends
          dal_node
      in
      Lwt.return_some dal_node)
  in
  let* client = Client.Agent.create ~endpoint:(Node node) agent in
  let* () =
    Lwt_list.iter_s
      (fun {Baker_helpers.delegate; _} ->
        Client.import_secret_key
          client
          delegate.Account.secret_key
          ~alias:delegate.Account.alias)
      baker_accounts
  in
  let delegates =
    List.map
      (fun {Baker_helpers.delegate; _} -> delegate.Account.alias)
      baker_accounts
  in
  let dal_node_rpc_endpoint = Option.map Zodal_node.as_rpc_endpoint dal_node in
  toplog "Init baker %s: agnostic baker daemon" name ;
  let* baker =
    Agnostic_baker.Agent.init
      ~name:(Format.asprintf "baker-%d" i)
      ~delegates
      ~client
      ?dal_node_rpc_endpoint
      ~ppx_profiling_verbosity
      ~ppx_profiling_backends
      node
      cloud
      agent
  in
  Lwt.return {node; dal_node; baker; accounts = baker_accounts}

let init_bakers cloud ~data_dir ~external_rpc ~network ~memtrace
    ~ppx_profiling_verbosity ~ppx_profiling_backends ~with_dal
    ~node_p2p_endpoint ~dal_node_p2p_endpoint ~baker_accounts next_agent =
  Lwt_list.mapi_p
    (fun i accounts ->
      let* agent = next_agent ~name:(name_of (Baker i)) in
      init_baker
        cloud
        ~data_dir
        ~external_rpc
        ~network
        ~memtrace
        ~ppx_profiling_verbosity
        ~ppx_profiling_backends
        ~with_dal
        ~node_p2p_endpoint
        ~dal_node_p2p_endpoint
        ~baker_accounts:accounts
        i
        agent)
    baker_accounts
