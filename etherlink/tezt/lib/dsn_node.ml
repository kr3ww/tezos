(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2024 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(*****************************************************************************)

module Parameters = struct
  type persistent_state = {
    arguments : string list;
    rpc_addr : string;
    rpc_port : int;
    endpoint : string;
    runner : Runner.t option;
    mutable pending_ready : unit option Lwt.u list;
  }

  type session_state = {mutable ready : bool}

  let base_default_name = "evm_node"

  let default_colors = Log.Color.[|FG.green; FG.yellow; FG.cyan; FG.magenta|]
end

include Daemon.Make (Parameters)
let event_ready_name = "start.v0"


let trigger_ready sc_node value =
  let pending = sc_node.persistent_state.pending_ready in
  sc_node.persistent_state.pending_ready <- [] ;
  List.iter (fun pending -> Lwt.wakeup_later pending value) pending

let set_ready evm_node =
  (match evm_node.status with
  | Not_running -> ()
  | Running status -> status.session_state.ready <- true) ;
  trigger_ready evm_node (Some ())


let handle_is_ready_event (evm_node : t) {name; value = _; timestamp = _} =
  if name = event_ready_name then set_ready evm_node else ()

let wait_for_ready node = wait_for node "start.v0" (fun _ -> Some ())

let bundler ?runner ?(rpc_addr = Constant.default_host) ?(rpc_port = 3000)
    ~endpoint () =
  let open Tezos_base.TzPervasives.Lwt_syntax in
  let server_addr = Format.asprintf "%s:%d" rpc_addr rpc_port in
  let arguments = ["bundler"; server_addr; endpoint] in
  let persistent_state =
    Parameters.{arguments; rpc_addr; rpc_port; endpoint; runner;
    pending_ready = [];}
  in
  let bundler =
    create ~path:(Uses.path Constant.octez_dsn_node) persistent_state
  in
  on_event bundler (handle_is_ready_event bundler) ;
  let () = log_events bundler in
  let* () = run bundler ~event_level:`Debug Parameters.{ready = false} arguments in
  let* () = wait_for_ready bundler in
  return bundler

let endpoint (dsn_node : t) =
  Format.sprintf
    "http://%s:%d"
    dsn_node.persistent_state.rpc_addr
    dsn_node.persistent_state.rpc_port
