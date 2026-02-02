open Misc

let token =
  Clap.optional_string
    ~long: "slack-token"
    ~placeholder: "TOKEN"
    ~description: "Slack bearer token to put in the Authorization header. Can also be specified using the SLACK_TOKEN environment variable."
    ()

let token =
  match token with
    | None -> (
        match Sys.getenv_opt "SLACK_TOKEN" with
          | None -> ""
          | Some token -> token
      )
    | Some token -> token

let signing_secret =
  Clap.optional_string
    ~long: "slack-signing-secret"
    ~placeholder: "SECRET"
    ~description: "Slack signing secret to verify incoming requests with. Can also be specified using the SLACK_SIGNING_SECRET environment variable. If unspecified, signature verification always fails."
    ()

let signing_secret =
  match signing_secret with
    | None -> Sys.getenv_opt "SLACK_SIGNING_SECRET"
    | Some _ -> signing_secret

let api_url_prefix =
  Clap.optional_string
    ~long: "slack-api"
    ~placeholder: "URL"
    ~description:
      "URL prefix for all Slack API calls. Set it to 'https://slack.com/api' for production. Can also be specified using the SLACK_API environment variable. Defaults to 'http://localhost:8081/api'."
    ()

let api_url_prefix =
  match api_url_prefix with
    | None -> (
        match Sys.getenv_opt "SLACK_API" with
          | None | Some "" -> "http://localhost:8081/api"
          | Some prefix -> prefix
      )
    | Some prefix -> prefix

let api_url endpoint =
  if String.ends_with ~suffix: "/" api_url_prefix then
    api_url_prefix ^ endpoint
  else
    api_url_prefix ^ "/" ^ endpoint

type 'a response =
  {
    warnings: string list;
    response: ('a, string list) result;
  }

let parse_response (response: HTTP.Client.response) decode =
  let errors = ref [] in
  let add_error error = errors := error :: !errors in
  (* Check response code. *)
  if response.code < 200 || response.code >= 300 then
    add_error @@ sf "HTTP %s" response.status;
  (* Check JSON body. *)
  match JSON.parse ~origin: "response body" response.body with
    | exception JSON.Error _ ->
        { warnings = []; response = Error [ "Slack response is not valid JSON" ] }
    | json ->
        (* Check "error" field. *)
        (
          match JSON.(json |-> "error" |> as_opt |> Option.map as_string) with
            | None ->
                ()
            | Some error ->
                add_error error
        );
        (* Check "ok" field. *)
        let ok = JSON.(json |-> "ok" |> as_bool) in
        if not ok && !errors = [] then add_error "in response body, \"ok\" is false";
        (* Check "warning" field. *)
        let warnings =
          match JSON.(json |-> "warning" |> as_opt) with
            | None ->
                []
            | Some json ->
                JSON.as_string json |> String.split_on_char ','
        in
        (* Conclude. *)
        if !errors <> [] then
          { warnings; response = Error (List.rev !errors) }
        else
          match decode json with
            | exception JSON.Error error ->
                {
                  warnings;
                  response =
                    Error [
                      "failed to decode Slack response: " ^ show_json_error error
                    ];
                }
            | value ->
                { warnings; response = Ok value }

type response_type =
  | Ephemeral
  | In_channel

let encode_response_type = function
  | Ephemeral -> `String "ephemeral"
  | In_channel -> `String "in_channel"

module TS =
struct
  type t = TS of string [@@unboxed]
  let encode (TS ts): JSON.u = `String ts
  let decode json = TS (JSON.as_string json)
end

module Channel_ID =
struct
  include Make_ID ()

  let encode_for_slack id =
    Printf.sprintf "<#%s>" (show id)
end

module User_ID =
struct
  include Make_ID ()

  let encode_for_slack id =
    Printf.sprintf "<@%s>" (show id)
end

module Usergroup_ID = Make_ID()

module Message_ID =
struct
  type t = Channel_ID.t * TS.t

  let encode (channel_id, ts) =
    `O [
      "channel_id", Channel_ID.encode channel_id;
      "ts", TS.encode ts;
    ]

  let decode json =
    JSON.(json |-> "channel_id" |> Channel_ID.decode),
    JSON.(json |-> "ts" |> TS.decode)
end

module Recipient =
struct
  type t =
    | Channel_name of string
    | Channel_ID of Channel_ID.t
    | User_ID of User_ID.t

  let encode = function
    | Channel_name name ->
        `O [ "channel_name", `String name ]
    | Channel_ID id ->
        `O [ "channel_id", Channel_ID.encode id ]
    | User_ID id ->
        `O [ "user_id", User_ID.encode id ]

  let decode json =
    match json |> JSON.as_object with
      | [ "channel_name", name ] ->
          Channel_name (JSON.as_string name)
      | [ "channel_id", id ] ->
          Channel_ID (Channel_ID.decode id)
      | [ "user_id", id ] ->
          User_ID (User_ID.decode id)
      | _ ->
          JSON.error json "invalid recipient"

  let parse string =
    if String.length string <= 0 then
      None
    else
      let check f continue =
        (* Not checking the first character because we already match on it below,
           and it may not obey the same rules. *)
        let exception Invalid in
        match
          for i = 1 to String.length string - 1 do
            if not (f string.[i]) then raise Invalid
          done
        with
          | exception Invalid ->
              None
          | () ->
              Some (continue ())
      in
      match string.[0] with
        | 'U' ->
            check (function 'a'..'z' | 'A'..'Z' | '0'..'9' -> true | _ -> false) @@ fun () ->
            User_ID (User_ID.parse string)
        | 'C' ->
            check (function 'a'..'z' | 'A'..'Z' | '0'..'9' -> true | _ -> false) @@ fun () ->
            Channel_ID (Channel_ID.parse string)
        | 'a'..'z' | '#' ->
            check (function 'a'..'z' | '0'..'9' | '-' | '_' -> true | _ -> false) @@ fun () ->
            Channel_name string
        | _ ->
            None

  let show = function
    | Channel_name x -> x
    | Channel_ID x -> Channel_ID.show x
    | User_ID x -> User_ID.show x

  let encode_for_post_message = function
    | Channel_name x -> `String x
    | Channel_ID x -> Channel_ID.encode x
    | User_ID x -> User_ID.encode x

  let encode_for_slack = function
    | Channel_name x -> x
    | Channel_ID x -> Channel_ID.encode_for_slack x
    | User_ID x -> User_ID.encode_for_slack x

  module Ordered =
  struct
    type nonrec t = t

    let compare (a: t) (b: t) =
      match a, b with
        | Channel_name a, Channel_name b ->
            String.compare a b
        | Channel_name _, _ ->
            -1
        | Channel_ID _, Channel_name _ ->
            1
        | Channel_ID a, Channel_ID b ->
            Channel_ID.compare a b
        | Channel_ID _, _ ->
            -1
        | User_ID _, (Channel_name _ | Channel_ID _) ->
            1
        | User_ID a, User_ID b ->
            User_ID.compare a b
  end

  module Set = Set.Make (Ordered)
end

module Rich_text =
struct
  type broadcast_range = Here | Channel | Everyone

  type date_format_item =
    | Text of string
    | Day_divider_pretty
    | Date_num
    | Date_slash
    | Date_long
    | Date_long_full
    | Date_long_pretty
    | Date
    | Date_pretty
    | Date_short
    | Date_short_pretty
    | Time
    | Time_secs
    | Ago

  type base_element =
    | Broadcast of broadcast_range
    | Color of int
    | Channel of {
        channel_id: Channel_ID.t;
        bold: bool option;
        italic: bool option;
        strike: bool option;
        highlight: bool option;
        client_highlight: bool option;
        unlink: bool option;
      }
    | Date of {
        timestamp: Time.stamp;
        format: date_format_item list;
        url: string option;
        fallback: string option;
      }
    | Emoji of { name: string; unicode: string option }
    | Link of {
        url: string;
        text: string option;
        unsafe: bool option;
        bold: bool option;
        italic: bool option;
        strike: bool option;
        code: bool option;
      }
    | Text of {
        text: string;
        bold: bool option;
        italic: bool option;
        strike: bool option;
        code: bool option;
      }
    | User of {
        user_id: User_ID.t;
        bold: bool option;
        italic: bool option;
        strike: bool option;
        highlight: bool option;
        client_highlight: bool option;
        unlink: bool option;
      }
    | Usergroup of {
        usergroup_id: Usergroup_ID.t;
        bold: bool option;
        italic: bool option;
        strike: bool option;
        highlight: bool option;
        client_highlight: bool option;
        unlink: bool option;
      }

  type element =
    | Empty
    | Seq of element list
    | Single of base_element

  type list_style = Bullet | Ordered

  type top =
    | Section of element list
    | List of {
        style: list_style;
        elements: element list list;
        indent: int option;
        offset: int option;
        border: int option;
      }
    | Preformatted of {
        elements: element list;
        border: int option;
      }
    | Quote of {
        elements: element list;
        border: int option;
      }

  type t =
    {
      elements: top list;
      block_id: string option;
    }

  let empty = Empty

  let seq l = Seq l

  let broadcast range = Single (Broadcast range)

  let color code = Single (Color code)

  let channel ?bold ?italic ?strike ?highlight ?client_highlight ?unlink channel_id =
    Single (Channel { channel_id; bold; italic; strike; highlight; client_highlight; unlink })

  let date ?url ?fallback format timestamp =
    Single (Date { timestamp; format; url; fallback })

  let emoji ?unicode name =
    Single (Emoji { unicode; name })

  let link ?text ?unsafe ?bold ?italic ?strike ?code url =
    Single (Link { url; text; unsafe; bold; italic; strike; code })

  let text ?bold ?italic ?strike ?code text =
    Single (Text { text; bold; italic; strike; code })

  let textf ?bold ?italic ?strike ?code x =
    Printf.ksprintf (text ?bold ?italic ?strike ?code) x

  let user ?bold ?italic ?strike ?highlight ?client_highlight ?unlink user_id =
    Single (User { user_id; bold; italic; strike; highlight; client_highlight; unlink })

  let usergroup ?bold ?italic ?strike ?highlight ?client_highlight ?unlink usergroup_id =
    Single
      (Usergroup { usergroup_id; bold; italic; strike; highlight; client_highlight; unlink })

  let section elements =
    Section elements

  let list ?(ordered = false) ?indent ?offset ?border elements =
    List {
      style = (if ordered then Ordered else Bullet);
      elements;
      indent;
      offset;
      border;
    }

  let preformatted ?border elements =
    Preformatted { elements; border }

  let quote ?border elements =
    Quote { elements; border }

  let make ?block_id elements =
    { elements; block_id }

  let optional name value f =
    match value with
      | None -> []
      | Some value -> [ name, f value ]

  let bool (x: bool): JSON.u = `Bool x
  let int (x: int): JSON.u = `Float (float x)
  let string (x: string): JSON.u = `String x

  let style ?bold ?italic ?strike ?code ?highlight ?client_highlight ?unlink () =
    let acc = ref [] in
    let add name = function None -> () | Some value -> acc := (name, `Bool value) :: !acc in
    add "unlink" unlink;
    add "client_highlight" client_highlight;
    add "highlight" highlight;
    add "code" code;
    add "strike" strike;
    add "italic" italic;
    add "bold" bold;
    match !acc with
      | [] ->
          []
      | fields ->
          [ "style", `O fields ]

  let encode_date_format_item: date_format_item -> string = function
    | Text s -> s
    | Day_divider_pretty -> "{day_divider_pretty}"
    | Date_num -> "{date_num}"
    | Date_slash -> "{date_slash}"
    | Date_long -> "{date_long}"
    | Date_long_full -> "{date_long_full}"
    | Date_long_pretty -> "{date_long_pretty}"
    | Date -> "{date}"
    | Date_pretty -> "{date_pretty}"
    | Date_short -> "{date_short}"
    | Date_short_pretty -> "{date_short_pretty}"
    | Time -> "{time}"
    | Time_secs -> "{time_secs}"
    | Ago -> "{ago}"

  let encode_base_element: base_element -> JSON.u = function
    | Broadcast range ->
        `O [
          "type", `String "broadcast";
          "range", `String (
            match range with
              | Here -> "here"
              | Channel -> "channel"
              | Everyone -> "everyone"
          )
        ]
    | Color value ->
        `O [ "type", `String "color"; "value", `String (Printf.sprintf "%06x" value) ]
    | Channel { channel_id; bold; italic; strike; highlight; client_highlight; unlink } ->
        `O (
          ("type", `String "channel") ::
          ("channel_id", Channel_ID.encode channel_id) ::
          style ?bold ?italic ?strike ?highlight ?client_highlight ?unlink ()
        )
    | Date { timestamp; format; url; fallback } ->
        `O (
          ("type", `String "date") ::
          ("timestamp", `Float (Time.to_unix timestamp)) ::
          ("format", `String (String.concat "" (List.map encode_date_format_item format))) ::
          optional "url" url string @
          optional "fallback" fallback string
        )
    | Emoji { name; unicode } ->
        `O (
          ("type", `String "emoji") ::
          ("name", `String name) ::
          optional "unicode" unicode string
        )
    | Link { url; text; unsafe; bold; italic; strike; code } ->
        `O (
          ("type", `String "link") ::
          ("url", `String url) ::
          optional "text" text string @
          optional "unsafe" unsafe bool @
          style ?bold ?italic ?strike ?code ()
        )
    | Text { text; bold; italic; strike; code } ->
        `O (
          ("type", `String "text") ::
          ("text", `String text) ::
          style ?bold ?italic ?strike ?code ()
        )
    | User { user_id; bold; italic; strike; highlight; client_highlight; unlink } ->
        `O (
          ("type", `String "user") ::
          ("user_id", User_ID.encode user_id) ::
          style ?bold ?italic ?strike ?highlight ?client_highlight ?unlink ()
        )
    | Usergroup
        { usergroup_id; bold; italic; strike; highlight; client_highlight; unlink } ->
        `O (
          ("type", `String "usergroup") ::
          ("usergroup_id", Usergroup_ID.encode usergroup_id) ::
          style ?bold ?italic ?strike ?highlight ?client_highlight ?unlink ()
        )

  let flatten_elements (elements: element list): base_element list =
    let rec gather acc = function
      | Empty ->
          acc
      | Seq l ->
          gather_list acc l
      | Single x ->
          x :: acc
    and gather_list acc = function
      | [] ->
          acc
      | head :: tail ->
          let acc = gather acc head in
          gather_list acc tail
    in
    gather_list [] elements |> List.rev

  let encode_elements (elements: element list): JSON.u =
    `A (elements |> flatten_elements |> List.map encode_base_element)

  let encode_section (elements: element list): JSON.u =
    `O [
      "type", `String "rich_text_section";
      "elements", encode_elements elements;
    ]

  let encode_top: top -> JSON.u = function
    | Section elements ->
        encode_section elements
    | List { style; elements; indent; offset; border } ->
        `O (
          ("type", `String "rich_text_list") ::
          (
            "style",
            (match style with Bullet -> `String "bullet" | Ordered -> `String "ordered")
          ) ::
          ("elements", `A (List.map encode_section elements)) ::
          optional "indent" indent int @
          optional "offset" offset int @
          optional "border" border int
        )
    | Preformatted { elements; border } ->
        `O (
          ("type", `String "rich_text_preformatted") ::
          ("elements", encode_elements elements) ::
          optional "border" border int
        )
    | Quote { elements; border } ->
        `O (
          ("type", `String "rich_text_quote") ::
          ("elements", encode_elements elements) ::
          optional "border" border int
        )

  let encode { elements; block_id }: JSON.u =
    `O (
      ("type", `String "rich_text") ::
      ("elements", `A (List.map encode_top elements)) ::
      (
        match block_id with
          | None -> []
          | Some block_id -> [ "block_id", `String block_id ]
      )
    )
end

module Chat =
struct
  type text =
    | Plain_text of { text: string; emoji: bool }
    | Markdown of { text: string; verbatim: bool }

  let encode_text: text -> JSON.u = function
    | Plain_text { text; emoji } ->
        `O [
          "type", `String "plain_text";
          "text", `String text;
          "emoji", `Bool emoji;
        ]
    | Markdown { text; verbatim } ->
        `O [
          "type", `String "mrkdwn";
          "text", `String text;
          "verbatim", `Bool verbatim;
        ]

  type action_element =
    | Button of {
        text: text;
        value: string;
        action_id: string;
      }
    | Users_select of {
        placeholder: string option;
        placeholder_emoji: bool;
        initial_user: User_ID.t option;
        action_id: string;
      }

  let encode_action_element = function
    | Button { text; value; action_id } ->
        `O [
          "type", `String "button";
          "text", encode_text text;
          "value", `String value;
          "action_id", `String action_id;
        ]
    | Users_select { placeholder; placeholder_emoji; initial_user; action_id } ->
        `O (
          ("type", `String "users_select") ::
          (
            match placeholder with
              | None -> []
              | Some text ->
                  [
                    "placeholder",
                    encode_text (Plain_text { text; emoji = placeholder_emoji })
                  ]
          ) @
          (
            match initial_user with
              | None -> []
              | Some x -> [ "initial_user", User_ID.encode x ]
          ) @
          [ "action_id", `String action_id ]
        )

  let plain_text_button ?(emoji = false) ?(value = "") ~action_id text =
    Button { text = Plain_text { text; emoji }; value; action_id }

  let users_select ?placeholder ?(placeholder_emoji = false) ?initial_user ~action_id () =
    Users_select { placeholder; placeholder_emoji; initial_user; action_id }

  type block =
    | Rich_text of Rich_text.t
    | Header of { text: string; emoji: bool }
    | Section of { text: text }
    | Actions of { elements: action_element list }

  let encode_block = function
    | Rich_text rich_text ->
        Rich_text.encode rich_text
    | Header { text; emoji } ->
        `O [
          "type", `String "header";
          "text", encode_text (Plain_text { text; emoji });
        ]
    | Section { text } ->
        `O [
          "type", `String "section";
          "text", encode_text text;
        ]
    | Actions { elements } ->
        `O [
          "type", `String "actions";
          "elements", `A (List.map encode_action_element elements);
        ]

  let plain_text_section ?(emoji = false) text =
    Section { text = Plain_text { text; emoji } }

  let markdown_section ?(verbatim = false) text =
    Section { text = Markdown { text; verbatim } }

  let actions elements =
    Actions { elements }

  type blocks =
    {
      fallback_text: string option;
      blocks: block list;
    }

  let markdown_blocks ?verbatim text =
    {
      fallback_text = Some text;
      blocks = [ markdown_section ?verbatim text ];
    }

  let encode_blocks { fallback_text; blocks } =
    (match fallback_text with None -> [] | Some text -> [ "text", `String text ]) @
    [ "blocks", `A (List.map encode_block blocks) ]

  type message_contents =
    | Text of string
    | Markdown of string
    | Blocks of blocks

  (* [mrkdwn] is not listed as a possible argument of [chat.update]. *)
  let encode_message_contents ~mrkdwn = function
    | Text text ->
        (if mrkdwn then [ "mrkdwn", `Bool false ] else []) @
        [ "text", `String text ]
    | Markdown text -> [
        "markdown_text", `String text;
      ]
    | Blocks blocks ->
        encode_blocks blocks

  let post_message recipient contents =
    let* response =
      HTTP.Client.post_json ()
        ~headers: [ "Authorization", "Bearer " ^ token ]
        ~url: (api_url "chat.postMessage")
        ~body: (
          `O (
            ("channel", Recipient.encode_for_post_message recipient) ::
            encode_message_contents ~mrkdwn: true contents
          )
        )
    in
    return @@ parse_response response @@ fun json ->
    JSON.(json |-> "channel" |> Channel_ID.decode),
    JSON.(json |-> "ts" |> TS.decode)

  let update (channel_id, ts) contents =
    let* response =
      HTTP.Client.post_json ()
        ~headers: [ "Authorization", "Bearer " ^ token ]
        ~url: (api_url "chat.update")
        ~body: (
          `O (
            ("channel", Channel_ID.encode channel_id) ::
            ("ts", TS.encode ts) ::
            encode_message_contents ~mrkdwn: true contents
          )
        )
    in
    return @@ parse_response response @@ fun _json ->
    ()
end

let decode_x_www_form_urlencoded string =
  let decode_plus_pct string =
    string
    |> String.map (function '+' -> ' ' | c -> c)
    |> Uri.pct_decode
  in
  Fun.flip List.map (String.split_on_char '&' string) @@ fun entry ->
  match String.index_opt entry '=' with
    | None ->
        decode_plus_pct entry, ""
    | Some index ->
        decode_plus_pct (String.sub entry 0 index),
        decode_plus_pct (String.sub entry (index + 1) (String.length entry - index - 1))

module Interactivity =
struct

  type user =
    {
      user_id: User_ID.t;
      username: string;
      name: string;
      team_id: string;
    }

  let decode_user json =
    {
      user_id = JSON.(json |-> "id" |> User_ID.decode);
      username = JSON.(json |-> "username" |> as_string);
      name = JSON.(json |-> "name" |> as_string);
      team_id = JSON.(json |-> "team_id" |> as_string);
    }

  type channel =
    {
      channel_id: Channel_ID.t;
      name: string;
    }

  let decode_channel json =
    {
      channel_id = JSON.(json |-> "id" |> Channel_ID.decode);
      name = JSON.(json |-> "name" |> as_string);
    }

  type action =
    | Button of {
        action_id: string;
        value: string;
      }
    | Users_select of {
        action_id: string;
        selected_user: User_ID.t;
      }

  let decode_action json =
    match JSON.(json |-> "type" |> as_string) with
      | "button" ->
          Button {
            action_id = JSON.(json |-> "action_id" |> as_string);
            value = JSON.(json |-> "value" |> as_string);
          }
      | "users_select" ->
          Users_select {
            action_id = JSON.(json |-> "action_id" |> as_string);
            selected_user = JSON.(json |-> "selected_user" |> User_ID.decode);
          }
      | typ ->
          JSON.error json "unsupported type: %S" typ

  let action_id = function
    | Button { action_id; _ }
    | Users_select { action_id; _ } -> action_id

  type response_url = Response_URL of string [@@unboxed]

  type payload =
    {
      type_: string;
      user: user;
      api_app_id: string;
      token: string;
      channel: channel option;
      actions: action list;
      response_url: response_url option;
    }

  let decode_payload json =
    {
      type_ = JSON.(json |-> "type" |> as_string);
      user = JSON.(json |-> "user" |> decode_user);
      api_app_id = JSON.(json |-> "api_app_id" |> as_string);
      token = JSON.(json |-> "token" |> as_string);
      channel = JSON.(json |-> "channel" |> as_opt |> Option.map decode_channel);
      actions = (
        match JSON.(json |-> "actions" |> as_opt) with
          | None -> []
          | Some json -> json |> JSON.as_list |> List.map decode_action
      );
      response_url =
        JSON.(
          json |-> "response_url" |> as_opt
          |> Option.map (fun x -> Response_URL (as_string x))
        );
    }

  let decode_body body =
    let values = decode_x_www_form_urlencoded body in
    match List.assoc_opt "payload" values with
      | None ->
          Error "no payload"
      | Some value ->
          match JSON.parse ~origin: "payload" value with
            | exception JSON.Error _ ->
                Error "payload is not valid JSON"
            | json ->
                Ok (decode_payload json)

  let respond ?(replace_original = false) ?(response_type = Ephemeral)
      (Response_URL response_url) blocks =
    let body: JSON.u =
      `O (
        ("replace_original", `Bool replace_original) ::
        ("response_type", encode_response_type response_type) ::
        Chat.encode_blocks blocks
      )
    in
    let* response =
      HTTP.Client.post_json ~url: response_url ~body ()
    in
    return (parse_response response (fun _ -> ()))

end

module Slash =
struct
  type command =
    {
      token: string;
      channel_id: Channel_ID.t option;
      channel_name: string option;
      user_id: User_ID.t;
      command: string;
      text: string;
      api_app_id: string;
    }

  let decode_body body =
    let values = decode_x_www_form_urlencoded body in
    let get_opt key = List.assoc_opt key values in
    let exception Missing of string in
    let get key =
      match get_opt key with
        | None -> raise (Missing key)
        | Some value -> value
    in
    try
      `ok {
        token = get "token";
        channel_id = get_opt "channel_id" |> Option.map Channel_ID.parse;
        channel_name = get_opt "channel_name";
        user_id = get "user_id" |> User_ID.parse;
        command = get "command";
        text = get "text";
        api_app_id = get "api_app_id";
      }
    with Missing key ->
      `missing_key key

  (* For now we only support blocks, because the documentation is not very clear.
     Ideally we would reuse type [message_contents],
     but the only clear examples in the documentation use either
     a single ["text"] field, or ["blocks"]; no ["mrkdwn"], no ["markdown_text"]. *)
  let response ?(response_type = Ephemeral) (blocks: Chat.blocks): JSON.u =
    `O (
      ("response_type", encode_response_type response_type) ::
      Chat.encode_blocks blocks
    )

  let rich_text_response ?response_type ?fallback_text rich_text =
    response ?response_type
      { fallback_text; blocks = [ Rich_text (Rich_text.make rich_text) ] }

  let markdown_response ?response_type ?verbatim text =
    response ?response_type (Chat.markdown_blocks ?verbatim text)
end

module Simple_blocks =
struct
  let paragraph text = Chat.plain_text_section text
  let rich_paragraph l = Chat.Rich_text (Rich_text.make [ Rich_text.section l ])
  let header text = Chat.Header { text; emoji = true }
  let list l = Chat.Rich_text (Rich_text.make [ Rich_text.list l ])
  let text x = Rich_text.text x
  let textf x = Printf.ksprintf text x
  let emoji x = Rich_text.emoji x
  let italic x = Rich_text.text x ~italic: true
  let italicf x = Printf.ksprintf italic x
  let bold x = Rich_text.text x ~bold: true
  let boldf x = Printf.ksprintf bold x
  let code x = Rich_text.text x ~code: true
  let codef x = Printf.ksprintf code x
  let channel x = Rich_text.channel x
  let user x = Rich_text.user x
end

let hmac_sha256_hex ~secret plaintext =
  let binary = Cryptokit.hash_string (Cryptokit.MAC.hmac_sha256 secret) plaintext in
  Cryptokit.transform_string (Cryptokit.Hexa.encode ()) binary

(* https://docs.slack.dev/authentication/verifying-requests-from-slack/ *)
let verify_request (request: HTTP.Server.request) =
  let now = Time.now () in
  let get_mandatory_header name continue =
    let lc_name = String.lowercase_ascii name in
    match
      List.filter' request.headers @@ fun (name, _value) ->
      String.lowercase_ascii name = lc_name
    with
      | [] ->
          Error (`missing_header name)
      | _ :: _ :: _ ->
          Error (`multiple_header name)
      | [ _, value ] ->
          continue value
  in
  let check_timestamp continue =
    get_mandatory_header "X-Slack-Request-Timestamp" @@ fun slack_request_timestamp_string ->
    match float_of_string_opt slack_request_timestamp_string with
      | None ->
          Error (`invalid_header "X-Slack-Request-Timestamp")
      | Some slack_request_timestamp ->
          let slack_request_timestamp = Time.from_unix slack_request_timestamp in
          let Time.Seconds diff = Time.Math.(slack_request_timestamp - now) in
          if abs_float diff > 5. *. 60. then
            Error `request_was_not_made_recently
          else
            continue slack_request_timestamp_string
  in
  check_timestamp @@ fun timestamp ->
  get_mandatory_header "X-Slack-Signature" @@ fun slack_signature ->
  match signing_secret with
    | None ->
        Error `signing_secret_is_not_configured
    | Some signing_secret ->
        match request.body with
          | No_content_length ->
              Error (`missing_header "Content-Length")
          | Too_large _ ->
              Error (`invalid_header "Content-Length")
          | Body body ->
              (* TODO: extract version number from [slack_signature] probably?
                 Not very precisily documented though... *)
              let version_number = "v0" in
              let plaintext = version_number ^ ":" ^ timestamp ^ ":" ^ body in
              let hashed = hmac_sha256_hex ~secret: signing_secret plaintext in
              let expected_signature = version_number ^ "=" ^ hashed in
              if slack_signature = expected_signature then
                Ok ()
              else
                Error `bad_signature
