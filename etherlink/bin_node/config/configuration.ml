(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2023 Nomadic Labs, <contact@nomadic-labs.com>               *)
(* Copyright (c) 2024 Functori <contact@functori.com>                        *)
(*                                                                           *)
(*****************************************************************************)

include Configuration_v1

type versioned = V0 of Configuration_v0.t | Latest of t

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
              return (V0 config)
          | `Float 1. ->
              let config =
                Data_encoding.Json.destruct
                  (Configuration_v1.encoding data_dir)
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
let migrate = function
  | V0 config ->
      let Configuration_v0.
            {
              rpc_addr;
              rpc_port;
              cors_origins;
              cors_headers;
              log_filter = {max_nb_blocks; max_nb_logs; chunk_size};
              sequencer;
              threshold_encryption_sequencer;
              observer;
              proxy = _;
              max_active_connections;
              tx_pool_timeout_limit;
              tx_pool_addr_limit;
              tx_pool_tx_per_addr_limit;
              keep_alive;
              rollup_node_endpoint;
              verbose;
              experimental_features =
                {
                  sqlite_journal_mode;
                  drop_duplicate_on_injection;
                  enable_send_raw_transaction;
                };
              fee_history = {max_count; max_past};
              restricted_rpcs;
            } =
        config
      in
      let migrate_time_between_blocks :
          Configuration_v0.time_between_blocks ->
          Configuration_v1.time_between_blocks = function
        | Nothing -> Nothing
        | Time_between_blocks f -> Time_between_blocks f
      in

      let migrate_sqlite_journal_mode :
          Configuration_v0.sqlite_journal_mode ->
          Configuration_v1.sqlite_journal_mode = function
        | Delete -> Delete
        | Wal -> Wal
      in

      let restricted_rpcs =
        Option.map
          (fun Configuration_v0.{raw; regex} -> {raw; regex})
          restricted_rpcs
      in

      let sequencer : Configuration_v1.sequencer option =
        Option.map
          (fun Configuration_v0.
                 {
                   preimages;
                   preimages_endpoint;
                   time_between_blocks;
                   max_number_of_chunks;
                   private_rpc_port;
                   sequencer;
                   blueprints_publisher_config =
                     {
                       max_blueprints_lag;
                       max_blueprints_ahead;
                       max_blueprints_catchup;
                       catchup_cooldown;
                     };
                 } ->
            {
              preimages;
              preimages_endpoint;
              time_between_blocks =
                migrate_time_between_blocks time_between_blocks;
              max_number_of_chunks;
              private_rpc_port;
              sequencer;
              blueprints_publisher_config =
                {
                  max_blueprints_lag;
                  max_blueprints_ahead;
                  max_blueprints_catchup;
                  catchup_cooldown;
                };
              rollup_node_endpoint;
            })
          sequencer
      in

      let threshold_encryption_sequencer :
          Configuration_v1.threshold_encryption_sequencer option =
        Option.map
          (function
            | Configuration_v0.Threshold_encryption_sequencer
                {
                  preimages;
                  preimages_endpoint;
                  time_between_blocks;
                  max_number_of_chunks;
                  private_rpc_port;
                  sequencer;
                  blueprints_publisher_config =
                    {
                      max_blueprints_lag;
                      max_blueprints_ahead;
                      max_blueprints_catchup;
                      catchup_cooldown;
                    };
                  sidecar_endpoint;
                } ->
                Configuration_v1.Threshold_encryption_sequencer
                  {
                    preimages;
                    preimages_endpoint;
                    time_between_blocks =
                      migrate_time_between_blocks time_between_blocks;
                    max_number_of_chunks;
                    private_rpc_port;
                    sequencer;
                    blueprints_publisher_config =
                      {
                        max_blueprints_lag;
                        max_blueprints_ahead;
                        max_blueprints_catchup;
                        catchup_cooldown;
                      };
                    sidecar_endpoint;
                    rollup_node_endpoint;
                  })
          threshold_encryption_sequencer
      in

      let observer : Configuration_v1.observer option =
        Option.map
          (fun Configuration_v0.
                 {
                   evm_node_endpoint;
                   threshold_encryption_bundler_endpoint;
                   preimages;
                   preimages_endpoint;
                   time_between_blocks;
                 } ->
            {
              evm_node_endpoint;
              threshold_encryption_bundler_endpoint;
              preimages;
              preimages_endpoint;
              time_between_blocks =
                Option.map migrate_time_between_blocks time_between_blocks;
              rollup_node_endpoint = Some rollup_node_endpoint;
            })
          observer
      in

      let proxy : Configuration_v1.proxy option = Some {rollup_node_endpoint} in

      {
        rpc_addr;
        rpc_port;
        cors_origins;
        cors_headers;
        log_filter = {max_nb_blocks; max_nb_logs; chunk_size};
        sequencer;
        threshold_encryption_sequencer;
        observer;
        proxy;
        max_active_connections;
        tx_pool_timeout_limit;
        tx_pool_addr_limit;
        tx_pool_tx_per_addr_limit;
        keep_alive;
        verbose;
        experimental_features =
          {
            sqlite_journal_mode = migrate_sqlite_journal_mode sqlite_journal_mode;
            drop_duplicate_on_injection;
            enable_send_raw_transaction;
          };
        fee_history = {max_count; max_past};
        restricted_rpcs;
      }
  | Latest t -> t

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
    migrate versioned_configuration
  else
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
        ?rollup_node_endpoint
        ~verbose
        ?log_filter_max_nb_blocks
        ?log_filter_max_nb_logs
        ?log_filter_chunk_size
        ?sequencer_sidecar_endpoint
        ?restricted_rpcs
        ()
    in
    return config
