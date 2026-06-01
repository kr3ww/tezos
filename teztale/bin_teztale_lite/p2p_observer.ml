(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** See module documentation in [p2p_observer.mli]. *)

type net =
  (Distributed_db_message.t, Peer_metadata.t, Connection_metadata.t) P2p.t

type connection =
  ( Distributed_db_message.t,
    Peer_metadata.t,
    Connection_metadata.t )
  P2p.connection

type t = {p2p : net; shutdown : unit -> unit Lwt.t}

(* Mirrors src/lib_shell/p2p_node.ml:28-34.  NOTE: Peer_metadata.score is
   currently the constant function `fun _ -> 1.0' (see
   src/lib_p2p_services/peer_metadata.ml:641). *)
let peer_metadata_cfg : Peer_metadata.t P2p_params.peer_meta_config =
  {
    peer_meta_encoding = Peer_metadata.encoding;
    peer_meta_initial = Peer_metadata.empty;
    score = Peer_metadata.score;
  }

(* We advertise [disable_mempool = false] so peers push us mempool operations
   via [Current_head] gossip and unsolicited [Operation] broadcasts.  This is
   the only way we see *preattestations*: they live exclusively in the
   mempool and are consumed during a round's resolution — they never reach
   [Operations_for_block].

   We filter on receive: non-consensus ops fail [Decoder.parse_consensus_op]
   and are dropped before persistence.  The Op_store LRU is bounded so the
   broader mempool traffic cannot grow memory unboundedly. *)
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

(* Conservative limits: this binary is a leecher.  Fewer connections means
   lower RAM and lower bandwidth, which is the whole point. *)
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

(* When a peer connects, send [Get_current_branch] + [Get_current_head] to
   bootstrap the conversation.  Octez P2P is pull-driven on handshake — if
   we never ask, peers may keep the TCP open without proactively pushing
   any [Block_header] or [Current_head] to us. *)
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

let log_connections p2p ~chain_id =
  let stream, _stopper = P2p.watcher p2p in
  Lwt.async (fun () ->
      Lwt_stream.iter
        (fun ev ->
          match ev with
          | P2p_connection.P2p_event.Incoming_connection point_id ->
              Format.printf
                "[p2p] incoming connection from %a@."
                P2p_point.Id.pp
                point_id
          | Connection_established (conn_id, peer_id) ->
              Format.printf
                "[p2p] connection established with %a (%a)@."
                P2p_peer.Id.pp
                peer_id
                P2p_connection.Id.pp
                conn_id ;
              kick_peer p2p ~chain_id peer_id
          | Disconnection peer_id ->
              Format.printf
                "[p2p] disconnected from %a@."
                P2p_peer.Id.pp
                peer_id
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
  log_connections p2p ~chain_id ;
  recv_loop ~handle p2p ;
  let shutdown () = P2p.shutdown p2p in
  return {p2p; shutdown}

let shutdown t = t.shutdown ()
