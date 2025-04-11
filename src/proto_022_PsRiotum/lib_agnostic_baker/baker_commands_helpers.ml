(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Trilitech <contact@trili.tech>                         *)
(*                                                                           *)
(*****************************************************************************)

let run_baker ~configuration ~baking_mode ~sources ~cctxt =
  let open Lwt_result_syntax in
  let ( pidfile,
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
        remote_calls_timeout ) =
    Baker_args_parser.parse_configuration configuration
  in
  let baking_mode = Baker_args_parser.parse_baking_mode baking_mode in
  let* sources = Baker_args_parser.parse_sources sources in
  let cctxt = new Protocol_client_context.wrap_full cctxt in
  Baking_commands.run_baker
    ~pidfile
    ~node_version_check_bypass
    ~node_version_allowed
    ~minimal_fees
    ~minimal_nanotez_per_gas_unit
    ~minimal_nanotez_per_byte
    ~force_apply_from_round
    ~keep_alive
    ~liquidity_baking_vote
    ~adaptive_issuance_vote
    ~per_block_vote_file
    ~extra_operations
    ~dal_node_endpoint
    ~without_dal
    ~state_recorder
    ~pre_emptive_forge_time
    ~remote_calls_timeout
    ~baking_mode
    ~sources
    cctxt

let run_vdf_daemon ~cctxt ~keep_alive =
  let cctxt = new Protocol_client_context.wrap_full cctxt in
  Client_daemon.VDF.run cctxt ~chain:cctxt#chain ~keep_alive
