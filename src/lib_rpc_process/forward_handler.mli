(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2023 Nomadic Labs <contact@nomadic-labs.com>                *)
(* Copyright (c) 2024 TriliTech <contact@trili.tech>                         *)
(*                                                                           *)
(*****************************************************************************)

(** [callback server socket_path] redirects all the traffic received by the given
    [server] to the socket determined by [socket_path] if it fails to be
    resolved locally. The forwarding happens only if the [acl] rules are
    satisfied. *)
val callback :
  acl:RPC_server.Acl.t ->
  RPC_server.server ->
  RPC_middleware.forwarder_resources ->
  string ->
  RPC_server.callback

val socket_forwarding_uri : string

val build_socket_redirection_ctx : string -> Cohttp_lwt_unix.Net.ctx
