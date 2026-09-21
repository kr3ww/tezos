(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Trilitech <contact@trili.tech>                         *)
(*                                                                           *)
(*****************************************************************************)

(* Agnostic Baker Daemon configuration *)

include Tezos_client_base_unix.Daemon_config

(* All logging must be centralised in a single place. *)
let default_daily_logs_path = Parameters.default_daily_logs_path

let advertise_log_levels = Some true

(* The agnostic baker does not register protocol-specific commands through
   [Client_commands], which is what the default [list understood protocols]
   command reports on, so that command would print an empty list. The protocols
   this daemon can actually run are the ones whose plugin is registered in
   [Protocol_plugins], so we rebuild the builtin commands on top of that
   registry. The list is sorted to keep the output stable across runs, since the
   registry is a hash table. *)
let understood_protocols () =
  List.sort Protocol_hash.compare (Protocol_plugins.registered_protocols ())

let clic_commands ~base_dir ~config_commands ~builtin_commands:_ ~other_commands
    ~require_auth =
  Tezos_client_base_unix.Daemon_config.clic_commands
    ~base_dir
    ~config_commands
    ~builtin_commands:
      (Client_main_run.builtin_commands ~understood_protocols ())
    ~other_commands
    ~require_auth
