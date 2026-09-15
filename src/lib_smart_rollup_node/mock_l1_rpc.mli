(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Functori <contact@functori.com>              *)
(*                                                                           *)
(*****************************************************************************)

(** RPC side of the mock Layer 1: the subset of the Layer 1 node RPCs the
    rollup node consumes, served from a {!Mock_l1} chain, plus the sandbox
    RPCs that drive it.

    Shell services: [/chains/<chain>/chain_id], [/chains/<chain>/blocks]
    (predecessor listing), [/chains/<chain>/blocks/<block>/{hash, protocols,
    header/shell}], [/chains/<chain>/protocols] and the [/monitor/heads/<chain>]
    stream. The chain argument is ignored.

    Sandbox services: [POST /sandbox/l1/inbox/injection],
    [GET /sandbox/l1/mempool] and [POST /sandbox/l1/bake]. *)

(** The full directory served by the mock Layer 1 node. *)
val directory : Mock_l1.t -> unit Tezos_rpc.Directory.t

(** Start the HTTP server of the mock Layer 1 node. Fails if the port is
    already taken. *)
val start_server :
  Mock_l1.t ->
  rpc_addr:string ->
  rpc_port:int ->
  acl:Tezos_rpc_http_server.RPC_server.Acl.policy ->
  cors:Resto_cohttp.Cors.t ->
  Rpc_server.t tzresult Lwt.t

(** [client_context cctxt ~endpoint] is [cctxt] with its RPCs redirected to
    [endpoint], i.e. the client context to run the daemon with so that it talks
    to the mock Layer 1 node instead of a real one. *)
val client_context :
  #Client_context.full -> endpoint:Uri.t -> Client_context.full
