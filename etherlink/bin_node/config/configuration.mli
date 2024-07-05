(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2023 Nomadic Labs, <contact@nomadic-labs.com>               *)
(* Copyright (c) 2024 Functori <contact@functori.com>                        *)
(*                                                                           *)
(*****************************************************************************)

(* This is meant for type {!t} mainly. *)
include module type of Configuration_v0

(** [save ~force ~data_dir config] saves the configuration if it does not
    exist (or if [force] is set). The saved configuration is always the
    latest version in scope. *)
val save : force:bool -> data_dir:string -> t -> proxy tzresult Lwt.t

val create_or_read_config :
  data_dir:string ->
  ?rpc_addr:string ->
  ?rpc_port:int ->
  ?cors_origins:string trace ->
  ?cors_headers:string trace ->
  ?tx_pool_timeout_limit:int64 ->
  ?tx_pool_addr_limit:int64 ->
  ?tx_pool_tx_per_addr_limit:int64 ->
  keep_alive:bool ->
  ?rollup_node_endpoint:Uri.t ->
  verbose:bool ->
  ?preimages:string ->
  ?preimages_endpoint:Uri.t ->
  ?time_between_blocks:time_between_blocks ->
  ?max_number_of_chunks:int ->
  ?private_rpc_port:int ->
  ?sequencer_key:Client_keys.sk_uri ->
  ?evm_node_endpoint:Uri.t ->
  ?threshold_encryption_bundler_endpoint:Uri.t ->
  ?max_blueprints_lag:int ->
  ?max_blueprints_ahead:int ->
  ?max_blueprints_catchup:int ->
  ?catchup_cooldown:int ->
  ?log_filter_max_nb_blocks:int ->
  ?log_filter_max_nb_logs:int ->
  ?log_filter_chunk_size:int ->
  ?sequencer_sidecar_endpoint:Uri.t ->
  ?restricted_rpcs:string ->
  proxy ->
  (t, tztrace) result Lwt.t
