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
                      "failed to decode Slack response: " ^ JSON.show_error error
                    ];
                }
            | value ->
                { warnings; response = Ok value }

module TS =
struct
  type t = TS of string [@@unboxed]
  let encode (TS ts): JSON.u = `String ts
  let decode json = TS (JSON.as_string json)
end

module Channel_ID = Make_ID()
module User_ID = Make_ID()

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
    | Section of { text: text }
    | Actions of { elements: action_element list }

  let encode_block = function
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

  let markdown_section ?(verbatim = false) text =
    Section { text = Markdown { text; verbatim } }

  let actions elements =
    Actions { elements }

  type message_contents =
    | Text of string
    | Markdown of string
    | Blocks of {
        fallback_text: string option;
        blocks: block list;
      }

  (* [mrkdwn] is not listed as a possible argument of [chat.update]. *)
  let encode_message_contents ~mrkdwn = function
    | Text text ->
        (if mrkdwn then [ "mrkdwn", `Bool false ] else []) @
        [ "text", `String text ]
    | Markdown text -> [
        "markdown_text", `String text;
      ]
    | Blocks { fallback_text; blocks } ->
        (match fallback_text with None -> [] | Some text -> [ "text", `String text ]) @
        [ "blocks", `A (List.map encode_block blocks) ]

  type recipient =
    | Channel_name of string
    | Channel_ID of Channel_ID.t
    | User_ID of User_ID.t

  let encode_recipient = function
    | Channel_name x -> `String x
    | Channel_ID x -> Channel_ID.encode x
    | User_ID x -> User_ID.encode x

  let post_message recipient contents =
    let* response =
      HTTP.Client.post_json ()
        ~headers: [ "Authorization", "Bearer " ^ token ]
        ~url: (api_url "chat.postMessage")
        ~body: (
          `O (
            ("channel", encode_recipient recipient) ::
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

  type payload =
    {
      type_: string;
      user: user;
      api_app_id: string;
      token: string;
      channel: channel option;
      actions: action list;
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
end
