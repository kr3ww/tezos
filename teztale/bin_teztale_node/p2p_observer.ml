(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Direct P2P swarm participant using the real [Distributed_db_message] wire
    protocol, without any of [Tezos_shell]'s validator / prevalidator / store
    machinery.  Inbound messages are surfaced to a [handle] callback; on each
    new peer we kick the conversation with [Get_current_branch] +
    [Get_current_head] so peers start advertising. *)

type net =
  (Distributed_db_message.t, Peer_metadata.t, Connection_metadata.t) P2p.t

type connection =
  ( Distributed_db_message.t,
    Peer_metadata.t,
    Connection_metadata.t )
  P2p.connection

type t = {p2p : net; shutdown : unit -> unit Lwt.t}

let log fmt = Format.kasprintf (fun s -> Format.printf "[p2p] %s@." s) fmt

let peer_metadata_cfg : Peer_metadata.t P2p_params.peer_meta_config =
  {
    peer_meta_encoding = Peer_metadata.encoding;
    peer_meta_initial = Peer_metadata.empty;
    score = Peer_metadata.score;
  }

(* We keep [disable_mempool = false] so peers gossip mempool operations to us
   (needed for the consensus-operation monitor feed). *)
let connection_metadata_cfg () :
    Connection_metadata.t P2p_params.conn_meta_config =
  let value =
    {Connection_metadata.disable_mempool = false; private_node = false}
  in
  {
    conn_meta_encoding = Connection_metadata.encoding;
    private_node = (fun {Connection_metadata.private_node; _} -> private_node);
    conn_meta_value = (fun () -> value);
  }

(* This is a passive observer, not a relay: keep the connection count low. *)
let conservative_limits =
  {
    P2p_limits.default with
    min_connections = 5;
    expected_connections = 10;
    max_connections = 15;
  }

let init_p2p ~data_dir ~(network : Config_file.blockchain_network) ~listen_port
    ~expected_pow =
  let open Lwt_result_syntax in
  let identity_file = Filename.concat data_dir "identity.json" in
  let*! () = Lwt_utils_unix.create_dir data_dir in
  let* identity =
    Identity_file.init
      ~check_data_dir:(fun ~data_dir:_ -> return_unit)
      ~identity_file
      ~expected_pow
  in
  let* trusted_points =
    Config_file.resolve_bootstrap_addrs network.default_bootstrap_peers
  in
  let config =
    {
      P2p.listening_port = Some listen_port;
      listening_addr = None;
      advertised_port = Some listen_port;
      discovery_port = None;
      discovery_addr = None;
      trusted_points;
      peers_file = Filename.concat data_dir "peers.json";
      private_mode = false;
      identity;
      proof_of_work_target =
        Tezos_crypto.Crypto_box.make_pow_target expected_pow;
      trust_discovered_peers = false;
      reconnection_config = Point_reconnection_config.default;
      disable_peer_discovery = false;
    }
  in
  let conn_meta_cfg = connection_metadata_cfg () in
  let msg_cfg = Distributed_db_message.cfg network.chain_name in
  P2p.create
    ~config
    ~limits:conservative_limits
    peer_metadata_cfg
    conn_meta_cfg
    msg_cfg

let kick_peer p2p ~chain_id peer_id =
  match P2p.find_connection_by_peer_id p2p peer_id with
  | None -> ()
  | Some conn ->
      ignore
        (P2p.try_send
           p2p
           conn
           (Distributed_db_message.Get_current_branch chain_id)
          : bool) ;
      ignore
        (P2p.try_send
           p2p
           conn
           (Distributed_db_message.Get_current_head chain_id)
          : bool)

let watch_connections p2p ~chain_id =
  let stream, _stopper = P2p.watcher p2p in
  Lwt.async (fun () ->
      Lwt_stream.iter
        (fun ev ->
          match ev with
          | P2p_connection.P2p_event.Connection_established (_conn_id, peer_id)
            ->
              kick_peer p2p ~chain_id peer_id
          | _ -> ())
        stream)

let recv_loop ~handle p2p =
  let rec loop () =
    let open Lwt_syntax in
    let* conn, msg = P2p.recv_any p2p in
    let* () = handle p2p conn msg in
    loop ()
  in
  Lwt.async loop

let create ~data_dir ~network ~listen_port ~expected_pow ~handle =
  let open Lwt_result_syntax in
  let* p2p = init_p2p ~data_dir ~network ~listen_port ~expected_pow in
  let chain_id = Chain_id.of_block_hash network.genesis.block in
  P2p.activate p2p ;
  watch_connections p2p ~chain_id ;
  recv_loop ~handle p2p ;
  log "joined swarm (%a)" Distributed_db_version.Name.pp network.chain_name ;
  let shutdown () = P2p.shutdown p2p in
  return {p2p; shutdown}

let shutdown t = t.shutdown ()
