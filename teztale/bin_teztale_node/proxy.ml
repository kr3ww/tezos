(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Verbatim reverse proxy to an upstream node RPC.

    Used as the fallback for every RPC path the teztale node does not serve
    locally (block metadata, operations with receipts, attestation/baking
    rights, constants, DAL shards, and any client-bootstrap call).  The
    request method, path, query string and body are relayed unchanged, and
    the upstream response (status, headers, body) is returned as-is — so the
    exact node encodings and media types are preserved without this binary
    re-declaring any of those services. *)

let log fmt = Format.kasprintf (fun s -> Format.printf "[proxy] %s@." s) fmt

(* Headers that must not be forwarded verbatim between hops. *)
let hop_by_hop =
  [
    "host";
    "connection";
    "keep-alive";
    "proxy-authenticate";
    "proxy-authorization";
    "te";
    "trailers";
    "transfer-encoding";
    "upgrade";
    "content-length";
  ]

let strip_hop_by_hop headers =
  List.fold_left (fun h name -> Cohttp.Header.remove h name) headers hop_by_hop

(* [append_path upstream rest] appends the request path [rest] (which starts
   with "/") onto [upstream]'s own base path, rather than replacing it.  This
   preserves a base path on the upstream endpoint (e.g. a public RPC served
   under "https://host/mainnet"). *)
let append_path (upstream : Uri.t) rest =
  let base = match Uri.path upstream with "/" -> "" | p -> p in
  Uri.with_path upstream (base ^ rest)

(* [forward ~upstream req body] sends [req]/[body] to [upstream] (an origin
   like "http://127.0.0.1:8732") preserving method, path, query and headers,
   and returns the upstream response action. *)
let forward ~(upstream : Uri.t) (req : Cohttp.Request.t) body =
  let open Lwt.Syntax in
  let src_uri = Cohttp.Request.uri req in
  (* Rebuild the target URI on the upstream authority, appending the request
     path onto the upstream's base path and keeping the query. *)
  let target =
    let u = append_path upstream (Uri.path src_uri) in
    Uri.with_query u (Uri.query src_uri)
  in
  let meth = Cohttp.Request.meth req in
  let headers = strip_hop_by_hop (Cohttp.Request.headers req) in
  Lwt.catch
    (fun () ->
      let* resp, resp_body =
        Cohttp_lwt_unix.Client.call ~headers ~body meth target
      in
      (* Hand the (streaming) upstream body straight back to the client.
         For chunked/monitor responses this relays the stream as it
         arrives. *)
      let out_headers = strip_hop_by_hop (Cohttp.Response.headers resp) in
      let resp = {resp with Cohttp.Response.headers = out_headers} in
      Lwt.return (`Response (resp, resp_body)))
    (fun exn ->
      log
        "upstream call failed for %s: %s"
        (Uri.path target)
        (Printexc.to_string exn) ;
      let body =
        Cohttp_lwt.Body.of_string
          (Printf.sprintf
             "teztale-node: upstream proxy error: %s"
             (Printexc.to_string exn))
      in
      let resp =
        Cohttp.Response.make
          ~status:`Bad_gateway
          ~headers:(Cohttp.Header.init ())
          ()
      in
      Lwt.return (`Response (resp, body)))
