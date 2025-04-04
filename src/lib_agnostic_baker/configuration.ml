(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Trilitech <contact@trili.tech>                         *)
(*                                                                           *)
(*****************************************************************************)

type baking_mode = Local of {local_data_dir_path : string} | Remote

type error += Too_many_baking_nodes

type error += Missing_baking_mode

let () =
  register_error_kind
    ~id:"agnostic_baker.too_many_baking_modes"
    ~title:"Cannot decide which baking mode to use"
    ~description:
      "More than one baking mode has been chosen. Please choose exactly one."
    ~pp:(fun ppf () ->
      Format.pp_print_string
        ppf
        "More than one baking mode has been chosen. Please choose exactly one.")
    `Permanent
    Data_encoding.empty
    (function Too_many_baking_nodes -> Some () | _ -> None)
    (fun () -> Too_many_baking_nodes) ;
  register_error_kind
    ~id:"agnostic_baker.missing_baking_mode"
    ~title:"No baking mode has been chosen."
    ~description:
      "No baking mode has been chosen. Please check documentation to choose \
       one."
    ~pp:(fun ppf () ->
      Format.pp_print_string
        ppf
        "No baking mode has been chosen. Please check documentation to choose \
         one.")
    `Permanent
    Data_encoding.empty
    (function Missing_baking_mode -> Some () | _ -> None)
    (fun () -> Missing_baking_mode)

let resolve_baking_mode ~local_baking_mode ~remote_baking_mode =
  let open Lwt_result_syntax in
  match (local_baking_mode, remote_baking_mode) with
  | Some _, true -> tzfail Too_many_baking_nodes
  | Some local_data_dir_path, false -> return @@ Local {local_data_dir_path}
  | None, true -> return Remote
  | None, false -> tzfail Missing_baking_mode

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

let q_encoding = conv (fun q -> Q.to_string q) (fun s -> Q.of_string s) string

let baking_mode_encoding : baking_mode Data_encoding.t =
  let open Data_encoding in
  let remote_case =
    case
      ~title:"remote"
      ~description:"Baker runs in remote baking mode."
      (Tag 0)
      (constant "remote")
      (function Remote -> Some () | _ -> None)
      (fun () -> Remote)
  in
  let local_case =
    case
      ~title:"local"
      ~description:"Baker runs in local baking mode."
      (Tag 1)
      (obj1 (req "local" (obj1 (req "node-dir" string))))
      (function
        | Local {local_data_dir_path} -> Some local_data_dir_path | _ -> None)
      (fun local_data_dir_path -> Local {local_data_dir_path})
  in
  union [local_case; remote_case]

let[@warning "-32"] encoding : t Data_encoding.t =
  let open Data_encoding in
  conv
    (fun {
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
         } ->
      ( ( pidfile,
          node_version_check_bypass,
          node_version_allowed,
          minimal_fees,
          minimal_nanotez_per_gas_unit,
          minimal_nanotez_per_byte,
          force_apply_from_round,
          keep_alive,
          liquidity_baking_vote,
          adaptive_issuance_vote ),
        ( per_block_vote_file,
          extra_operations,
          dal_node_endpoint,
          without_dal,
          state_recorder,
          pre_emptive_forge_time,
          remote_calls_timeout,
          baking_mode,
          sources ) ))
    (fun ( ( pidfile,
             node_version_check_bypass,
             node_version_allowed,
             minimal_fees,
             minimal_nanotez_per_gas_unit,
             minimal_nanotez_per_byte,
             force_apply_from_round,
             keep_alive,
             liquidity_baking_vote,
             adaptive_issuance_vote ),
           ( per_block_vote_file,
             extra_operations,
             dal_node_endpoint,
             without_dal,
             state_recorder,
             pre_emptive_forge_time,
             remote_calls_timeout,
             baking_mode,
             sources ) ) ->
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
      })
    (merge_objs
       (obj10
          (opt "pidfile" string)
          (req "node_version_check_bypass" bool)
          (opt "node_version_allowed" string)
          (req "minimal_fees" int64)
          (req "minimal_nanotez_per_gas_unit" q_encoding)
          (req "minimal_nanotez_per_byte" q_encoding)
          (opt "force_apply_from_round" int31)
          (req "keep_alive" bool)
          (opt "liquidity_baking_vote" string)
          (opt "adaptive_issuance_vote" string))
       (obj9
          (opt "per_block_vote_file" string)
          (opt "extra_operations" Tezos_rpc.Encoding.uri_encoding)
          (opt "dal_node_endpoint" Tezos_rpc.Encoding.uri_encoding)
          (req "without_dal" bool)
          (req "state_recorder" bool)
          (opt "pre_emptive_forge_time" q_encoding)
          (opt "remote_calls_timeout" q_encoding)
          (req "baking_mode" baking_mode_encoding)
          (req "sources" (list Signature.Public_key_hash.encoding))))

let config_filename ~data_dir = function
  | Some path -> path
  | None -> Filename.concat data_dir "baker.json"

let save ~force ~baking_config_file config =
  let open Lwt_result_syntax in
  let json = Data_encoding.Json.construct encoding config in
  let*! exists = Lwt_unix.file_exists baking_config_file in
  if exists && not force then
    failwith
      "Configuration file %S already exists. Use --force to overwrite."
      baking_config_file
  else
    let*! () =
      Tezos_stdlib_unix.Lwt_utils_unix.create_dir
        (Filename.dirname baking_config_file)
    in
    Tezos_stdlib_unix.Lwt_utils_unix.Json.write_file baking_config_file json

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
