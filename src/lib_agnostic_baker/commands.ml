(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Trilitech <contact@trili.tech>                         *)
(*                                                                           *)
(*****************************************************************************)

let group =
  {
    Tezos_clic.name = "delegate.baker";
    title = "Commands related to the agnostic baker daemon";
  }

let baker_args =
  let open Cli in
  Tezos_clic.args17
    pidfile_arg
    node_version_check_bypass_arg
    node_version_allowed_arg
    minimal_fees_arg
    minimal_nanotez_per_gas_unit_arg
    minimal_nanotez_per_byte_arg
    force_apply_from_round_arg
    keep_alive_arg
    liquidity_baking_toggle_vote_arg
    adaptive_issuance_vote_arg
    per_block_vote_file_arg
    operations_arg
    dal_node_endpoint_arg
    without_dal_arg
    state_recorder_switch_arg
    pre_emptive_forge_time_arg
    remote_calls_timeout_arg

let config_init_command =
  let open Lwt_result_syntax in
  let open Cli in
  let open Tezos_clic in
  command
    ~group
    ~desc:"Configure the agnostic baker."
    (merge_options
       (args4
          force_switch
          baking_config_file_arg
          local_baking_mode_arg
          remote_baking_mode_arg)
       baker_args)
    (prefixes ["config"; "init"; "for"; "keys"] @@ sources_param)
    (fun ( (force, baking_config_file, local_baking_mode, remote_baking_mode),
           args )
         sources
         cctxt ->
      let* baking_mode =
        Configuration.resolve_baking_mode ~local_baking_mode ~remote_baking_mode
      in
      let config =
        Configuration.Cli.configuration_from_args args baking_mode sources
      in
      let baking_config_file =
        Configuration.config_filename
          ~data_dir:(Run_args.get_base_dir @@ Array.to_list Sys.argv)
          baking_config_file
      in
      let* () = Configuration.save ~force ~baking_config_file config in
      let*! () =
        cctxt#message
          "Agnostic baker configuration written in %s"
          baking_config_file
      in
      return_unit)

let run_with_local_node (module Plugin : Protocol_plugin_sig.S) args
    local_data_dir_path sources cctxt =
  let baking_mode = Configuration.Local {local_data_dir_path} in
  let configuration =
    Configuration.Cli.configuration_from_args args baking_mode sources
  in
  Plugin.Baker_commands_helpers.run_baker ~configuration ~cctxt

let run_with_local_node_command ?plugin () =
  let open Cli in
  let open Tezos_clic in
  command
    ~group
    ~desc:"Launch the baker daemon."
    baker_args
    (prefixes ["run"; "with"; "local"; "node"]
    @@ param
         ~name:"node_data_path"
         ~desc:"Path to the node data directory (e.g. $HOME/.tezos-node)"
         directory_parameter
    @@ sources_param)
    (match plugin with
    | Some plugin -> run_with_local_node plugin
    | None -> fun _ _ _ _ -> Lwt_result_syntax.return_unit)

let run_remotely (module Plugin : Protocol_plugin_sig.S) args sources cctxt =
  let baking_mode = Configuration.Remote in
  let configuration =
    Configuration.Cli.configuration_from_args args baking_mode sources
  in
  Plugin.Baker_commands_helpers.run_baker ~configuration ~cctxt

let run_remotely_command ?plugin () =
  let open Cli in
  let open Tezos_clic in
  command
    ~group
    ~desc:"Launch the baker daemon using RPCs only."
    baker_args
    (prefixes ["run"; "remotely"] @@ sources_param)
    (match plugin with
    | Some plugin -> run_remotely plugin
    | None -> fun _ _ _ -> Lwt_result_syntax.return_unit)

let run_vdf (module Plugin : Protocol_plugin_sig.S) (pidfile, keep_alive) cctxt
    =
  Cli.may_lock_pidfile pidfile @@ fun () ->
  Plugin.Baker_commands_helpers.run_vdf_daemon ~cctxt ~keep_alive

let run_vdf_command ?plugin () =
  let open Cli in
  let open Tezos_clic in
  command
    ~group
    ~desc:"Launch the VDF daemon"
    (args2 pidfile_arg keep_alive_arg)
    (prefixes ["run"; "vdf"] @@ stop)
    (match plugin with
    | Some plugin -> run_vdf plugin
    | None -> fun _ _ -> Lwt_result_syntax.return_unit)

let baker_commands ?plugin () =
  [
    config_init_command;
    run_with_local_node_command ?plugin ();
    run_remotely_command ?plugin ();
    run_vdf_command ?plugin ();
  ]
