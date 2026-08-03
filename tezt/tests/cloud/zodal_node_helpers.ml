(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>       *)
(*                                                                           *)
(*****************************************************************************)

open Agent_kind
open Scenarios_helpers
open Tezos
open Yes_crypto

type observer = {
  node : Node.t;
  dal_node : Zodal_node.t;
  topic : [`Slot_indexes of int list | `Pkh of string];
}

type producer = {
  node : Node.t;
  dal_node : Zodal_node.t;
  client : Client.t;
  account : Account.key;
  is_ready : unit Lwt.t;
  slot_index : int;
}

(* Producer functions *)

let init_producer cloud ~data_dir ~simulate_network ~external_rpc ~network
    ~snapshot ~memtrace ~ppx_profiling_verbosity ~ppx_profiling_backends
    ~node_p2p_endpoint ~dal_node_p2p_endpoint ?publish_slots_regularly account i
    slot_index agent =
  let name = name_of_daemon (Producer_l1_node i) in
  toplog "Initializing the ZODA DAL producer %s" name ;
  let data_dir = data_dir |> Option.map (fun data_dir -> data_dir // name) in
  toplog "Init producer %s: init L1 node" name ;
  let env, with_yes_crypto = may_set_yes_crypto_env simulate_network in
  let* node =
    Node_helpers.init
      ?env
      ?data_dir
      ~name
      ~arguments:Node.[Peer node_p2p_endpoint]
      ~rpc_external:external_rpc
      network
      ~with_yes_crypto
      ~snapshot
      ~ppx_profiling_verbosity
      ~ppx_profiling_backends
      cloud
      agent
  in
  let endpoint = Client.Node node in
  toplog "Init producer %s: create client" name ;
  let* client = Client.Agent.create ~endpoint agent in
  toplog "Init producer %s: import key" name ;
  let* () =
    Client.import_secret_key
      client
      ~endpoint
      account.Account.secret_key
      ~alias:account.Account.alias
  in
  toplog "Init producer %s: reveal account" name ;
  let*? process = Client.reveal client ~endpoint ~src:account.Account.alias in
  let* _ = Process.wait process in
  toplog "Init producer %s: create DAL node" name ;
  (* [--publish-slots-regularly] wants the raw unencrypted secret key so the
     node can forge and sign its own [Publish_commitment] operations. *)
  let publish_slots_regularly =
    Option.map
      (fun frequency ->
        ( frequency,
          slot_index,
          Account.require_unencrypted_secret_key
            ~__LOC__
            account.Account.secret_key ))
      publish_slots_regularly
  in
  let* dal_node =
    Zodal_node.Agent.create
      ~name:(name_of_daemon (Producer_dal_node i))
      ~node
      ~observers:[slot_index]
      ~peers:(Option.to_list dal_node_p2p_endpoint)
      ?publish_slots_regularly
      cloud
      agent
  in
  toplog "Init producer %s: run DAL node" name ;
  let otel = Cloud.open_telemetry_endpoint cloud in
  (* We do not await readiness: like the KZG producer, publication waits on
     [is_ready] instead (see {!producers_not_ready}). *)
  let is_ready =
    Zodal_node.Agent.run
      ~prometheus:Tezt_cloud_cli.prometheus
      ?otel
      ~memtrace
      ~event_level:`Notice
      ~ppx_profiling_verbosity
      ~ppx_profiling_backends
      dal_node
  in
  Lwt.return {client; node; dal_node; account; is_ready; slot_index}

let produce_slot ~client ~producers ~producers_delay level i =
  if level mod producers_delay = 0 then (
    let producer = List.nth producers i in
    let index = producer.slot_index in
    toplog "Producing a ZODA slot for index %d at level %d" index level ;
    (* A short, per-(level, index) unique payload; the node ZODA-encodes and
       pads it to the slot size using the cryptobox parameters it fetched from
       L1. *)
    let content = Format.asprintf "%d:%d" level index in
    let* _ = Node.wait_for_level producer.node level in
    (* Post to the producer's own node (which holds and disseminates the slot),
       but inject the publish operation via [client] — the caller passes the
       baking node's client so the operation lands directly in the mempool that
       gets baked, avoiding a cross-L1-node propagation race. *)
    let* publication_commitment =
      Zodal_node.post_slot producer.dal_node ~slot_index:index content
    in
    let* () =
      Zodal_common.Helpers.publish_commitment
        client
        ~source:producer.account.Account.alias
        ~slot_index:index
        ~publication_commitment
    in
    Log.info
      "ZODA publish_commitment for index %d injected at level %d"
      index
      level ;
    Lwt.return_unit)
  else Lwt.return_unit

let producers_not_ready ~producers =
  (* If not all producer nodes are ready, defer publication for this level;
     another attempt happens at the next level. *)
  let producer_ready producer =
    match Lwt.state producer.is_ready with
    | Sleep -> true
    | Fail exn -> Lwt.reraise exn
    | Return () -> false
  in
  List.for_all producer_ready producers

(* Observer functions *)

let init_observer cloud ~data_dir ~simulate_network ~external_rpc ~network
    ~snapshot ~memtrace ~ppx_profiling_verbosity ~ppx_profiling_backends
    ~node_p2p_endpoint ~dal_node_p2p_endpoint ~topic i agent : observer Lwt.t =
  let name = name_of_daemon (Observer_l1_node i) in
  toplog "Initializing the ZODA DAL observer %s" name ;
  let data_dir = data_dir |> Option.map (fun data_dir -> data_dir // name) in
  let env, with_yes_crypto = may_set_yes_crypto_env simulate_network in
  let* node =
    Node_helpers.init
      ?env
      ?data_dir
      ~name
      ~arguments:Node.[Peer node_p2p_endpoint]
      ~rpc_external:external_rpc
      network
      ~with_yes_crypto
      ~snapshot
      ~ppx_profiling_verbosity
      ~ppx_profiling_backends
      cloud
      agent
  in
  (* [`Slot_indexes] → subscribe to those slots' lines ([--observer]); [`Pkh] →
     serve a delegate as an attester ([--attester]). *)
  let observers, attesters =
    match topic with
    | `Slot_indexes slot_indexes -> (slot_indexes, [])
    | `Pkh pkh -> ([], [pkh])
  in
  let* dal_node =
    Zodal_node.Agent.create
      ~name:(name_of_daemon (Observer_dal_node i))
      ~node
      ~observers
      ~attesters
      ~peers:(Option.to_list dal_node_p2p_endpoint)
      cloud
      agent
  in
  let otel = Cloud.open_telemetry_endpoint cloud in
  let* () =
    Zodal_node.Agent.run
      ~prometheus:Tezt_cloud_cli.prometheus
      ?otel
      ~memtrace
      ~event_level:`Notice
      ~ppx_profiling_verbosity
      ~ppx_profiling_backends
      dal_node
  in
  Lwt.return ({node; dal_node; topic} : observer)
