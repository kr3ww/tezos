(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2023 Nomadic Labs <contact@nomadic-labs.com>                *)
(* Copyright (c) 2024 TriliTech <contact@trili.tech>                         *)
(*                                                                           *)
(*****************************************************************************)

let socket_forwarding_dns = "octez-node-unix-socket"

let socket_forwarding_uri = Format.sprintf "http://%s" socket_forwarding_dns

let build_socket_redirection_ctx socket_path =
  let resolver =
    let h = Stdlib.Hashtbl.create 1 in
    Stdlib.Hashtbl.add h socket_forwarding_dns (`Unix_domain_socket socket_path) ;
    Resolver_lwt_unix.static h
  in
  Cohttp_lwt_unix.Client.custom_ctx ~resolver ()

let callback ~acl server forwarding_server socket_path =
  Format.printf
    "error debug [pid: %d] ==> [lib_rpc_process] forward_handler.callback() \
     callback=Tezos_rpc_http_server.RPC_server.resto_callback@."
    (Unix.getpid ()) ;
  let _ = forwarding_server in
  let callback (conn : Cohttp_lwt_unix.Server.conn) req body =
    let _, con = conn in
    let con_string = Cohttp.Connection.to_string con in
    Format.printf
      "error debug [pid: %d] ==> [lib_rpc_process] forward_handler.callback() \
       -> resto_callback(%s)@."
      (Unix.getpid ())
      con_string ;
    Tezos_rpc_http_server.RPC_server.resto_callback server conn req body
  in
  let forwarding_endpoint = Uri.of_string socket_forwarding_uri in
  let on_forwarding req =
    Format.printf
      "error debug [pid: %d] ==> [lib_rpc_process] \
       forward_handler.callback.on_forwarding() forwarding_endpoint=%s@."
      (Unix.getpid ())
      socket_forwarding_uri ;
    Rpc_process_event.(emit forwarding_rpc (Cohttp.Request.resource req))
  in
  let on_locally_handled req =
    Format.printf
      "error debug [pid: %d] ==> [lib_rpc_process] \
       forward_handler.callback.on_locally_handled() forwarding_endpoint=%s@."
      (Unix.getpid ())
      socket_forwarding_uri ;
    Rpc_process_event.(emit locally_handled_rpc (Cohttp.Request.resource req))
  in
  let ctx = build_socket_redirection_ctx socket_path in
  RPC_middleware.proxy_server_query_forwarder
    ~acl
    ~ctx
    ~forwarder_events:{on_forwarding; on_locally_handled}
    forwarding_server
    forwarding_endpoint
    callback
