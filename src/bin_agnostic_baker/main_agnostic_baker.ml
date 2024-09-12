(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2024 Nomadic Labs, <contact@nomadic-labs.com>               *)
(*                                                                           *)
(*****************************************************************************)

let protocol_hash =
  Protocol_hash.of_b58check_exn
    "ProtoALphaALphaALphaALphaALphaALphaALphaALphaDdp3zK"

let protocol_name = "alpha"

let home = try Sys.getenv "HOME" with Not_found -> "/root"

let base_dir_env_name = "TEZOS_CLIENT_DIR"

let default_base_dir =
  try Sys.getenv base_dir_env_name
  with Not_found -> Filename.concat home ".tezos-client"

let default_chain = `Main

let default_block = `Head 0

let select_commands _ _ =
  let open Lwt_result_syntax in
  let cmds = Baker_commands.commands_for_version protocol_hash None in
  (* Baking_commands.baker_commands ()  *)
  let unix_full =
    new Client_context_unix.unix_full
      ~chain:default_chain
      ~block:default_block
      ~confirmations:None
      ~password_filename:None
      ~base_dir:default_base_dir
      ~rpc_config:RPC_client_unix.default_config
      ~verbose_rpc_error_diagnostics:false
  in
  return (List.map (Tezos_clic.map_command (fun _ -> unix_full)) cmds)

(* This call is not strictly necessary as the parameters are initialized
   lazily the first time a Sapling operation (validation or forging) is
   done. This is what the client does.
   For a long running binary however it is important to make sure that the
   parameters files are there at the start and avoid failing much later while
   validating an operation. Plus paying this cost upfront means that the first
   validation will not be more expensive. *)
let () = Tezos_sapling.Core.Validator.init_params ()

module Config = struct
  include Daemon_config

  let default_daily_logs_path = Some ("octez-agnostic-baker-" ^ protocol_name)
end

let () =
  Format.printf "Running agnostic baker@." ;
  Client_main_run.run (module Config) ~select_commands
