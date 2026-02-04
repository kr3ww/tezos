(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

include Client_config

type t =
  string option
  * string option
  * Uri.t option
  * Media_type.Command_line.t option
  * bool
  * bool
  * bool
  * bool option

let default_media_type =
  Media_type.Command_line.Json (* Media_type.Command_line.Binary *)

let base_dir_env_name = "OCTEZ_INDEXER_DIR"

let default_base_dir =
  try Sys.getenv base_dir_env_name
  with Not_found -> Filename.concat home ".octez-indexer"

let base_dir_arg () =
  Tezos_clic.arg
    ~long:"base-dir"
    ~short:'d'
    ~placeholder:"path"
    ~doc:
      (Format.asprintf
         "@[<v>@[<2>indexer data directory (absent: %s env)@,\
          The directory where the Octez indexer will store all its data.@,\
          If absent, its value is the value of the %s@,\
          environment variable. If %s is itself not specified,@,\
          defaults to %s@]@]@."
         base_dir_env_name
         base_dir_env_name
         base_dir_env_name
         default_base_dir)
    (string_parameter ())

let global_options () =
  Tezos_clic.args8
    (base_dir_arg ())
    (config_file_arg ())
    (endpoint_arg ())
    (media_type_arg ())
    (timings_switch ())
    (better_errors ())
    (log_requests_switch ())
    (log_coloring ())

let clic_commands ~base_dir ~config_commands ~builtin_commands ~other_commands
    ~require_auth =
  clic_commands
    ~base_dir
    ~config_commands
    ~builtin_commands
    ~other_commands
    ~require_auth
