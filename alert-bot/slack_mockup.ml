let echo x = Printf.ksprintf print_endline x

let respond_ok fields =
  HTTP.Server.respond_json (`O (("ok", `Bool true) :: fields))

let respond_error code error =
  HTTP.Server.respond_json_exn ~code (
    `O [
      "ok", `Bool false;
      "error", `String error;
    ]
  )

let parse_json_content request decode =
  try
    HTTP.Server.parse_json_content request decode
  with Failure error ->
    respond_error 400 error

(* Message identifiers. *)
module MID =
struct
  type t = { channel: string; ts: string }
  let compare = (Stdlib.compare: t -> t -> int)
end

module MID_set = Set.Make (MID)

let known_ts = ref MID_set.empty

(* TODO: could check Authorization as well, with a dummy token *)
let serve _connection_id (request: HTTP.Server.request) =
  match request.verb, request.path_with_no_trailing_slash with
    | `POST, "/api/chat.postMessage" ->
        let channel, text, markdown_text, blocks =
          parse_json_content request @@ fun json ->
          JSON.(json |-> "channel" |> as_string),
          JSON.(json |-> "text" |> as_opt |> Option.map as_string),
          JSON.(json |-> "markdown_text" |> as_opt |> Option.map as_string),
          JSON.(json |-> "blocks" |> as_opt)
        in
        (
          match text, markdown_text, blocks with
            | Some text, None, None ->
                echo "[%s] %s" channel text
            | None, Some text, None ->
                echo "[%s] (markdown) %s" channel text
            | _, None, Some _blocks ->
                echo "[%s] TODO: message using blocks" channel
            | _ ->
                respond_error 400
                  "bad combination of text, markdown_text and blocks"
        );
        let ts = string_of_float (Unix.gettimeofday ()) in
        known_ts := MID_set.add { channel; ts } !known_ts;
        respond_ok [
          "ts", `String ts;
        ]
    | `POST, "/api/chat.update" ->
        (* TODO: channel ID only *)
        let channel, ts, text, markdown_text, blocks =
          parse_json_content request @@ fun json ->
          JSON.(json |-> "channel" |> as_string),
          JSON.(json |-> "ts" |> as_string),
          JSON.(json |-> "text" |> as_opt |> Option.map as_string),
          JSON.(json |-> "markdown_text" |> as_opt |> Option.map as_string),
          JSON.(json |-> "blocks" |> as_opt)
        in
        if not (MID_set.mem { channel; ts } !known_ts) then
          respond_error 400
            "no message with this timestamp in this channel";
        (
          match text, markdown_text, blocks with
            | Some text, None, None ->
                echo "[%s] (edit) %s" channel text
            | None, Some text, None ->
                echo "[%s] (edit) (markdown) %s" channel text
            | _, None, Some _blocks ->
                echo "[%s] (edit) TODO: message using blocks" channel
            | _ ->
                respond_error 400
                  "bad combination of text, markdown_text and blocks"
        );
        respond_ok []
    | _ ->
        respond_error 404 "not found"

let inet_addr_type =
  Clap.typ
    ~name: "address"
    ~dummy: Unix.inet_addr_loopback
    ~parse: (
      fun string ->
        try
          Some (Unix.inet_addr_of_string string)
        with Failure _ ->
          None
    )
    ~show: Unix.string_of_inet_addr

let listen_address =
  Clap.default inet_addr_type
    ~long: "listen"
    ~short: 'l'
    ~placeholder: "ADDRESS"
    ~description: "TCP address to listen to."
    Unix.inet_addr_loopback

let port =
  Clap.default_int
    ~long: "port"
    ~short: 'p'
    ~placeholder: "PORT"
    ~description: "TCP port to listen to."
    8081

let max_pending_connections =
  Clap.default_int
    ~long: "max-pending-connections"
    ~placeholder: "COUNT"
    ~description: "Max number of pending (i.e. not yet accepted) connections."
    10

let () =
  Clap.close ();
  let server =
    HTTP.Server.run
      ~address: listen_address
      ~port
      ~max_pending_connections
      ~on_internal_server_error: (
        fun cid error ->
          Log.error "internal server error" [ "cid", I cid; "error", S error ]
      )
      serve
  in
  Lwt_main.run @@
(*   let cli = *)
(*   in *)
  Lwt.pick [
    server;
(*     cli; *)
  ]
