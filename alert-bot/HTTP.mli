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

val show_verb: verb -> string

module Client:
sig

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

  val call:
    ?headers: (string * string) list ->
    ?body: string ->
    verb: Cohttp.Code.meth ->
    url: string ->
    ?query: (string * string list) list ->
    unit -> response Lwt.t

  val get:
    ?headers: (string * string) list ->
    ?body: string ->
    url: string ->
    ?query: (string * string list) list ->
    unit -> response Lwt.t

  val post:
    ?headers: (string * string) list ->
    body: string ->
    url: string ->
    ?query: (string * string list) list ->
    unit -> response Lwt.t

  val post_json:
    ?charset: string ->
    ?headers: (string * string) list ->
    body: JSON.u ->
    url: string ->
    ?query: (string * string list) list ->
    unit -> response Lwt.t

  val on_request: (request -> unit) -> unit
  val on_response: (response -> unit) -> unit

end

module Server:
sig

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

  val run:
    ?address: Unix.inet_addr ->
    ?port: int ->
    ?max_pending_connections: int ->
    ?max_content_length: int ->
    ?on_internal_server_error: (int -> string -> unit) ->
    ?on_request: (int -> request -> unit) ->
    ?on_response: (int -> response -> unit) ->
    (int -> request -> response Lwt.t) -> _ Lwt.t

  val parse_json_content: request -> (JSON.t -> 'a) -> 'a

  val respond:
    ?code: int ->
    ?headers: (string * string) list ->
    string -> response Lwt.t

  val respond_json:
    ?code: int ->
    ?headers: (string * string) list ->
    JSON.u -> response Lwt.t

  val respond_exn:
    ?code: int ->
    ?headers: (string * string) list ->
    string -> _

  val respond_json_exn:
    ?code: int ->
    ?headers: (string * string) list ->
    JSON.u -> _

end
