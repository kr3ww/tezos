open Misc

module API_token =
struct
  include Make_ID()

  let generate () =
    match Cryptokit.Random.(string secure_rng 32) with
      | exception Cryptokit.Error _ ->
          None
      | binary ->
          Some (
            binary
            |> Cryptokit.transform_string (Cryptokit.Hexa.encode ())
            |> parse
          )
end

module Alert_ID = Make_ID()

type alert_config =
  {
    send_to: Slack.Recipient.Set.t;
    cooldown: Time.seconds;
  }

type metadata =
  {
    timestamp: Time.stamp;
    user: Slack.User_ID.t;
  }

type config =
  {
    api_tokens: metadata API_token.Map.t;
    alerts: alert_config Alert_ID.Map.t;
  }

type via = Slack | GitLab | Alertmanager | API

type recommendation =
  {
    timestamp: Time.stamp;
    recommender: Slack.User_ID.t;
    recommendee: Slack.User_ID.t;
    message_id: Slack.Message_ID.t;
  }

type outgoing_alert =
  {
    timestamp: Time.stamp;
    sender: Slack.User_ID.t;
    via: via;
    text: Message.t;
    messages: Slack.Message_ID.t list;
    recommendations: recommendation list;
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

let encode_metadata { timestamp; user }: JSON.u =
  `O [
    "timestamp", Time.encode_stamp timestamp;
    "user", Slack.User_ID.encode user;
  ]

let decode_metadata json =
  {
    timestamp = JSON.(json |-> "timestamp" |> Time.decode_stamp);
    user = JSON.(json |-> "user" |> Slack.User_ID.decode);
  }

let encode_config { api_tokens; alerts }: JSON.u =
  `O [
    "api_tokens", API_token.Map.encode encode_metadata api_tokens;
    "alerts", Alert_ID.Map.encode encode_alert_config alerts;
  ]

let decode_config json =
  {
    api_tokens = JSON.(json |-> "api_tokens" |> API_token.Map.decode decode_metadata);
    alerts = JSON.(json |-> "alerts" |> Alert_ID.Map.decode decode_alert_config);
  }

let encode_via: via -> JSON.u = function
  | Slack -> `String "slack"
  | GitLab -> `String "gitlab"
  | Alertmanager -> `String "alertmanager"
  | API -> `String "api"

let decode_via (json: JSON.t): via =
  match JSON.as_string json with
    | "slack" -> Slack
    | "gitlab" -> GitLab
    | "alertmanager" -> Alertmanager
    | "api" -> API
    | _ -> JSON.error json "invalid via"

let encode_recommendation { timestamp; recommender; recommendee; message_id }: JSON.u =
  `O [
    "timestamp", Time.encode_stamp timestamp;
    "recommender", Slack.User_ID.encode recommender;
    "recommendee", Slack.User_ID.encode recommendee;
    "message_id", Slack.Message_ID.encode message_id;
  ]

let decode_recommendation (json: JSON.t) =
  {
    timestamp = JSON.(json |-> "timestamp" |> Time.decode_stamp);
    recommender = JSON.(json |-> "recommender" |> Slack.User_ID.decode);
    recommendee = JSON.(json |-> "recommendee" |> Slack.User_ID.decode);
    message_id = JSON.(json |-> "message_id" |> Slack.Message_ID.decode);
  }

let encode_outgoing_alert
    { timestamp; sender; via; text; messages; recommendations; assignees; fixed_by }: JSON.u =
  `O [
    "timestamp", Time.encode_stamp timestamp;
    "sender", Slack.User_ID.encode sender;
    "via", encode_via via;
    "text", Message.encode text;
    "messages", `A (List.map Slack.Message_ID.encode messages);
    "recommendation", `A (List.map encode_recommendation recommendations);
    "assignees", Slack.User_ID.Map.encode encode_metadata assignees;
    "fixed_by", Slack.User_ID.Map.encode encode_metadata fixed_by;
  ]

let decode_outgoing_alert json =
  {
    timestamp = JSON.(json |-> "timestamp" |> Time.decode_stamp);
    sender = JSON.(json |-> "sender" |> Slack.User_ID.decode);
    via = JSON.(json |-> "via" |> decode_via);
    text = JSON.(json |-> "text" |> Message.decode);
    messages = JSON.(json |-> "messages" |> as_list |> List.map Slack.Message_ID.decode);
    recommendations =
      JSON.(json |-> "recommendations" |> as_list |> List.map decode_recommendation);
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
    api_tokens = API_token.Map.empty;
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
  if not (Sys.file_exists storage_path) then
    `file_not_found storage_path
  else
    try
      let { config; state = state' } = decode (JSON.parse_file storage_path) in
      state.config <- config;
      state.state <- state';
      `ok
    with JSON.Error error ->
      `failed (show_json_error error)

(********************************** LOGIC *************************************)

module Recommendation =
struct
  type t = recommendation
  let timestamp (recommendation: t) = recommendation.timestamp
  let recommender (recommendation: t) = recommendation.recommender
  let recommendee (recommendation: t) = recommendation.recommendee
  let message_id (recommendation: t) = recommendation.message_id
end

module Outgoing_alert =
struct
  type t = outgoing_alert
  let timestamp alert = alert.timestamp
  let sender alert = alert.sender
  let via alert = alert.via
  let text alert = alert.text
  let messages alert = alert.messages
  let recommendations alert = alert.recommendations

  let assignees alert =
    List.sort' (Slack.User_ID.Map.bindings alert.assignees) @@ fun (_, a) (_, b) ->
    Time.compare_stamp a.timestamp b.timestamp

  let last_assignee alert =
    match List.rev (assignees alert) with
      | [] -> None
      | (user, _) :: _ -> Some user

  let fixed_by alert =
    List.sort' (Slack.User_ID.Map.bindings alert.fixed_by) @@ fun (_, a) (_, b) ->
    Time.compare_stamp a.timestamp b.timestamp

  let is_fixed alert =
    not (Slack.User_ID.Map.is_empty alert.fixed_by)
end

let generate_api_token user =
  match API_token.generate () with
    | None ->
        None
    | Some token ->
        state.config <- {
          state.config with
            api_tokens =
              API_token.Map.add token { timestamp = Time.now (); user }
                state.config.api_tokens;
        };
        Some token

let delete_api_token token =
  state.config <- {
    state.config with
      api_tokens = API_token.Map.remove token state.config.api_tokens;
  }

let get_api_token_user token =
  Option.map' (API_token.Map.find_opt token state.config.api_tokens) @@ fun token ->
  token.user

let get_user_api_tokens user_id =
  let tokens = ref [] in
  (
    API_token.Map.iter' state.config.api_tokens @@ fun token { user; _ } ->
    if Slack.User_ID.equal user user_id then
      tokens := token :: !tokens
  );
  !tokens

let configure_alert alert_id alert_config =
  state.config <- {
    state.config with
      alerts = Alert_ID.Map.add alert_id alert_config state.config.alerts
  }

let delete_alert alert_id =
  state.config <- {
    state.config with
      alerts = Alert_ID.Map.remove alert_id state.config.alerts
  };
  state.state <- {
    state.state with
      last_sent = Alert_ID.Map.remove alert_id state.state.last_sent
  }

let is_alert_configured alert_id =
  Alert_ID.Map.mem alert_id state.config.alerts

let get_alert_configuration alert_id =
  Alert_ID.Map.find_opt alert_id state.config.alerts

let get_configured_alerts () =
  Alert_ID.Map.bindings state.config.alerts

let get_last_outgoing_alert alert_id =
  Alert_ID.Map.find_opt alert_id state.state.last_sent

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
  | Alert_ID_matches_glob of string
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
    | Alert_ID_matches_glob pattern ->
        let rex = Re.Glob.glob ~anchored: true ~pathname: false ~period: false pattern in
        let rex = Re.compile rex in
        Re.execp rex (Alert_ID.show alert_id)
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

let get_alerts ?(filter = True) ~limit () =
  Alert_ID.Map.bindings state.config.alerts
  |> List.map (
    fun (alert_id, alert_config) ->
      alert_id, alert_config, get_last_outgoing_alert alert_id
  )
  |> List.filter (matches_filter filter)
  |> List.limit limit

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
  |> List.limit limit

let alert alert_id ~sender ~via ~text =
  match Alert_ID.Map.find_opt alert_id state.config.alerts with
    | None ->
        `no_such_alert
    | Some { send_to; _ } when Slack.Recipient.Set.is_empty send_to ->
        `alert_is_disabled
    | Some { send_to; cooldown } ->
        let now = Time.now () in
        let last_sent = Alert_ID.Map.find_opt alert_id state.state.last_sent in
        let can_send, already_sent_messages =
          match last_sent with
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
              via;
              text;
              messages = [];
              recommendations = [];
              assignees = Slack.User_ID.Map.empty;
              fixed_by = Slack.User_ID.Map.empty;
            }
          in
          state.state <- {
            state.state with
              last_sent = Alert_ID.Map.add alert_id outgoing_alert state.state.last_sent
          };
          `send_to (last_sent, outgoing_alert, Slack.Recipient.Set.to_list send_to)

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
  match Alert_ID.Map.find_opt alert_id state.config.alerts with
    | None ->
        `no_such_alert
    | Some _alert_config ->
        match Alert_ID.Map.find_opt alert_id state.state.last_sent with
          | None ->
              `no_such_alert
          | Some alert ->
              if not (Slack.User_ID.Map.is_empty alert.fixed_by) then
                `already_fixed
              else
                match Slack.User_ID.Map.find_opt assignee alert.assignees with
                  | Some _ ->
                      `already_assigned
                  | None ->
                      let now = Time.now () in
                      let alert =
                        {
                          alert with
                            assignees =
                              Slack.User_ID.Map.add assignee
                                { timestamp = now; user = triggered_by }
                                alert.assignees
                        }
                      in
                      state.state <- {
                        state.state with
                          last_sent =
                            Alert_ID.Map.add alert_id
                              alert
                              state.state.last_sent
                      };
                      if Slack.User_ID.equal triggered_by assignee then
                        `ok_self
                      else
                        `ok_recommend alert

let add_recommendation alert_id ~recommender ~recommendee message_id =
  match Alert_ID.Map.find_opt alert_id state.state.last_sent with
    | None ->
        `no_such_alert
    | Some outgoing_alert ->
        let recommendation =
          {
            timestamp = Time.now ();
            recommender;
            recommendee;
            message_id;
          }
        in
        let outgoing_alert =
          {
            outgoing_alert with
              recommendations = recommendation :: outgoing_alert.recommendations
          }
        in
        state.state <- {
          state.state with
            last_sent = Alert_ID.Map.add alert_id outgoing_alert state.state.last_sent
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
                            Slack.User_ID.Map.add fixed_by
                              { timestamp = now; user = triggered_by }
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
