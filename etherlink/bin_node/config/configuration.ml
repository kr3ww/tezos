(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2023 Nomadic Labs, <contact@nomadic-labs.com>               *)
(* Copyright (c) 2024 Functori <contact@functori.com>                        *)
(*                                                                           *)
(*****************************************************************************)

include Configuration_v0

type versioned = Latest of t

let config_filename ~data_dir = Filename.concat data_dir "config.json"

let save ~force ~data_dir config =
  let open Lwt_result_syntax in
  let json = Data_encoding.Json.construct (encoding data_dir) config in
  let config_file = config_filename ~data_dir in
  let*! exists = Lwt_unix.file_exists config_file in
  if exists && not force then
    failwith
      "Configuration file %S already exists. Use --force to overwrite."
      config_file
  else
    let*! () = Lwt_utils_unix.create_dir data_dir in
    Lwt_utils_unix.Json.write_file config_file json

(** [load ~data_dir] loads the {!versioned} configuration, based on what is
    present in the [data_dir]. *)
let load ~data_dir =
  let open Lwt_result_syntax in
  let* json = Lwt_utils_unix.Json.read_file (config_filename ~data_dir) in
  match json with
  | `O fields -> (
      match List.assoc_opt ~equal:( = ) "version" fields with
      | Some version -> (
          match version with
          | `Float 0. ->
              let config =
                Data_encoding.Json.destruct
                  (Configuration_v0.encoding data_dir)
                  json
              in
              return (Latest config)
          | _ -> failwith "Invalid version field")
      | None ->
          (* If the version is not present, we consider this as the first version
             to exist. *)
          let config = Data_encoding.Json.destruct (encoding data_dir) json in
          return (Latest config))
  | _ ->
      (* The JSON is unexpected, we just try to decode it with latest version *)
      let config = Data_encoding.Json.destruct (encoding data_dir) json in
      return (Latest config)

(** [migrate configuration] migrates the versioned configuration to {!t}. *)
let migrate = function Latest t -> t

let create_or_read_config ~data_dir ?rpc_addr ?rpc_port ?cors_origins
    ?cors_headers ?tx_pool_timeout_limit ?tx_pool_addr_limit
    ?tx_pool_tx_per_addr_limit ~keep_alive ?rollup_node_endpoint ~verbose
    ?preimages ?preimages_endpoint ?time_between_blocks ?max_number_of_chunks
    ?private_rpc_port ?sequencer_key ?evm_node_endpoint
    ?threshold_encryption_bundler_endpoint ?max_blueprints_lag
    ?max_blueprints_ahead ?max_blueprints_catchup ?catchup_cooldown
    ?log_filter_max_nb_blocks ?log_filter_max_nb_logs ?log_filter_chunk_size
    ?sequencer_sidecar_endpoint ?restricted_rpcs () =
  let open Lwt_result_syntax in
  let open Filename.Infix in
  (* Check if the data directory of the evm node is not the one of Octez
     node *)
  let* () =
    let*! identity_file_in_data_dir_exists =
      Lwt_unix.file_exists (data_dir // "identity.json")
    in
    if identity_file_in_data_dir_exists then
      failwith
        "Invalid data directory. This is a data directory for an Octez node, \
         please choose a different directory for the EVM node data."
    else return_unit
  in
  let config_file = config_filename ~data_dir in
  let*! exists_config = Lwt_unix.file_exists config_file in
  if exists_config then
    let+ versioned_configuration = load ~data_dir in
    let configuration = migrate versioned_configuration in
    Cli.patch_configuration_from_args
      ~data_dir
      ?rpc_addr
      ?rpc_port
      ?cors_origins
      ?cors_headers
      ~keep_alive
      ?sequencer_key
      ?evm_node_endpoint
      ?threshold_encryption_bundler_endpoint
      ?preimages
      ?preimages_endpoint
      ?time_between_blocks
      ?max_number_of_chunks
      ?private_rpc_port
      ?max_blueprints_lag
      ?max_blueprints_ahead
      ?max_blueprints_catchup
      ?catchup_cooldown
      ?tx_pool_timeout_limit
      ?tx_pool_addr_limit
      ?tx_pool_tx_per_addr_limit
      ?rollup_node_endpoint
      ~verbose
      ?log_filter_max_nb_blocks
      ?log_filter_max_nb_logs
      ?log_filter_chunk_size
      ?sequencer_sidecar_endpoint
      ?restricted_rpcs
      configuration
  else
    let*? rollup_node_endpoint =
      Option.to_result
        ~none:(error_missing_config ~name:"rollup_node_endpoint")
        rollup_node_endpoint
    in
    let config =
      (* If the configuration does not exist, we take the latest configuration
         version in scope. *)
      Cli.create
        ~data_dir
        ?rpc_addr
        ?rpc_port
        ?cors_origins
        ?cors_headers
        ~keep_alive
        ?sequencer_key
        ?evm_node_endpoint
        ?threshold_encryption_bundler_endpoint
        ?preimages
        ?preimages_endpoint
        ?time_between_blocks
        ?max_number_of_chunks
        ?private_rpc_port
        ?max_blueprints_lag
        ?max_blueprints_ahead
        ?max_blueprints_catchup
        ?catchup_cooldown
        ?tx_pool_timeout_limit
        ?tx_pool_addr_limit
        ?tx_pool_tx_per_addr_limit
        ~rollup_node_endpoint
        ~verbose
        ?log_filter_max_nb_blocks
        ?log_filter_max_nb_logs
        ?log_filter_chunk_size
        ?sequencer_sidecar_endpoint
        ?restricted_rpcs
        ()
    in
    return config
