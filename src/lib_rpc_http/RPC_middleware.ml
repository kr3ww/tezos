(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2022 Nomadic Labs, <contact@nomadic-labs.com>               *)
(* Copyright (c) 2024 TriliTech <contact@trili.tech>                         *)
(*                                                                           *)
(*****************************************************************************)

type forwarder_events = {
  on_forwarding : Cohttp.Request.t -> unit Lwt.t;
  on_locally_handled : Cohttp.Request.t -> unit Lwt.t;
}

module ForwardConnMap = Map.Make (Cohttp.Connection)

type forwarding_server = {
  mutable opened_conns : (unit -> unit) ForwardConnMap.t;
}

let init_server () = {opened_conns = ForwardConnMap.empty}

let forwarding_conn_closed forwarding_server (_, con) : unit =
  let con_string = Cohttp.Connection.to_string con in
  Format.printf
    "error debug [pid: %d] ==> [lib_rpc_process] \
     RPC_middleware.forwarding_conn_closed(%s) @."
    (Unix.getpid ())
    con_string ;
  try
    let callback = ForwardConnMap.find con forwarding_server.opened_conns in
    match callback with
    | Some f -> f ()
    | None ->
        Format.printf
          "error debug [pid: %d] ==> [lib_rpc_process] \
           RPC_middleware.forwarding_conn_closed: Callback not found for \
           connection %s @."
          (Unix.getpid ())
          con_string
  with Not_found -> ()

let make_transform_callback ?ctx ?forwarder_events forwarding_server
    forwarding_endpoint callback conn req body =
  let _, con = conn in
  let con_string = Cohttp.Connection.to_string con in
  Format.printf
    "error debug [pid: %d] [lib_rpc_http] make_transform_callback(%s)@."
    (Unix.getpid ())
    con_string ;
  let open Lwt_syntax in
  let open Cohttp in
  let _, con = conn in
  (* Using a [Cohttp_lwt.Body.t] destructs it. As we may need it
     twice, we explicitly clone the underlying [Lwt_stream.t]. *)
  let body_stream = Cohttp_lwt.Body.to_stream body in
  let* answer =
    (* We need to catch non-lwt errors to handle them through the same
       Lwt workflow. *)
    Lwt.catch
      (fun () ->
        callback
          conn
          req
          (Cohttp_lwt.Body.of_stream (Lwt_stream.clone body_stream)))
      (function
        | Not_found ->
            (* Not_found exception are handled and forwarded as a "not
               found response" to allow a potential redirection to the
               node. *)
            let* nf = Cohttp_lwt_unix.Server.respond_not_found () in
            Lwt.return (`Response nf)
        | exn -> Lwt.fail exn)
  in
  let answer_has_not_found_status = function
    | `Expert (response, _) | `Response (response, _) ->
        Response.status response = `Not_found
  in
  if answer_has_not_found_status answer then (
    let* () =
      match forwarder_events with
      | Some {on_forwarding; _} ->
          Format.printf
            "error debug [pid: %d] [lib_rpc_http] make_transform_callback(%s) \
             -> on_forwarding()@."
            (Unix.getpid ())
            con_string;
          on_forwarding req
      | None -> Lwt.return_unit
    in
    let uri = Request.uri req in
    let uri =
      Uri.make
        ?scheme:(Uri.scheme forwarding_endpoint)
        ?userinfo:(Uri.userinfo forwarding_endpoint)
        ?host:(Uri.host forwarding_endpoint)
        ?port:(Uri.port forwarding_endpoint)
        ~path:(Filename.concat (Uri.path forwarding_endpoint) (Uri.path uri))
        ~query:(Uri.query uri)
        ?fragment:(Uri.fragment uri)
        ()
    in
    (* Strip out hop-by-hop connection headers (stolen from
       cohttp-lwt-unix/bin/cohttp_proxy_lwt.ml from
       github.com/mirage/ocaml-cohttp) *)
    let headers =
      Request.headers req |> fun h ->
      Header.remove h "accept-encoding" |> fun h ->
      Header.remove h "content-length" |> fun h ->
      Header.remove h "transfer-encoding" |> fun h ->
      Header.remove h "connection" |> fun h ->
      Header.add h "accept-encoding" "identity"
    in
    Format.printf
      "error debug [pid: %d] [lib_rpc_http] make_transform_callback(%s) -> \
       Cohttp_lwt_unix.Client.call() %a@."
      (Unix.getpid ())
      con_string
      Uri.pp_hum
      uri ;
    let* t, closefn =
      Cohttp_lwt_unix.Client.call_with_closefn
        ?ctx
        ~headers
        ~body:(Cohttp_lwt.Body.of_stream body_stream)
        (Request.meth req)
        uri
    in
    let shutdown () =
      Format.printf
        "error debug [pid: %d] [lib_rpc_http] \
         make_transform_callback.shutdown(%s) call closefn() @."
        (Unix.getpid ())
        con_string ;
      forwarding_server.opened_conns <-
        ForwardConnMap.remove con forwarding_server.opened_conns ;
      closefn ()
    in
    forwarding_server.opened_conns <-
      ForwardConnMap.add con shutdown forwarding_server.opened_conns ;
    Format.printf
      "error debug [pid: %d] [lib_rpc_http] make_transform_callback(%s): %a@."
      (Unix.getpid ())
      con_string
      Uri.pp_hum
      uri ;
    let* resp, body = t in
    let status = Response.status resp in
    let headers =
      Response.headers resp |> fun h ->
      Header.remove h "transfer-encoding" |> fun h ->
      Header.remove h "content-length" |> fun h -> Header.remove h "connection"
    in
    let* answer = Cohttp_lwt_unix.Server.respond ~headers ~status ~body () in
    Lwt.return (`Response answer))
  else
    let* () =
      match forwarder_events with
      | Some {on_locally_handled; _} -> on_locally_handled req
      | None -> Lwt.return_unit
    in
    Lwt.return answer

let make_transform_callback_with_acl ~acl ?ctx ?forwarder_events
    forwarding_server forwarding_endpoint callback conn req body =
  let _, con = conn in
  let con_string = Cohttp.Connection.to_string con in
  Format.printf
    "error debug [pid: %d] [lib_rpc_http] \
     make_transform_callback_with_acl(%s)@."
    (Unix.getpid ())
    con_string ;
  let allowed =
    let path =
      Resto.Utils.decode_split_path (Uri.path @@ Cohttp.Request.uri req)
    in
    match Cohttp.Request.meth req with
    | #Resto.meth as meth -> RPC_server.Acl.allowed acl ~meth ~path
    | `HEAD | `OPTIONS | `Other _ | `CONNECT | `TRACE -> true
  in
  if allowed then
    make_transform_callback
      ?ctx
      ?forwarder_events
      forwarding_server
      forwarding_endpoint
      callback
      conn
      req
      body
  else
    let response =
      let body, encoding = (Cohttp_lwt.Body.empty, Cohttp.Transfer.Fixed 0L) in
      let status = `Unauthorized in
      (Cohttp.Response.make ~status ~encoding (), body)
    in
    Lwt.return (`Response response)

let rpc_metrics_transform_callback ~update_metrics dir callback conn req body =
  let _, con = conn in
  let con_string = Cohttp.Connection.to_string con in
  Format.printf
    "error debug [pid: %d] [lib_rpc_http] rpc_metrics_transform_callback(%s)@."
    (Unix.getpid ())
    con_string ;
  let open Lwt_result_syntax in
  (* let open Lwt_syntax in
     let open Cohttp in
     let f _conn con_string =
       Lwt.async (fun () ->
           let* () = Lwt_unix.sleep 30. in
           Format.printf "error debug [%d] [lib_rpc_http] rpc_metrics_transform_callback(%s): Closing conn after 30s -> closefn ()@." (Unix.getpid ()) con_string ;
           Lwt.return_unit)
     in
     f conn con_string ; *)
  let do_call () = callback conn req body in
  let cohttp_meth = Cohttp.Request.meth req in
  let uri = Cohttp.Request.uri req in
  let path = Uri.path uri in
  let decoded = Resto.Utils.decode_split_path path in
  let*! description =
    let* resto_meth =
      match cohttp_meth with
      | #Resto.meth as meth -> Lwt.return_ok meth
      | _ -> Lwt.return_error @@ `Method_not_allowed []
    in
    let* uri_desc =
      Tezos_rpc.Directory.lookup_uri_desc dir () resto_meth decoded
    in
    Lwt.return_ok (uri_desc, Resto.string_of_meth resto_meth)
  in
  match description with
  | Ok (uri, meth) ->
      (* We update the metric only if the URI can succesfully
         be matched in the directory tree. *)
      update_metrics uri meth do_call
  | Error _ ->
      (* Otherwise, the call must be done anyway. *)
      do_call ()

let proxy_server_query_forwarder ?acl ?ctx ?forwarder_events forwarding_server
    forwarding_endpoint =
  Format.printf
    "error debug [pid: %d] [lib_rpc_http] proxy_server_query_forwarder()@."
    (Unix.getpid ()) ;
  match acl with
  | Some acl ->
      make_transform_callback_with_acl
        ~acl
        ?ctx
        ?forwarder_events
        forwarding_server
        forwarding_endpoint
  | None ->
      make_transform_callback
        ?ctx
        ?forwarder_events
        forwarding_server
        forwarding_endpoint
