(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** P2P transport-layer configuration of the ZODA DAL node, the ZODA sibling of
    the KZG node's [Transport_layer_parameters]. Builds the {!P2p.config} from
    the node {!Configuration.t} and exposes the default {!P2p_limits.t}. *)

let init_identity_file (config : Configuration.t) =
  let open Lwt_result_syntax in
  let check_data_dir ~data_dir =
    let*! exists = Lwt_unix.file_exists data_dir in
    if not exists then
      let*! () = Lwt_utils_unix.create_dir data_dir in
      return_unit
    else
      let*! {Lwt_unix.st_kind; _} = Lwt_unix.stat data_dir in
      match st_kind with
      | Unix.S_DIR -> return_unit
      | _ -> failwith "%s is not a directory" data_dir
  in
  Identity_file.init
    ~check_data_dir
    ~identity_file:(Configuration.identity_file config)
    ~expected_pow:config.expected_pow

let p2p_config (config : Configuration.t) =
  let open Lwt_result_syntax in
  let open Gossipsub.Transport_layer.Default_parameters in
  let* identity = init_identity_file config in
  let p2p_addr, p2p_port = config.listen_addr in
  let reconnection_config =
    let open P2p_reconnection_config in
    Point_reconnection_config.
      {factor; initial_delay; disconnection_delay; increase_cap}
  in
  let proof_of_work_target' = Crypto_box.make_pow_target config.expected_pow in
  let config =
    let open P2p_config in
    {
      P2p.listening_port = Some p2p_port;
      listening_addr = Some p2p_addr;
      discovery_port;
      discovery_addr;
      advertised_port = Some p2p_port;
      trusted_points;
      peers_file = Configuration.peers_file config;
      private_mode;
      identity;
      proof_of_work_target = proof_of_work_target';
      trust_discovered_peers;
      reconnection_config;
      disable_peer_discovery;
    }
  in
  return config

let p2p_limits =
  let open Gossipsub.Transport_layer.Default_parameters.P2p_limits in
  {
    P2p_limits.connection_timeout;
    authentication_timeout;
    greylist_timeout;
    maintenance_idle_time;
    min_connections;
    expected_connections;
    max_connections;
    backlog;
    max_incoming_connections;
    max_download_speed;
    max_upload_speed;
    read_buffer_size;
    read_queue_size;
    write_queue_size;
    incoming_app_message_queue_size;
    incoming_message_queue_size;
    outgoing_message_queue_size;
    max_known_points;
    max_known_peer_ids;
    peer_greylist_size;
    ip_greylist_size_in_kilobytes;
    ip_greylist_cleanup_delay;
    swap_linger;
    binary_chunks_size;
  }
