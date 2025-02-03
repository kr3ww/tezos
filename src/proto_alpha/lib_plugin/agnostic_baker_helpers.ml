(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Trilitech <contact@trili.tech>                         *)
(*                                                                           *)
(*****************************************************************************)

module Config = struct
  include Daemon_config

  let default_daily_logs_path = Some ("octez-baker-" ^ Protocol.name)
end

(** We want to create a function that will mimic the main function from bin_baker.
   For that, we will need:
   - TODO: Client_main_run module
   - TODO: [~select_commands] list *)
let run_baker_binary () =
  (* TODO: Client_main_run.run (module Config) ~select_commands *)
  ()
