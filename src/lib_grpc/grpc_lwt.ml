(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: BSD-3-Clause                                     *)
(* Copyright (c) 2020 Andrew Jefferey                                        *)
(* Copyright (c) 2024 TriliTech    <contact@trili.tech>                      *)
(*                                                                           *)
(*****************************************************************************)

(* This file is forked from https://github.com/dialohq/ocaml-grpc/blob/e066812702d4c2221fe85d39d1a78305ea7d7361/lib/grpc-lwt/client.ml.
   The original file contains a bug where the grpc status code returned by
   calling a grpc endpoint is fetched from the `grpc-status` header of the
   request of the HTTP2 request, rather than from the same header in the HTTP2
   response obtained from the server. If the header is not found, the logic
   for handling the client call waits to receive the response status code in
   the response trailer frames, which there might be none. As a consequencer,
   a deadlock is reached.
   The logic for making a grpc client call is changed in this file to fetch
   the `grpc-status` header from the HTTP2 response, rather than from the
   request. Any change with respect to the original file is annotated with
   comments. *)

(*
 Copy functions from the `Connection` module since, they are not
 accessible from this package.
*)

module Connection = struct
  open Lwt.Syntax

  let grpc_recv_streaming body buffer_push =
    let request_buffer = Grpc.Buffer.v () in
    let on_eof () = buffer_push None in
    let rec on_read buffer ~off ~len =
      Grpc.Buffer.copy_from_bigstringaf
        ~src_off:off
        ~src:buffer
        ~dst:request_buffer
        ~length:len ;
      Grpc.Message.extract_all
        (fun msg -> buffer_push (Some msg))
        request_buffer ;
      H2.Body.Reader.schedule_read body ~on_read ~on_eof
    in
    H2.Body.Reader.schedule_read body ~on_read ~on_eof

  let grpc_send_streaming_client body encoder_stream =
    let+ () =
      Lwt_stream.iter
        (fun encoder ->
          let payload = Grpc.Message.make encoder in
          H2.Body.Writer.write_string body payload)
        encoder_stream
    in
    H2.Body.Writer.close body

  let grpc_send_streaming request encoder_stream status_mvar =
    let body =
      H2.Reqd.respond_with_streaming
        ~flush_headers_immediately:true
        request
        (H2.Response.create
           ~headers:
             (H2.Headers.of_list [("content-type", "application/grpc+proto")])
           `OK)
    in
    let* () =
      (* bind *)
      Lwt_stream.iter
        (fun input ->
          let payload = Grpc.Message.make input in
          H2.Body.Writer.write_string body payload ;
          H2.Body.Writer.flush body (fun () -> ()))
        encoder_stream
    in
    let+ status = Lwt_mvar.take status_mvar in
    (* map *)
    H2.Reqd.schedule_trailers
      request
      (H2.Headers.of_list
         ([
            ( "grpc-status",
              string_of_int (Grpc.Status.int_of_code (Grpc.Status.code status))
            );
          ]
         @
         match Grpc.Status.message status with
         | None -> []
         | Some message -> [("grpc-message", message)])) ;
    H2.Body.Writer.close body
end

(* Wrap all functions defined in a client module, to shadow the module
   `Grpc_lwt.Client` in this package. *)
module Client = struct
  open Lwt.Syntax

  type response_handler = H2.Client_connection.response_handler

  type do_request =
    ?flush_headers_immediately:bool ->
    ?trailers_handler:(H2.Headers.t -> unit) ->
    H2.Request.t ->
    response_handler:response_handler ->
    H2.Body.Writer.t

  let make_request ~scheme ~service ~rpc ~headers =
    let request =
      H2.Request.create ~scheme `POST ("/" ^ service ^ "/" ^ rpc) ~headers
    in
    request

  let default_headers =
    H2.Headers.of_list
      [("te", "trailers"); ("content-type", "application/grpc+proto")]

  let trailers_handler status_notify headers =
    Lwt.wakeup_later status_notify (Grpc.Status.extract_status headers)

  let response_handler read_body_notify response_notify
      (response : H2.Response.t) body =
    Lwt.wakeup_later read_body_notify body ;
    Lwt.wakeup_later response_notify response

  let call ~service ~rpc ?(scheme = "https") ~handler ~(do_request : do_request)
      ?(headers = default_headers) () =
    let request = make_request ~service ~rpc ~scheme ~headers in
    let flush_headers_immediately = None in
    let read_body, read_body_notify = Lwt.task () in
    let response, response_notify = Lwt.task () in
    let status, status_notify = Lwt.task () in
    let write_body =
      do_request
        ?flush_headers_immediately
        request
        ~response_handler:(response_handler read_body_notify response_notify)
        ~trailers_handler:(trailers_handler status_notify)
    in
    let* handler_res = handler write_body read_body in
    let* response in
    match response.status with
    | `OK ->
        (* Change `headers` to `response.headers` to avoid hanging waiting
           for the response trailer frames.*)
        let+ status =
          match H2.Headers.get response.headers "grpc-status" with
          | Some _ -> Lwt.return (Grpc.Status.extract_status headers)
          | None -> status
        in
        Ok (handler_res, status)
    | status -> Lwt.return (Error status)

  module Rpc = struct
    type 'a handler = H2.Body.Writer.t -> H2.Body.Reader.t Lwt.t -> 'a Lwt.t

    let bidirectional_streaming ~f write_body read_body =
      let encoder_stream, encoder_push = Lwt_stream.create () in
      let decoder_stream, decoder_push = Lwt_stream.create () in
      let res = f encoder_push decoder_stream in
      let* () =
        Lwt.join
          [
            Connection.grpc_send_streaming_client write_body encoder_stream;
            (let+ read_body in
             Connection.grpc_recv_streaming read_body decoder_push);
          ]
      in
      res

    let client_streaming ~f =
      bidirectional_streaming ~f:(fun encoder_push decoder_stream ->
          let decoder = Lwt_stream.get decoder_stream in
          f encoder_push decoder)

    let server_streaming ~f enc =
      bidirectional_streaming ~f:(fun encoder_push decoder_stream ->
          (fun enc ->
            encoder_push (Some enc) ;
            encoder_push None)
            enc ;
          f decoder_stream)

    let unary ~f enc write_body read_body =
      let payload = Grpc.Message.make enc in
      H2.Body.Writer.write_string write_body payload ;
      H2.Body.Writer.close write_body ;
      let* read_body in
      let request_buffer = Grpc.Buffer.v () in
      let message, message_notify = Lwt.task () in
      let on_eof () =
        let message = Grpc.Message.extract request_buffer in
        Lwt.wakeup_later message_notify message
      in
      let rec on_read buffer ~off ~len =
        Grpc.Buffer.copy_from_bigstringaf
          ~src_off:off
          ~src:buffer
          ~dst:request_buffer
          ~length:len ;
        H2.Body.Reader.schedule_read read_body ~on_read ~on_eof
      in
      H2.Body.Reader.schedule_read read_body ~on_read ~on_eof ;
      f message
  end
end
