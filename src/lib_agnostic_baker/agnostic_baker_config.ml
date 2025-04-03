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

let clic_commands ~base_dir:_ ~config_commands:_ ~builtin_commands
    ~other_commands ~require_auth:_ =
  builtin_commands @ other_commands
