(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Trilitech <contact@trili.tech>                         *)
(*                                                                           *)
(*****************************************************************************)

let run_baker ~configuration ~cctxt =
  let open Lwt_result_syntax in
  let open Baker_args_parser in
  let open Configuration in
  let* sources = parse_sources configuration.sources in
  let cctxt = new Protocol_client_context.wrap_full cctxt in
  Baking_commands.run_baker
    ~pidfile:configuration.pidfile
    ~node_version_check_bypass:configuration.node_version_check_bypass
    ~node_version_allowed:configuration.node_version_allowed
    ~minimal_fees:(parse_minimal_fees configuration.minimal_fees)
    ~minimal_nanotez_per_gas_unit:configuration.minimal_nanotez_per_gas_unit
    ~minimal_nanotez_per_byte:configuration.minimal_nanotez_per_byte
    ~force_apply_from_round:configuration.force_apply_from_round
    ~keep_alive:configuration.keep_alive
    ~liquidity_baking_vote:
      (parse_per_block_vote configuration.liquidity_baking_vote)
    ~adaptive_issuance_vote:
      (parse_per_block_vote configuration.adaptive_issuance_vote)
    ~per_block_vote_file:configuration.per_block_vote_file
    ~extra_operations:(parse_operations configuration.extra_operations)
    ~dal_node_endpoint:configuration.dal_node_endpoint
    ~without_dal:configuration.without_dal
    ~state_recorder:(parse_state_recorder configuration.state_recorder)
    ~pre_emptive_forge_time:configuration.pre_emptive_forge_time
    ~remote_calls_timeout:configuration.remote_calls_timeout
    ~baking_mode:(parse_baking_mode configuration.baking_mode)
    ~sources
    cctxt

let run_vdf_daemon ~cctxt ~keep_alive =
  let cctxt = new Protocol_client_context.wrap_full cctxt in
  Client_daemon.VDF.run cctxt ~chain:cctxt#chain ~keep_alive
