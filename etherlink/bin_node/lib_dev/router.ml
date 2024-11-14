(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2024 Functori <contact@functori.com>                        *)
(* Copyright (c) 2024 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(*****************************************************************************)

open Tezos_rpc

type media = [`Json | `Octets]

let default_media = `Json

let application_octet_stream = "application/octet-stream"

type accept_media = {media : [media | `Any]; q : float}

let parse_media_header s =
  match String.split_on_char ';' s with
  | [] -> None
  | accept :: q -> (
      try
        let media =
          match String.lowercase_ascii accept with
          | "application/json" -> `Json
          | "application/octet-stream" -> `Octets
          | "application/*" | "*/*" | "*" -> `Any
          | _ -> raise Not_found
        in
        let q =
          match q with
          | [] -> 1.0
          | q :: _ -> Scanf.sscanf q "q=%f" (fun f -> f)
        in
        Some {media; q}
      with Not_found -> None)

let media header_name request =
  let medias = Dream.headers request header_name in
  let medias =
    List.fold_left
      (fun acc h -> List.rev_append (String.split_on_char ',' h) acc)
      []
      medias
    |> List.rev
  in
  let parsed =
    List.filter_map parse_media_header medias
    |> List.stable_sort (fun a1 a2 -> Compare.Float.compare a2.q a1.q)
  in
  match parsed with
  | [] | {media = `Any; _} :: _ -> default_media
  | {media = #media as m; _} :: _ -> m

let accept_media = media "accept"

let content_media = media "content-type"

let encode media encoding =
  match media with
  | `Json ->
      fun v ->
        Data_encoding.Json.construct encoding v |> Ezjsonm.value_to_string
  | `Octets ->
      Data_encoding.Binary.to_string_exn (Data_encoding.dynamic_size encoding)

let decode media encoding =
  match media with
  | `Json -> (
      fun s ->
        match Ezjsonm.value_from_string_result s with
        | Error err -> Error (Ezjsonm.read_error_description err)
        | Ok json -> (
            try Ok (Data_encoding.Json.destruct encoding json)
            with exn ->
              let err =
                Format.asprintf
                  "%a"
                  (Data_encoding.Json.print_error ~print_unknown:(fun fmt exn ->
                       Format.fprintf
                         fmt
                         "Unknown exception %s"
                         (Printexc.exn_slot_name exn)))
                  exn
              in
              Error err))
  | `Octets ->
      fun s ->
        Data_encoding.Binary.of_string (Data_encoding.dynamic_size encoding) s
        |> Result.map_error
             (Format.asprintf "%a" Data_encoding.Binary.pp_read_error)

let content_header = function
  | `Json -> Dream.application_json
  | `Octets -> application_octet_stream

let respond ?status ?code ?headers media v =
  let open Lwt_syntax in
  let* response = Dream.respond ?status ?code ?headers v in
  Dream.set_header response "Content-type" (content_header media) ;
  return response

let respond_error ?status ?code ?headers media err =
  respond
    ?status
    ?code
    ?headers
    media
    (encode media (Rpc_encodings.JSONRPC.error_encoding Data_encoding.json) err)

let make_gen_route :
    type i.
    string ->
    (_, _, _, _, i, _) Service.t ->
    (Dream.request -> i -> Dream.response Lwt.t) ->
    Dream.route =
 fun path service handler ->
  let f =
    match Service.meth service with
    | `PUT -> Dream.put
    | `GET -> Dream.get
    | `DELETE -> Dream.delete
    | `POST -> Dream.post
    | `PATCH -> Dream.patch
  in
  let input_encoding = Service.input_encoding service in
  f path @@ fun request ->
  let open Lwt_syntax in
  match input_encoding with
  | No_input -> handler request ()
  | Input input_encoding -> (
      let* body = Dream.body request in
      let media = content_media request in
      let output_media = accept_media request in
      match decode media input_encoding body with
      | Error msg -> respond_error output_media (Rpc_errors.parse_error msg)
      | Ok input -> handler request input)

let make_route path service handler =
  make_gen_route path service @@ fun request input ->
  let open Lwt_syntax in
  let output_encoding = Service.output_encoding service in
  let* output = handler request input in
  let media = accept_media request in
  respond media (encode media output_encoding output)

let make_tz_route path service handler =
  make_gen_route path service @@ fun request input ->
  let open Lwt_syntax in
  let* output = handler request input in
  let media = accept_media request in
  match output with
  | Ok output ->
      let output_encoding = Service.output_encoding service in
      respond media (encode media output_encoding output)
  | Error e ->
      respond
        ~status:`Internal_Server_Error
        media
        (encode media trace_encoding e)

let make_opt_tz_route path service handler =
  make_gen_route path service @@ fun request input ->
  let open Lwt_syntax in
  let* output = handler request input in
  let media = accept_media request in
  match output with
  | Ok (Some output) ->
      let output_encoding = Service.output_encoding service in
      respond media (encode media output_encoding output)
  | Ok None ->
      respond
        ~status:`Not_Found
        media
        (encode
           media
           Data_encoding.string
           (Dream.target request ^ " not found on server"))
  | Error e ->
      respond
        ~status:`Internal_Server_Error
        media
        (encode media trace_encoding e)

let make_stream_route path service handler =
  make_gen_route path service @@ fun request input ->
  let open Lwt_syntax in
  let output_encoding = Service.output_encoding service in
  let media = accept_media request in
  Dream.stream ~headers:[("Content-Type", content_header media)]
  @@ fun response_stream ->
  let* stream, shutdown = handler request input in
  let* () =
    Lwt_stream.iter_s
      (fun output ->
        let chunk = encode media output_encoding output in
        Dream.write response_stream chunk)
      stream
  in
  shutdown () ;
  return_unit

let send_error media websocket error =
  let text_or_binary = match media with `Json -> `Text | `Octets -> `Binary in
  Dream.send
    ~text_or_binary
    websocket
    (encode
       media
       (Rpc_encodings.JSONRPC.error_encoding Data_encoding.json)
       error)

let make_websocket_route (type input output) path
    (service : (_, _, _, _, input, output) Service.t)
    (handler : input -> (output Lwt_stream.t * Lwt_watcher.stopper) Lwt.t) =
  let open Lwt_syntax in
  let output_encoding = Service.output_encoding service in
  Dream.get path @@ fun request ->
  let input_media = content_media request in
  let output_media = accept_media request in
  let text_or_binary =
    match output_media with `Json -> `Text | `Octets -> `Binary
  in
  Dream.websocket @@ fun websocket ->
  let write_stream (stream, shutdown) =
    let* () =
      Lwt_stream.iter_s
        (function
          | Ok output ->
              let output = encode output_media output_encoding output in
              Dream.send ~text_or_binary websocket output
          | Error exn ->
              send_error
                output_media
                websocket
                (Rpc_errors.internal_error (Printexc.exn_slot_name exn)))
        (Lwt_stream.wrap_exn stream)
    in
    Lwt_watcher.shutdown shutdown ;
    return_unit
  in
  let async_write_stream (stream, shutdown) =
    Lwt.dont_wait
      (fun () -> write_stream (stream, shutdown))
      (fun exn ->
        Lwt_watcher.shutdown shutdown ;
        Dream.error @@ fun log ->
        log "Websocket write exception: %s" (Printexc.to_string exn))
  in
  match Service.input_encoding service with
  | No_input ->
      let* stream = handler () in
      write_stream stream
  | Input input_encoding ->
      let rec loop () =
        let* message = Dream.receive websocket in
        match message with
        | None -> Dream.close_websocket websocket
        | Some message ->
            let* () =
              match decode input_media input_encoding message with
              | Error msg ->
                  send_error output_media websocket (Rpc_errors.parse_error msg)
              | Ok input ->
                  let* stream = handler input in
                  async_write_stream stream ;
                  return_unit
            in
            loop ()
      in
      loop ()
