(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2024 Nomadic Labs, <contact@nomadic-labs.com>               *)
(* Copyright (c) 2025 TriliTech <contact@trili.tech>                         *)
(*                                                                           *)
(*****************************************************************************)

include Internal_event.Simple

let section = ["agnostic-baker"]

let alternative_color = Internal_event.Green

(* Notice *)
let starting_baker =
  declare_2
    ~section
    ~alternative_color
    ~level:Notice
    ~name:"starting_baker"
    ~msg:"starting baker for protocol {proto} with arguments: {args}"
    ("proto", Protocol_hash.encoding)
    ("args", string)
    ~pp1:Protocol_hash.pp_short
    ~pp2:Format.pp_print_string

let baker_running =
  declare_1
    ~section
    ~alternative_color
    ~level:Notice
    ~name:"baker_running"
    ~msg:"baker for protocol {proto} is now running"
    ("proto", Protocol_hash.encoding)
    ~pp1:Protocol_hash.pp_short

let stopping_baker =
  declare_1
    ~section
    ~level:Notice
    ~name:"stopping_baker"
    ~msg:"stopping baker for protocol {proto}"
    ("proto", Protocol_hash.encoding)
    ~pp1:Protocol_hash.pp_short

let starting_daemon =
  declare_0
    ~section
    ~alternative_color
    ~level:Notice
    ~name:"starting_daemon"
    ~msg:"experimental agnostic baker started"
    ()

let stopping_daemon =
  declare_0
    ~section
    ~level:Notice
    ~name:"stopping_daemon"
    ~msg:"stopping agnostic daemon"
    ()

let protocol_encountered =
  declare_2
    ~section
    ~level:Notice
    ~name:"protocol_encountered"
    ~msg:"the {status} protocol {proto_hash} was encountered"
    ("status", Parameters.status_encoding)
    ~pp1:Parameters.pp_status
    ("proto_hash", Protocol_hash.encoding)
    ~pp2:Protocol_hash.pp_short

let waiting_for_active_protocol =
  declare_0
    ~section
    ~alternative_color
    ~level:Notice
    ~name:"waiting_for_active_protocol"
    ~msg:"waiting for active protocol"
    ()

let period_status =
  declare_2
    ~section
    ~alternative_color
    ~level:Notice
    ~name:"period_status"
    ~msg:"new block on {period} period (remaining period duration {remaining})"
    ("period", string)
    ("remaining", int31)

let auto_patch_cli_activated =
  declare_1
    ~section
    ~alternative_color
    ~level:Notice
    ~name:"auto_patch_cli_activated"
    ~msg:
      "The automatic CLI patching for the agnostic baker has been activated. \
       This implies that the command line arguments will be checked against \
       the rules of the binary corresponding to the following protocol: \
       {proto_hash}"
    ("proto_hash", Protocol_hash.encoding)
    ~pp1:Protocol_hash.pp_short

let solved_broken_rule =
  declare_1
    ~section
    ~alternative_color
    ~level:Notice
    ~name:"solved_broken_rule"
    ~msg:"{solution_msg}"
    ("solution_msg", string)
    ~pp1:Format.pp_print_string

let create_config_file =
  declare_1
    ~section
    ~alternative_color
    ~level:Notice
    ~name:"create_config_file"
    ~msg:"There is no file {config_file}, so one will be created."
    ("config_file", string)
    ~pp1:Format.pp_print_string

let use_config_file =
  declare_1
    ~section
    ~alternative_color
    ~level:Notice
    ~name:"use_config_file"
    ~msg:
      "Found configuration file at: {config_file}. This will be used for the \
       command line arguments of the baker."
    ("config_file", string)
    ~pp1:Format.pp_print_string

let use_existing_protocol_entry =
  declare_3
    ~section
    ~alternative_color
    ~level:Notice
    ~name:"use_existing_protocol_entry"
    ~msg:
      "The configuration for protocol {protocol} from configuration file \
       {config_file} will be used. The command line arguments are \
       {baker_args}. If you want to update them, please run the agnostic baker \
       command with `--override-config` flag enabled."
    ("config_file", string)
    ("protocol", string)
    ("baker_args", string)
    ~pp1:Format.pp_print_string
    ~pp3:Format.pp_print_string

let update_protocol_entry =
  declare_3
    ~section
    ~alternative_color
    ~level:Notice
    ~name:"update_protocol_entry"
    ~msg:
      "The protocol configuration for {protocol} from configuration file \
       {config_file} has been modified and now contains {baker_args}."
    ("config_file", string)
    ("protocol", string)
    ("baker_args", string)
    ~pp1:Format.pp_print_string
    ~pp3:Format.pp_print_string

(* Warning *)
let experimental_binary =
  declare_0
    ~section
    ~alternative_color
    ~level:Warning
    ~name:"experimental_binary"
    ~msg:
      "[WARNING] As the name suggests, this binary is EXPERIMENTAL, therefore \
       it is intended for testing purposes only. Please do not use it on \
       `mainnet`."
    ()

let detected_broken_rule =
  declare_1
    ~section
    ~alternative_color
    ~level:Warning
    ~name:"detected_broken_rule"
    ~msg:"{error_msg}"
    ("error_msg", string)
    ~pp1:Format.pp_print_string

let cannot_decode_config_file =
  declare_2
    ~section
    ~alternative_color
    ~level:Warning
    ~name:"cannot_decode_config_file"
    ~msg:"Cannot decode config file: {config_file}. \n    Error message: {err}"
    ("config_file", string)
    ("err", string)
    ~pp1:Format.pp_print_string

let missing_protocol_config =
  declare_2
    ~section
    ~alternative_color
    ~level:Warning
    ~name:"missing_protocol_config"
    ~msg:
      "Missing entry for protocol {protocol} in configuration file \
       {config_file}"
    ("protocol", string)
    ("config_file", string)
    ~pp2:Format.pp_print_string
