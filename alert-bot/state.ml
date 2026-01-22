open Misc

module Alert_ID = Make_ID()

type alert_config =
  {
    send_to: Slack.Recipient.Set.t;
    cooldown: Time.seconds;
  }

type config =
  {
    alerts: alert_config Alert_ID.Map.t;
  }

type metadata =
  {
    timestamp: Time.stamp;
    triggered_by: Slack.User_ID.t;
  }

type outgoing_alert =
  {
    timestamp: Time.stamp;
    sender: string;
    text: string;
    messages: Slack.Message_ID.t list;
    assignees: metadata Slack.User_ID.Map.t;
    fixed_by: metadata Slack.User_ID.Map.t;
  }

type state =
  {
    last_sent: outgoing_alert Alert_ID.Map.t;
    known_usernames: string Slack.User_ID.Map.t;
  }

type t =
  {
    mutable config: config;
    mutable state: state;
  }

(******************************* JSON CODECS **********************************)

let encode_alert_config { send_to; cooldown }: JSON.u =
  `O [
    "send_to", `A (List.map Slack.Recipient.encode (Slack.Recipient.Set.elements send_to));
    "cooldown", Time.encode_seconds cooldown;
  ]

let decode_alert_config json =
  {
    send_to =
      JSON.(
        json |-> "send_to" |> as_list
        |> List.map Slack.Recipient.decode
        |> Slack.Recipient.Set.of_list
      );
    cooldown = JSON.(json |-> "cooldown" |> Time.decode_seconds);
  }

let encode_config { alerts }: JSON.u =
  `O [
    "alerts", Alert_ID.Map.encode encode_alert_config alerts;
  ]

let decode_config json =
  {
    alerts = JSON.(json |-> "alerts" |> Alert_ID.Map.decode decode_alert_config);
  }

let encode_metadata { timestamp; triggered_by }: JSON.u =
  `O [
    "timestamp", Time.encode_stamp timestamp;
    "triggered_by", Slack.User_ID.encode triggered_by;
  ]

let decode_metadata json =
  {
    timestamp = JSON.(json |-> "timestamp" |> Time.decode_stamp);
    triggered_by = JSON.(json |-> "triggered_by" |> Slack.User_ID.decode);
  }

let encode_outgoing_alert { timestamp; sender; text; messages; assignees; fixed_by }: JSON.u =
  `O [
    "timestamp", Time.encode_stamp timestamp;
    "sender", `String sender;
    "text", `String text;
    "messages", `A (List.map Slack.Message_ID.encode messages);
    "assignees", Slack.User_ID.Map.encode encode_metadata assignees;
    "fixed_by", Slack.User_ID.Map.encode encode_metadata fixed_by;
  ]

let decode_outgoing_alert json =
  {
    timestamp = JSON.(json |-> "timestamp" |> Time.decode_stamp);
    sender = JSON.(json |-> "sender" |> as_string);
    text = JSON.(json |-> "text" |> as_string);
    messages = JSON.(json |-> "messages" |> as_list |> List.map Slack.Message_ID.decode);
    assignees = JSON.(json |-> "assignees" |> Slack.User_ID.Map.decode decode_metadata);
    fixed_by = JSON.(json |-> "fixed_by" |> Slack.User_ID.Map.decode decode_metadata);
  }

let encode_state { last_sent; known_usernames }: JSON.u =
  `O [
    "last_sent", Alert_ID.Map.encode encode_outgoing_alert last_sent;
    "known_usernames", Slack.User_ID.Map.encode encode_string known_usernames;
  ]

let decode_state json =
  {
    last_sent = JSON.(json |-> "last_sent" |> Alert_ID.Map.decode decode_outgoing_alert);
    known_usernames =
      JSON.(json |-> "known_usernames" |> Slack.User_ID.Map.decode JSON.as_string);
  }

let encode { config; state }: JSON.u =
  `O [
    "config", encode_config config;
    "state", encode_state state;
  ]

let decode json: t =
  {
    config = JSON.(json |-> "config" |> decode_config);
    state = JSON.(json |-> "state" |> decode_state);
  }

(****************************** INITIAL STATE *********************************)

let empty_config =
  {
    alerts = Alert_ID.Map.empty;
  }

let empty_state =
  {
    last_sent = Alert_ID.Map.empty;
    known_usernames = Slack.User_ID.Map.empty;
  }

let state =
  {
    config = empty_config;
    state = empty_state;
  }

(********************************* STORAGE ************************************)

let storage_path =
  Clap.default_string
    ~long: "storage"
    "alert-bot-state.json"

let save () =
  try
    JSON.encode_to_file_u storage_path (encode state);
    `ok
  with Sys_error error ->
    `failed error

let load () =
  try
    let { config; state = state' } = decode (JSON.parse_file storage_path) in
    state.config <- config;
    state.state <- state';
    `ok
  with JSON.Error error ->
    `failed (JSON.show_error error)

(********************************** LOGIC *************************************)

module Outgoing_alert =
struct
  type t = outgoing_alert
  let timestamp alert = alert.timestamp
  let sender alert = alert.sender
  let text alert = alert.text
  let messages alert = alert.messages

  let assignees alert =
    List.sort' (Slack.User_ID.Map.bindings alert.assignees) @@ fun (_, a) (_, b) ->
    Time.compare_stamp a.timestamp b.timestamp

  let fixed_by alert =
    List.sort' (Slack.User_ID.Map.bindings alert.fixed_by) @@ fun (_, a) (_, b) ->
    Time.compare_stamp a.timestamp b.timestamp

  let last_assignee alert =
    match List.rev (assignees alert) with
      | [] -> None
      | (user, _) :: _ -> Some user
end

let configure_alert alert_id alert_config =
  state.config <- { alerts = Alert_ID.Map.add alert_id alert_config state.config.alerts }

let is_alert_configured alert_id =
  Alert_ID.Map.mem alert_id state.config.alerts

let get_alert_configuration alert_id =
  Alert_ID.Map.find_opt alert_id state.config.alerts

let get_configured_alerts () =
  Alert_ID.Map.bindings state.config.alerts

let get_last_outgoing_alert alert_id = Alert_ID.Map.find_opt alert_id state.state.last_sent

let get_all_last_outgoing_alerts () =
  Alert_ID.Map.bindings state.state.last_sent

let get_silenced_until alert_id =
  match Alert_ID.Map.find_opt alert_id state.config.alerts with
    | None ->
        None
    | Some { cooldown; _ } ->
        match Alert_ID.Map.find_opt alert_id state.state.last_sent with
          | None ->
              None
          | Some { fixed_by; _ } when not (Slack.User_ID.Map.is_empty fixed_by) ->
              None
          | Some { timestamp; _ } ->
              let silenced_until = Time.Math.(timestamp + cooldown) in
              if Time.Math.(Time.now () < silenced_until) then
                Some silenced_until
              else
                None

type filter =
  | Has_alert_ID of Alert_ID.t
  | Has_recipient of Slack.Recipient.t
  | Silenced
  | Fixed
  | Fixed_by of Slack.User_ID.t
  | Assigned
  | Assigned_to of Slack.User_ID.t
  | True
  | False
  | Not of filter
  | And of filter * filter
  | Or of filter * filter

let rec matches_filter filter ((alert_id, alert_config, last_outgoing) as alert) =
  match filter with
    | Has_alert_ID id ->
        Alert_ID.equal alert_id id
    | Has_recipient recipient ->
        Slack.Recipient.Set.mem recipient alert_config.send_to
    | Silenced -> (
        match get_silenced_until alert_id with
          | None ->
              false
          | Some _ ->
              true
      )
    | Fixed -> (
        match last_outgoing with
          | None ->
              false
          | Some outgoing ->
              not (Slack.User_ID.Map.is_empty outgoing.fixed_by)
      )
    | Fixed_by user_id -> (
        match last_outgoing with
          | None ->
              false
          | Some outgoing ->
              Slack.User_ID.Map.mem user_id outgoing.fixed_by
      )
    | Assigned -> (
        match last_outgoing with
          | None ->
              false
          | Some outgoing ->
              not (Slack.User_ID.Map.is_empty outgoing.assignees)
      )
    | Assigned_to user_id -> (
        match last_outgoing with
          | None ->
              false
          | Some outgoing ->
              Slack.User_ID.Map.mem user_id outgoing.assignees
      )
    | True ->
        true
    | False ->
        false
    | Not a ->
        not (matches_filter a alert)
    | And (a, b) ->
        matches_filter a alert && matches_filter b alert
    | Or (a, b) ->
        matches_filter a alert || matches_filter b alert

(* Same as [List.take] but also returns whether there is more. *)
let apply_limit limit list =
  let rec take acc n l =
    if n <= 0 then
      List.rev acc, not (List.is_empty l)
    else
      match l with
        | [] ->
            list, false
        | head :: tail ->
            take (head :: acc) (n - 1) tail
  in
  take [] limit list

let get_alerts ?(filter = True) ~limit () =
  Alert_ID.Map.bindings state.config.alerts
  |> List.map (
    fun (alert_id, alert_config) ->
      alert_id, alert_config, get_last_outgoing_alert alert_id
  )
  |> List.filter (matches_filter filter)
  |> apply_limit limit

let get_outgoing_alerts ?(filter = True) ~limit () =
  Alert_ID.Map.bindings state.config.alerts
  |> List.map (
    fun (alert_id, alert_config) ->
      alert_id, alert_config, get_last_outgoing_alert alert_id
  )
  |> List.filter (matches_filter filter)
  |> List.filter_map (
    fun (alert_id, alert_config, last_outgoing) ->
      match last_outgoing with
        | None ->
            None
        | Some last_outgoing ->
            Some (alert_id, alert_config, last_outgoing)
  )
  |> apply_limit limit

let alert alert_id ~sender ~text =
  match Alert_ID.Map.find_opt alert_id state.config.alerts with
    | None ->
        `no_such_alert
    | Some { send_to; _ } when Slack.Recipient.Set.is_empty send_to ->
        `alert_is_disabled
    | Some { send_to; cooldown } ->
        let now = Time.now () in
        let can_send, already_sent_messages =
          match Alert_ID.Map.find_opt alert_id state.state.last_sent with
            | None ->
                true, []
            | Some last_sent ->
                if Slack.User_ID.Map.is_empty last_sent.fixed_by then
                  Time.Math.(now >= last_sent.timestamp + cooldown),
                  last_sent.messages
                else
                  true, []
        in
        if not can_send then
          `rate_limited already_sent_messages
        else
          let outgoing_alert =
            {
              timestamp = now;
              sender;
              text;
              messages = [];
              assignees = Slack.User_ID.Map.empty;
              fixed_by = Slack.User_ID.Map.empty;
            }
          in
          state.state <- {
            state.state with
              last_sent = Alert_ID.Map.add alert_id outgoing_alert state.state.last_sent
          };
          `send_to (outgoing_alert, Slack.Recipient.Set.to_list send_to)

let add_message alert_id message_id =
  match Alert_ID.Map.find_opt alert_id state.state.last_sent with
    | None ->
        `no_such_alert
    | Some alert ->
        state.state <- {
          state.state with
            last_sent =
              Alert_ID.Map.add alert_id
                { alert with messages = message_id :: alert.messages }
                state.state.last_sent
        };
        `ok

let add_assignee alert_id ~triggered_by ~assignee =
  match Alert_ID.Map.find_opt alert_id state.state.last_sent with
    | None ->
        `no_such_alert
    | Some alert ->
        match Slack.User_ID.Map.find_opt assignee alert.assignees with
          | Some _ ->
              `already_assigned
          | None ->
              let now = Time.now () in
              state.state <- {
                state.state with
                  last_sent =
                    Alert_ID.Map.add alert_id
                      {
                        alert with
                          assignees =
                            Slack.User_ID.Map.add assignee { timestamp = now; triggered_by }
                              alert.assignees
                      }
                      state.state.last_sent
              };
              `ok

let mark_as_fixed alert_id ~triggered_by ~fixed_by =
  match Alert_ID.Map.find_opt alert_id state.state.last_sent with
    | None ->
        `no_such_alert
    | Some alert ->
        match Slack.User_ID.Map.find_opt fixed_by alert.fixed_by with
          | Some _ ->
              `already_fixed
          | None ->
              let now = Time.now () in
              state.state <- {
                state.state with
                  last_sent =
                    Alert_ID.Map.add alert_id
                      {
                        alert with
                          fixed_by =
                            Slack.User_ID.Map.add fixed_by { timestamp = now; triggered_by }
                              alert.fixed_by
                      }
                      state.state.last_sent
              };
              `ok

let set_username user_id username =
  state.state <- {
    state.state with
      known_usernames = Slack.User_ID.Map.add user_id username state.state.known_usernames;
  }
