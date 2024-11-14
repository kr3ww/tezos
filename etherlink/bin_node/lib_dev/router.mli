(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2024 Functori <contact@functori.com>                        *)
(* Copyright (c) 2024 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(*****************************************************************************)

(* {1 Helper functions to build {!Dream} routes from {!Resto} services. *)

(** [make_gen_route path service handler] builds a route by parsing the request
    and body, from a generic handler that constructs the response. *)
val make_gen_route :
  string ->
  ( [< Resto.meth],
    'prefix,
    'query,
    'params,
    'input,
    'output )
  Tezos_rpc.Service.t ->
  (Dream.request -> 'input -> Dream.response Lwt.t) ->
  Dream.route

(** [make_gen_route path service handler] builds a route from a handler that returns an output. *)
val make_route :
  string ->
  ( [< Resto.meth],
    'prefix,
    'query,
    'params,
    'input,
    'output )
  Tezos_rpc.Service.t ->
  (Dream.request -> 'input -> 'output Lwt.t) ->
  Dream.route

(** [make_tz_route path service handler] builds a route from a handler that returns an output or an error. *)
val make_tz_route :
  string ->
  ( [< Resto.meth],
    'prefix,
    'query,
    'params,
    'input,
    'output )
  Tezos_rpc.Service.t ->
  (Dream.request -> 'input -> 'output tzresult Lwt.t) ->
  Dream.route

(** [make_opt_tz_route path service handler] builds a route from a handler that
    returns an optional output or an error. If [handler] returns [None] the
    server answers with a 404 Not_Found response. *)
val make_opt_tz_route :
  string ->
  ( [< Resto.meth],
    'prefix,
    'query,
    'params,
    'input,
    'output )
  Tezos_rpc.Service.t ->
  (Dream.request -> 'input -> 'output option tzresult Lwt.t) ->
  Dream.route

(** [make_stream_route path service handler] builds a route which streams the
    response from a handler that constructs an {!Lwt_stream.t}. The output
    stream is streamed as chunks in the response body. *)
val make_stream_route :
  string ->
  ( [< Resto.meth],
    'prefix,
    'query,
    'params,
    'input,
    'output )
  Tezos_rpc.Service.t ->
  (Dream.request -> 'input -> ('output Lwt_stream.t * (unit -> unit)) Lwt.t) ->
  Dream.route

(** [make_websocket_route path service handler] builds a route which accepts
    websocket connections. The server potentially reads inputs from this
    websocket and writes a stream of output in response. Multiple streams can be
    written and interlaced in the websocket response. *)
val make_websocket_route :
  string ->
  ( [< Resto.meth],
    'prefix,
    'query,
    'params,
    'input,
    'output )
  Tezos_rpc.Service.t ->
  ('input -> ('output Lwt_stream.t * Lwt_watcher.stopper) Lwt.t) ->
  Dream.route
