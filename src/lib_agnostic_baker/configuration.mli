(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Trilitech <contact@trili.tech>                         *)
(*                                                                           *)
(*****************************************************************************)

type baking_mode = Local of {local_data_dir_path : string} | Remote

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
  baking_mode : baking_mode;
  sources : Signature.public_key_hash trace;
}

module Cli : sig
  val configuration_from_args :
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
    baking_mode ->
    Signature.public_key_hash trace ->
    t
end
