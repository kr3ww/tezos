(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Trilitech <contact@trili.tech>                         *)
(*                                                                           *)
(*****************************************************************************)

(** This is the module where the type of the CLI arguments configuration is
    created. An argument of this type will be passed to the main running
    function of the agnostic baker. *)

(* Baker arguments *)

val pidfile_arg :
  (string option, Tezos_client_base.Client_context.full) Tezos_clic.arg

val may_lock_pidfile :
  string option ->
  (unit -> 'a Error_monad.tzresult Lwt.t) ->
  'a Error_monad.tzresult Lwt.t

val node_version_check_bypass_arg :
  (bool, Tezos_client_base.Client_context.full) Tezos_clic.arg

val node_version_allowed_arg :
  (string option, Tezos_client_base.Client_context.full) Tezos_clic.arg

val minimal_fees_arg :
  (int64, Tezos_client_base.Client_context.full) Tezos_clic.arg

val minimal_nanotez_per_gas_unit_arg :
  (Q.t, Tezos_client_base.Client_context.full) Tezos_clic.arg

val minimal_nanotez_per_byte_arg :
  (Q.t, Tezos_client_base.Client_context.full) Tezos_clic.arg

val force_apply_from_round_arg :
  (int option, Tezos_client_base.Client_context.full) Tezos_clic.arg

val keep_alive_arg :
  (bool, Tezos_client_base.Client_context.full) Tezos_clic.arg

val liquidity_baking_toggle_vote_arg :
  (string option, Tezos_client_base.Client_context.full) Tezos_clic.arg

val adaptive_issuance_vote_arg :
  (string option, Tezos_client_base.Client_context.full) Tezos_clic.arg

val per_block_vote_file_arg :
  (string option, Tezos_client_base.Client_context.full) Tezos_clic.arg

val http_headers_env_variable : string

val http_headers : (string * string) list option

val operations_arg :
  (Uri.t option, Tezos_client_base.Client_context.full) Tezos_clic.arg

val dal_node_endpoint_arg :
  (Uri.t option, Tezos_client_base.Client_context.full) Tezos_clic.arg

val without_dal_arg :
  (bool, Tezos_client_base.Client_context.full) Tezos_clic.arg

val state_recorder_switch_arg :
  (bool, Tezos_client_base.Client_context.full) Tezos_clic.arg

val pre_emptive_forge_time_arg :
  (Q.t option, Tezos_client_base.Client_context.full) Tezos_clic.arg

val remote_calls_timeout_arg :
  (Q.t option, Tezos_client_base.Client_context.full) Tezos_clic.arg

val baker_args :
  ( string option
    * bool
    * string option
    * int64
    * Q.t
    * Q.t
    * int option
    * bool
    * string option
    * string option
    * string option
    * Uri.t option
    * Uri.t option
    * bool
    * bool
    * Q.t option
    * Q.t option,
    Tezos_client_base.Client_context.full )
  Tezos_clic.options

val directory_parameter :
  (string, Tezos_client_base.Client_context.full) Tezos_clic.parameter

val sources_param :
  ( Tezos_crypto.Signature.Public_key_hash.t list ->
    Tezos_client_base.Client_context.full ->
    unit Error_monad.tzresult Lwt.t,
    Tezos_client_base.Client_context.full )
  Tezos_clic.params

type t = {
  pidfile : string option;
  node_version_check_bypass : bool;
  node_version_allowed : string option;
  minimal_fees : int64;
  minimal_nanotez_per_gas_unit : Q.t;
  minimal_nanotez_per_byte : Q.t;
  force_apply_from_round : int option;
  keep_alive : bool;
  liquidity_baking_vote : string option;
  adaptive_issuance_vote : string option;
  per_block_vote_file : string option;
  extra_operations : Uri.t option;
  dal_node_endpoint : Uri.t option;
  without_dal : bool;
  state_recorder : bool;
  pre_emptive_forge_time : Q.t option;
  remote_calls_timeout : Q.t option;
}

(** Create the configuration from the given arguments. *)
val create_config :
  string option
  * bool
  * string option
  * int64
  * Q.t
  * Q.t
  * int option
  * bool
  * string option
  * string option
  * string option
  * Uri.t option
  * Uri.t option
  * bool
  * bool
  * Q.t option
  * Q.t option ->
  t
