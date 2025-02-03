(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Trilitech <contact@trili.tech>                         *)
(*                                                                           *)
(*****************************************************************************)

(** The class type [full] allows to create contexts that are
    explicitly used by low-level shell functions, while containing
    various information (I/O services, RPCs...). Then, depending on the
    usage, the type may be coerced into one of its following ascendants
    to serve for explicit operations on blocks, chain or daemon for
    instance. *)
class type full = object
  (** The class Client_context.full provides I/O services for the
                client, the wallet, etc. *)
  inherit Client_context.full

  (** Base interface provided to call RPCs, i.e., communication
                with the node. A client context is defined by mapping all
                RPCs protocol-generic to a specific protocol. *)
  inherit
    [Shell_services.chain * Shell_services.block] Environment.RPC_context.simple

  (** Protocol RPCs exposed through the environment (using
                an additional chainpath). *)
  inherit
    [Shell_services.chain, Shell_services.block] Environment.proto_rpc_context
end

(** From a [Client_context.full], the class allows to call RPCs from
        the node and those defined by the protocol. *)
class wrap_full (t : Client_context.full) : full =
  object
    inherit Client_context.proxy_context t

    inherit
      [Shell_services.chain, Shell_services.block] Environment.proto_rpc_context
        (t :> Tezos_rpc.Context.t)
        Shell_services.Blocks.path
  end

let baker_commands () : full Tezos_clic.command list =
  (* TODO: Baking_commands.baker_commands *) assert false

let () =
  Client_commands.register Protocol.hash @@ fun _network ->
  List.map (Tezos_clic.map_command (new wrap_full)) @@ baker_commands ()

let select_commands _ _ =
  let open Lwt_result_syntax in
  return (List.map (Tezos_clic.map_command (new wrap_full)) (baker_commands ()))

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

  let default_daily_logs_path = Some ("octez-baker-" ^ Protocol.name)
end

let run_baker_binary () = Client_main_run.run (module Config) ~select_commands
