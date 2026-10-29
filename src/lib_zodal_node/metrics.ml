(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(* Faithful sibling of [src/lib_dal_node/metrics.ml]: the Prometheus metrics
   HTTP server. The exported metric collectors live in {!Dal_metrics}. *)

type t = {shutdown : unit Lwt.u; server : unit Lwt.t}

module Metrics_server = Prometheus_app.Cohttp (Cohttp_lwt_unix.Server)

let shutdown t =
  Lwt.wakeup t.shutdown () ;
  t.server

let shutdown_on_exit t =
  Lwt_exit.register_clean_up_callback ~loc:__LOC__ (fun _exit_status ->
      shutdown t)

let launch (addr, port) =
  let open Lwt_syntax in
  let host = Ipaddr.V6.to_string addr in
  let* ctx = Conduit_lwt_unix.init ~src:host () in
  let ctx = Cohttp_lwt_unix.Net.init ~ctx () in
  let mode = `TCP (`Port port) in
  let callback = Metrics_server.callback in
  let stop, shutdown = Lwt.task () in
  let server =
    Cohttp_lwt_unix.Server.create
      ~stop
      ~ctx
      ~mode
      (Cohttp_lwt_unix.Server.make ~callback ())
  in
  let t = {shutdown; server} in
  let (_ : Lwt_exit.clean_up_callback_id) = shutdown_on_exit t in
  let* () = Event.emit Event.metrics_server_is_ready (host, port) in
  Lwt.return t
