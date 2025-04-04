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
  sources : Signature.public_key_hash list;
}

module Cli = struct
  let configuration_from_args
      ( pidfile,
        node_version_check_bypass,
        node_version_allowed,
        minimal_fees,
        minimal_nanotez_per_gas_unit,
        minimal_nanotez_per_byte,
        force_apply_from_round,
        keep_alive,
        liquidity_baking_vote,
        adaptive_issuance_vote,
        per_block_vote_file,
        extra_operations,
        dal_node_endpoint,
        without_dal,
        state_recorder,
        pre_emptive_forge_time,
        remote_calls_timeout ) baking_mode sources =
    {
      pidfile;
      node_version_check_bypass;
      node_version_allowed;
      minimal_fees;
      minimal_nanotez_per_gas_unit;
      minimal_nanotez_per_byte;
      force_apply_from_round;
      keep_alive;
      liquidity_baking_vote;
      adaptive_issuance_vote;
      per_block_vote_file;
      extra_operations;
      dal_node_endpoint;
      without_dal;
      state_recorder;
      pre_emptive_forge_time;
      remote_calls_timeout;
      baking_mode;
      sources;
    }
end
