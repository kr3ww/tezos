(*****************************************************************************)
(*                                                                           *)
(* Open Source License                                                       *)
(* Copyright (c) 2018 Dynamic Ledger Solutions, Inc. <contact@tezos.com>     *)
(*                                                                           *)
(* Permission is hereby granted, free of charge, to any person obtaining a   *)
(* copy of this software and associated documentation files (the "Software"),*)
(* to deal in the Software without restriction, including without limitation *)
(* the rights to use, copy, modify, merge, publish, distribute, sublicense,  *)
(* and/or sell copies of the Software, and to permit persons to whom the     *)
(* Software is furnished to do so, subject to the following conditions:      *)
(*                                                                           *)
(* The above copyright notice and this permission notice shall be included   *)
(* in all copies or substantial portions of the Software.                    *)
(*                                                                           *)
(* THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR*)
(* IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,  *)
(* FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL   *)
(* THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER*)
(* LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING   *)
(* FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER       *)
(* DEALINGS IN THE SOFTWARE.                                                 *)
(*                                                                           *)
(*****************************************************************************)

type attempt_event = {attempt : int; delay : float; text : string}

module Attempt_logging = Internal_event.Make (struct
  type t = attempt_event

  let section = None

  let name = "rpc_http_attempt"

  let doc = "Error emitted when an HTTP request returned a 502 error."

  let encoding =
    Data_encoding.(
      conv
        (fun {attempt; delay; text} -> (attempt, delay, text))
        (fun (attempt, delay, text) -> {attempt; delay; text})
        (obj3 (req "attempt" int8) (req "delay" float) (req "text" string)))

  let pp ~all_fields:_ ~block:_ f {attempt; delay; text} =
    Format.fprintf
      f
      "Attempt number %d/10, will retry after %g seconds.\n\
       Original body follows.\n\
       %s"
      attempt
      delay
      text

  let level = Internal_event.Error
end)

module RetryClient :
  Cohttp_lwt.S.Client with type ctx = Cohttp_lwt_unix.Net.ctx = struct
  include Cohttp_lwt_unix.Client

  let clone_body = function `Stream s -> `Stream (Lwt_stream.clone s) | x -> x

  let call ?ctx ?headers ?body ?chunked meth uri =
    let rec call_and_retry_on_502 attempt delay =
      let open Lwt_syntax in
      let* response, ansbody =
        Cohttp_lwt_unix.Client.call ?ctx ?headers ?body ?chunked meth uri
      in
      let status = Cohttp.Response.status response in
      match status with
      | `Bad_gateway ->
          let log_ansbody = clone_body ansbody in
          let* text = Cohttp_lwt.Body.to_string log_ansbody in
          let* _ = Attempt_logging.emit {attempt; delay; text} in
          if attempt >= 10 then return (response, ansbody)
          else
            let* () = Lwt_unix.sleep delay in
            call_and_retry_on_502 (attempt + 1) (delay +. 0.1)
      | _ -> return (response, ansbody)
    in
    call_and_retry_on_502 1 0.
end

module Httpaf_client = struct
  module type SELECTED_HTTP_CLIENT = sig
    include Httpaf_lwt.Client

    val create_connection :
      ?config:Httpaf.Config.t -> Lwt_unix.file_descr -> t Lwt.t
  end

  module Http_client : SELECTED_HTTP_CLIENT = Httpaf_lwt_unix.Client

  module Https_client : SELECTED_HTTP_CLIENT = struct
    include Httpaf_lwt_unix.Client.TLS

    let create_connection = create_connection_with_default
  end

  let httpaf_to_cohttp_response (response : Httpaf.Response.t) :
      Cohttp.Response.t =
    let {Httpaf.Response.version; status; reason = _; headers} = response in
    let version =
      match version with
      | {major = 1; minor = 0} -> `HTTP_1_0
      | {major = 1; minor = 1} -> `HTTP_1_1
      | {major; minor} -> `Other (Format.sprintf "HTTP/%d.%d" major minor)
    in
    let status : Cohttp.Code.status_code =
      match status with
      | `Payload_too_large -> `Request_entity_too_large
      | `Range_not_satisfiable -> `Requested_range_not_satisfiable
      | `Uri_too_long -> `Request_uri_too_long
      | ( `Accepted | `Bad_gateway | `Bad_request | `Code _ | `Conflict
        | `Continue | `Created | `Enhance_your_calm | `Expectation_failed
        | `Forbidden | `Found | `Gateway_timeout | `Gone
        | `Http_version_not_supported | `I_m_a_teapot | `Internal_server_error
        | `Length_required | `Method_not_allowed | `Moved_permanently
        | `Multiple_choices | `Network_authentication_required | `No_content
        | `Non_authoritative_information | `Not_acceptable | `Not_found
        | `Not_implemented | `Not_modified | `OK | `Partial_content
        | `Payment_required | `Precondition_failed | `Precondition_required
        | `Proxy_authentication_required | `Request_header_fields_too_large
        | `Request_timeout | `Reset_content | `See_other | `Service_unavailable
        | `Switching_protocols | `Temporary_redirect | `Too_many_requests
        | `Unauthorized | `Unsupported_media_type | `Upgrade_required
        | `Use_proxy ) as s ->
          s
    in
    let headers = Httpaf.Headers.to_list headers |> Cohttp.Header.of_list in
    Cohttp.Response.make ~version ~status ~headers ()

  let call :
      ?headers:Cohttp.Header.t ->
      ?body:Cohttp_lwt.Body.t ->
      Cohttp.Code.meth ->
      Uri.t ->
      (Cohttp.Response.t * Cohttp_lwt.Body.t * (unit -> unit Lwt.t)) Lwt.t =
   fun ?headers ?body meth uri ->
    let open Lwt_syntax in
    let host = Uri.host_with_default ~default:"" uri in
    let service =
      match Uri.port uri with
      | Some p -> string_of_int p
      | None -> ( match Uri.scheme uri with Some s -> s | None -> "")
    in
    let* addrs =
      Lwt_unix.getaddrinfo host service [AI_PASSIVE; AI_SOCKTYPE SOCK_STREAM]
    in
    let addr =
      match addrs with
      | {ai_addr; _} :: _ -> ai_addr
      | [] -> invalid_arg "Invalid address specified"
    in
    let socket =
      Lwt_unix.socket (Unix.domain_of_sockaddr addr) Unix.SOCK_STREAM 0
    in
    let module Selected_client =
      (val match service with
           | "https" | "443" -> (module Https_client : SELECTED_HTTP_CLIENT)
           | _ -> (module Http_client : SELECTED_HTTP_CLIENT))
    in
    let* () = Lwt_unix.connect socket addr in
    let finished, notify_finished = Lwt.wait () in
    let response, notify_response = Lwt.wait () in
    let stream, push = Lwt_stream.create () in
    let* connection = Selected_client.create_connection socket in
    let close () =
      let* () =
        if not (Lwt_stream.is_closed stream) then (
          push None ;
          Lwt_stream.junk_while (fun _ -> true) stream)
        else Lwt.return_unit
      in
      if not (Selected_client.is_closed connection) then
        Selected_client.shutdown connection
      else Lwt.return_unit
    in
    Lwt.async (fun () -> Lwt.finalize (fun () -> finished) close) ;
    let on_eof () = Lwt.wakeup_later notify_finished () in
    let open Httpaf in
    let response_handler response body =
      Lwt.wakeup_later notify_response (httpaf_to_cohttp_response response) ;
      match response with
      | Response.{status = `OK; _} ->
          let rec on_read bs ~off ~len =
            let content = Bigstringaf.substring ~off ~len bs in
            push (Some content) ;
            Body.Reader.schedule_read body ~on_read ~on_eof
          in
          Body.Reader.schedule_read body ~on_read ~on_eof
      | _ ->
          Format.eprintf "Error in %a: %a@." Uri.pp uri Response.pp_hum response ;
          push None
    in
    let error_handler e =
      let exn =
        match e with
        | `Malformed_response err ->
            Failure (Format.sprintf "Malformed response: %s" err)
        | `Invalid_response_body_length _ -> Failure "Invalid body length"
        | `Exn exn -> exn
      in
      Lwt.wakeup_exn notify_finished exn
    in
    let headers =
      match headers with
      | None -> []
      | Some headers -> Cohttp.Header.to_list headers
    in
    let headers = Headers.of_list (("host", host) :: headers) in
    let meth =
      match meth with
      | ( `CONNECT | `DELETE | `GET | `HEAD | `OPTIONS | `Other _ | `POST | `PUT
        | `TRACE ) as m ->
          m
      | `PATCH -> `Other "PATCH"
    in
    let request_body =
      Selected_client.request
        connection
        ~error_handler
        ~response_handler
        (Request.create ~headers meth (Uri.to_string uri))
    in
    (match body with
    | None | Some `Empty -> Body.Writer.close request_body
    | Some (`String s) ->
        Body.Writer.write_string request_body s ;
        Body.Writer.close request_body
    | Some (`Strings l) ->
        List.iter (Body.Writer.write_string request_body) l ;
        Body.Writer.close request_body
    | Some (`Stream s) ->
        let (_ : unit Lwt.t) =
          let+ () = Lwt_stream.iter (Body.Writer.write_string request_body) s in
          Body.Writer.close request_body
        in
        ()) ;
    let* response in
    let close () =
      if not (Body.Writer.is_closed request_body) then
        Body.Writer.close request_body ;
      close ()
    in
    return (response, Cohttp_lwt.Body.of_stream stream, close)
end

include RPC_client.Make (struct
  include Resto_cohttp_client.Client.OfCohttp (RetryClient)

  let callc ?headers ?body meth uri = Httpaf_client.call ?headers ?body meth uri
end)
