open Misc

type verb = [
  | `GET
  | `POST
  | `HEAD
  | `DELETE
  | `PATCH
  | `PUT
  | `OPTIONS
  | `TRACE
  | `CONNECT
  | `Other of string
]

let show_verb = function
  | `GET -> "GET"
  | `POST -> "POST"
  | `HEAD -> "HEAD"
  | `DELETE -> "DELETE"
  | `PATCH -> "PATCH"
  | `PUT -> "PUT"
  | `OPTIONS -> "OPTIONS"
  | `TRACE -> "TRACE"
  | `CONNECT -> "CONNECT"
  | `Other verb -> verb

module Client =
struct

  type request =
    {
      url: string;
      verb: verb;
      headers: (string * string) list;
      body: string;
    }

  type response =
    {
      code: int;
      status: string;
      headers: (string * string) list;
      body: string;
    }

  let on_request_handlers = ref []
  let on_response_handlers = ref []

  let on_request handler = on_request_handlers := handler :: !on_request_handlers
  let on_response handler = on_response_handlers := handler :: !on_response_handlers

  let call ?(headers = []) ?body ~(verb: verb) ~url ?(query = []) () =
    let uri = Uri.of_string url in
    let query = Uri.query uri @ query in
    let uri = Uri.with_query uri query in
    let headers =
      match body with
        | None ->
            headers
        | Some body ->
            ("Content-Length", string_of_int (String.length body)) :: headers
    in
    (
      Fun.flip List.iter !on_request_handlers @@ fun handler ->
      handler {
        url = (Uri.to_string uri);
        verb;
        headers;
        body = match body with None -> "" | Some body -> body
      }
    );
    let* (response, response_body) =
      Cohttp_lwt_unix.Client.call
        verb
        ~headers: (Cohttp.Header.of_list headers)
        ?body: (match body with None -> None | Some body -> Some (`String body))
        uri
    in
    let* response_body = Cohttp_lwt.Body.to_string response_body in
    let response =
      {
        code = (Cohttp.Code.code_of_status response.status);
        headers = Cohttp.Header.to_list response.headers;
        status = (Cohttp.Code.string_of_status response.status);
        body = response_body;
      }
    in
    (
      Fun.flip List.iter !on_response_handlers @@ fun handler ->
      handler response
    );
    return response

  let get = call ~verb: `GET

  let post ?headers ~body = call ?headers ~verb: `POST ~body

  let post_json ?(charset = "utf-8") ?(headers = []) ~body =
    let content_type =
      match charset with
        | "" -> "application/json"
        | _ -> "application/json; charset=" ^ charset
    in
    let headers = ("Content-Type", content_type) :: headers in
    let body = JSON.encode_u body in
    post ~headers ~body

end

module Server =
struct

  type 'a body =
    | No_content_length
    | Too_large of int
    | Body of 'a

  type request =
    {
      headers: (string * string) list;
      verb: verb;
      path: string;
      path_with_no_trailing_slash: string;
      query: (string * string list) list;
      body: string body;
    }

  type response =
    {
      code: int;
      headers: (string * string) list;
      body: string;
    }

  exception Respond of response

  (* Note: cohttp automatically adds Content-length *)
  let respond ?(code = 200) ?(headers = []) body =
    return { code; headers; body }

  let respond_json ?code ?(headers = []) json =
    let headers = ("Content-Type", "application/json") :: headers in
    respond ?code ~headers (JSON.encode_u json)

  let respond_exn ?(code = 200) ?(headers = []) body =
    raise (Respond { code; headers; body })

  let respond_json_exn ?code ?(headers = []) json =
    let headers = ("Content-Type", "application/json") :: headers in
    respond_exn ?code ~headers (JSON.encode_u json)

  let run
      ?(address = Unix.inet_addr_loopback)
      ?(port = 8080)
      ?(max_pending_connections = 10)
      ?(max_content_length = 65536)
      ?(on_internal_server_error = fun _ _ -> ())
      ?(on_request = fun _ _ -> ())
      ?(on_response = fun _ _ -> ())
      serve =
    let* _server =
      let server =
        let next_connection_id = ref 0 in
        Cohttp_server_lwt_unix.create @@ fun ctx ->
        let module Ctx = Cohttp_server_lwt_unix.Context in
        let connection_id = !next_connection_id in
        incr next_connection_id;
        let* response =
          Lwt.catch
            (
              fun () ->
                let request = Ctx.request ctx in
                let* body =
                  (* Only read the body if we can check its (supposed?) length. *)
                  match Http.Request.content_length request with
                    | None ->
                        let* () = Ctx.discard_body ctx in
                        return No_content_length
                    | Some content_length ->
                        if content_length <= max_content_length then
                          let* body = Ctx.read_body ctx in
                          return (Body body)
                        else
                          let* () = Ctx.discard_body ctx in
                          return (Too_large content_length)
                in
                let uri = Uri.of_string request.resource in
                let path = Uri.path uri in
                let path_with_no_trailing_slash =
                  let len = String.length path in
                  if len >= 2 && path.[len - 1] = '/' then
                    String.sub path 0 (len - 1)
                  else
                    path
                in
                let request =
                  {
                    headers = Http.Header.to_list request.headers;
                    verb = request.meth;
                    path;
                    path_with_no_trailing_slash;
                    query = Uri.query uri;
                    body;
                  }
                in
                on_request connection_id request;
                serve connection_id request
            )
            (
              function
                | Respond response ->
                    return response
                | exn ->
                    on_internal_server_error connection_id (Printexc.to_string exn);
                    respond ~code: 500 "Internal Server Error"
            )
        in
        on_response connection_id response;
        let http_response =
          Http.Response.make
            ~headers: (Http.Header.of_list response.headers)
            ~status: (Http.Status.of_int response.code)
            ()
        in
        Ctx.respond ctx http_response (Cohttp_server_lwt_unix.Body.string response.body)
      in
      let handle_connection _remote_address channel =
        Cohttp_server_lwt_unix.handle_connection server channel
      in
      Lwt_io.establish_server_with_client_address
        ~backlog: max_pending_connections
        (Unix.ADDR_INET (address, port))
        handle_connection
    in
    let forever, _ = Lwt.wait () in
    forever

  let parse_json_content (request: request) decode =
    match
      Fun.flip List.find_map request.headers @@ fun (key, value) ->
      if String.lowercase_ascii key = "content-type" then
        Some (
          match String.index_opt value ';' with
            | None ->
                String.trim value
            | Some index ->
                String.trim (String.sub value 0 index)
        )
      else
        None
    with
      | Some "application/json" -> (
          match request.body with
            | No_content_length ->
                failwith "no Content-Length header"
            | Too_large size ->
                failwith @@ sf "Content too large (%d bytes)" size
            | Body body ->
                match JSON.parse ~origin: "request body" body with
                  | exception JSON.Error _ ->
                      failwith "invalid JSON"
                  | json -> (
                      match decode json with
                        | exception JSON.Error error ->
                            let error =
                              match
                                List.rev (String.split_on_char '\n' (JSON.show_error error))
                              with
                                | error :: _ -> error
                                | _ -> "invalid request body"
                            in
                            failwith error
                        | json ->
                            json
                    )
        )
      | _ ->
          failwith "unsupported Content-Type, expected application/json"

end
