(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2024 Nomadic Labs, <contact@nomadic-labs.com>               *)
(*                                                                           *)
(*****************************************************************************)

open Client_context
open Client_proto_args

type command = full Tezos_clic.command

type network = [`Mainnet | `Testnet]

exception Version_not_found

let versions = Protocol_hash.Table.create 7

let get_versions () = Protocol_hash.Table.to_seq versions

let register name commands =
  let () = Format.printf "%s@." __LOC__ in
  let previous =
    Option.value ~default:(fun _network_opt -> [])
    @@ Protocol_hash.Table.find versions name
  in
  Protocol_hash.Table.replace versions name (fun network_opt ->
      commands network_opt @ previous network_opt)

let commands_for_version version =
  WithExceptions.Option.to_exn ~none:Version_not_found
  @@ Protocol_hash.Table.find versions version

let pidfile_arg =
  let open Lwt_result_syntax in
  Tezos_clic.arg
    ~doc:"write process id in file"
    ~short:'P'
    ~long:"pidfile"
    ~placeholder:"filename"
    (Tezos_clic.parameter (fun _ s -> return s))

let node_version_check_bypass_arg =
  Tezos_clic.switch
    ~long:"node-version-check-bypass"
    ~doc:
      "If node-version-check-bypass flag is set, the baker will not check its \
       compatibility with the version of the node to which it is connected."
    ()

let node_version_allowed_arg =
  Tezos_clic.arg
    ~long:"node-version-allowed"
    ~placeholder:"<product>-[v]<major>.<minor>[.0]<info>[:<commit>]"
    ~doc:
      "When specified the baker will accept to run with a node of this \
       version. The specified version is composed of the product, for example \
       'octez'; the major and the minor versions that are positive integers; \
       the info, for example '-rc', '-beta1+dev' or realese if none is \
       provided; optionally the commit that is the hash of the last git commit \
       or a prefix of at least 8 characters long."
    string_parameter

let baker_args =
  Tezos_clic.args16
    pidfile_arg
    node_version_check_bypass_arg
    node_version_allowed_arg
    minimal_fees_arg
    minimal_nanotez_per_gas_unit_arg
    minimal_nanotez_per_byte_arg
    force_apply_switch_arg
    keep_alive_arg
    liquidity_baking_toggle_vote_arg
    adaptive_issuance_vote_arg
    per_block_vote_file_arg
    operations_arg
    endpoint_arg
    dal_node_timeout_percentage_arg
    state_recorder_switch_arg
    pre_emptive_forge_time_arg

let baker_commands () : 'a Tezos_clic.command list =
  let () = Format.printf "%s@." __LOC__ in
  let open Tezos_clic in
  let group =
    {
      Tezos_clic.name = "delegate.baker";
      title = "Commands related to the baker daemon.";
    }
  in
  [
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
      (fun args local_data_dir_path sources cctxt ->
        let baking_mode = Local {local_data_dir_path} in
        run_baker args baking_mode sources cctxt);
    command
      ~group
      ~desc:"Launch the baker daemon using RPCs only."
      baker_args
      (prefixes ["run"; "remotely"] @@ sources_param)
      (fun args sources cctxt ->
        let baking_mode = Remote in
        run_baker args baking_mode sources cctxt);
    command
      ~group
      ~desc:"Launch the VDF daemon"
      (args2 pidfile_arg keep_alive_arg)
      (prefixes ["run"; "vdf"] @@ stop)
      (fun (pidfile, keep_alive) cctxt ->
        may_lock_pidfile pidfile @@ fun () ->
        Client_daemon.VDF.run cctxt ~chain:cctxt#chain ~keep_alive);
  ]
