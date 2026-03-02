(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2025 Functori <contact@functori.com>              *)
(* SPDX-FileCopyrightText: 2025 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** EVM node configuration patching helpers.

    This module groups types and functions for patching the JSON config
    of an EVM node. It is extracted from {!Evm_node} so that the helpers
    can be shared without depending on the full EVM-node process wrapper. *)

type history_mode = Archive | Rolling of int | Full of int

type tez_contract = {address : string; path : string; initial_storage : string}

type l2_setup = {
  l2_chain_id : int;
  l2_chain_family : string;
  world_state_path : string option;
  eth_bootstrap_accounts : string list option;
  tez_bootstrap_accounts : Account.key list option;
  tez_bootstrap_contracts : tez_contract list option;
  sequencer_pool_address : string option;
  minimum_base_fee_per_gas : Wei.t option;
  da_fee_per_byte : Wei.t option;
  maximum_gas_per_transaction : int64 option;
}

type rpc_server = Resto | Dream

(** {2 JSON helpers} *)

(** [update_or_create_json ~origin key f json] is equivalent to
    [JSON.update key f json] but [json] can be [Null] in which case an
    object is created. *)
val update_or_create_json :
  origin:string -> string -> (JSON.t -> JSON.t) -> JSON.t -> JSON.t

val json_put : name:string -> Ezjsonm.value -> JSON.t -> JSON.t

val conditional_json_put :
  name:string -> bool -> Ezjsonm.value -> JSON.t -> JSON.t

val conditional_json_put_default :
  name:string ->
  bool ->
  Ezjsonm.value ->
  default:Ezjsonm.value ->
  JSON.t ->
  JSON.t

val optional_json_put :
  name:string -> 'a option -> ('a -> Ezjsonm.value) -> JSON.t -> JSON.t

val json_update_experimental_feature : (JSON.t -> JSON.t) -> JSON.t -> JSON.t

(** {2 Config patchers} *)

(** [patch_with_experimental_feature ... () json] patches a config
    to add experimental features. Each optional argument adds the
    corresponding experimental feature. *)
val patch_with_experimental_feature :
  ?drop_duplicate_when_injection:bool ->
  ?blueprints_publisher_order_enabled:bool ->
  ?next_wasm_runtime:bool ->
  ?rpc_server:rpc_server ->
  ?spawn_rpc:int ->
  ?periodic_snapshot_path:string ->
  ?l2_chains:l2_setup list ->
  ?preconfirmation_stream_enabled:bool ->
  unit ->
  JSON.t ->
  JSON.t

(** Edit websockets server configuration if websockets server is enabled. *)
val patch_websockets_if_enabled :
  ?max_message_length:int ->
  ?monitor_heartbeat:bool ->
  ?rate_limit:Ezjsonm.value ->
  JSON.t ->
  JSON.t

(** Edit garbage collector parameters in the configuration file. *)
val patch_gc : ?history_mode:history_mode -> JSON.t -> JSON.t

(** Patch the configuration to enable finalized view for observers. *)
val patch_finalized_view : JSON.t -> JSON.t

(** Patch the observer configuration to set [fail_on_divergence].
    Default is [true]. *)
val patch_fail_on_divergence : ?fail_on_divergence:bool -> JSON.t -> JSON.t

(** Default patch_config pipeline: applies
    [patch_with_experimental_feature ()] then
    [patch_fail_on_divergence]. *)
val default_patch : JSON.t -> JSON.t
