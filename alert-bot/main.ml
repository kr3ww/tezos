open Misc

let body_as_json body =
  match JSON.parse ~origin: "" body with
    | exception JSON.Error _ ->
        `String body
    | json ->
        JSON.unannotate json

let () =
  (* This is dangerous because body could contain sensitive data.
     Hopefully, sensitive data is in the headers instead; we don't log headers. *)
  if Log.verbose then (
    (
      HTTP.Client.on_request @@ fun { url; verb; headers = _; body } ->
      Log.debug "send HTTP request" [ "url", S url; "verb", S (HTTP.show_verb verb) ]
        ?extra: (
          match body with
            | "" -> None
            | _ -> Some (body_as_json body)
        )
    );
    (
      HTTP.Client.on_response @@ fun { code; status = _; headers = _; body } ->
      Log.debug "receive HTTP response" [ "code", I code ]
        ~extra: (body_as_json body)
    )
  )

let respond_ok json =
  HTTP.Server.respond_json json

let respond_error code error fields =
  HTTP.Server.respond_json_exn ~code (`O (("error", `String error) :: fields))

let parse_json_content request decode =
  try
    HTTP.Server.parse_json_content request decode
  with Failure error ->
    respond_error 400 error []

let check_slack_response ~cid (response: _ Slack.response) =
  (
    Fun.flip List.iter response.warnings @@ fun warning ->
    Log.warn "slack warning" [ "cid", I cid; "warning", S warning ]
  );
  match response.response with
    | Error [] ->
        Log.error "slack error" [ "cid", I cid ];
        respond_error 500 "internal server error" []
    | Error errors ->
        (
          Fun.flip List.iter errors @@ fun error ->
          Log.error "slack error" [ "cid", I cid; "error", S error ]
        );
        respond_error 500 "internal server error" []
    | Ok x ->
        x

let comma_and list =
  match List.rev list with
    | [] ->
        ""
    | [ solo ] ->
        solo
    | last :: penultimate :: firsts_rev ->
        String.concat ", " (List.rev_append firsts_rev [ penultimate ^ " and " ^ last ])

let make_slack_alert_message (alert_id: State.Alert_ID.t) (alert: State.Outgoing_alert.t) =
  let fixed_by =
    State.Outgoing_alert.fixed_by alert
    |> List.map fst
    |> List.map Slack.User_ID.show
    |> List.map (Printf.sprintf "<@%s>")
  in
  let text = State.Outgoing_alert.text alert in
  let announcement = sf "*Alert* (_%s_): %s" (State.Alert_ID.show alert_id) text in
  Slack.Chat.Blocks {
    fallback_text = Some text;
    blocks = [
      Slack.Chat.markdown_section announcement;
      (
        match fixed_by with
          | [] ->
              Slack.Chat.actions [
                Slack.Chat.plain_text_button "Mark as Fixed"
                  ~value: (State.Alert_ID.show alert_id)
                  ~action_id: "mark_as_fixed";
                Slack.Chat.users_select ()
                  ~placeholder: "Select assignee"
                  ~action_id: ("assign|" ^ State.Alert_ID.show alert_id)
                  ?initial_user: (State.Outgoing_alert.last_assignee alert)
              ]
          | _ :: _ ->
              (* Slack needs a space before the dot to detect the username correctly.
                 Not before commas though. *)
              Slack.Chat.markdown_section
                (":large_green_circle: Marked as fixed by " ^ comma_and fixed_by ^ " .")
      );
    ];
  }

let update_slack_messages ~cid alert_id =
  match State.get_last_outgoing_alert alert_id with
    | None ->
        Log.warn "cannot update slack messages: no such alert"
          [ "cid", I cid; "alert_id", S (State.Alert_ID.show alert_id) ];
        unit
    | Some alert ->
        let message_contents = make_slack_alert_message alert_id alert in
        Fun.flip Lwt_list.iter_s (State.Outgoing_alert.messages alert) @@ fun message_id ->
        let* response = Slack.Chat.update message_id message_contents in
        check_slack_response ~cid response;
        unit

let catch_errors cid f =
  Lwt.catch f @@ fun exn ->
  (
    match exn with
      | HTTP.Server.Respond _ ->
          (* Not an error, or the error was already handled. *)
          raise exn
      | Failure error ->
          Log.error "failure" [ "cid", I cid; "error", S error ]
      | Sys_error error ->
          Log.error "system error" [ "cid", I cid; "error", S error ]
      | exn ->
          Log.error "uncaught exception" [ "cid", I cid; "exn", S (Printexc.to_string exn) ]
  );
  return @@ respond_error 500 "internal server error" []

let encode_metadata { State.timestamp; triggered_by }: JSON.u =
  `O [
    "timestamp", Time.encode_stamp timestamp;
    "triggered_by", Slack.User_ID.encode triggered_by;
  ]

let load () =
  match State.load () with
    | `ok -> ()
    | `failed error -> Log.error "failed to load state" [ "error", S error ]

let save () =
  match State.save () with
    | `ok -> ()
    | `failed error -> Log.error "failed to save state" [ "error", S error ]

let respond_to_get_config () =
  respond_ok @@ `O [
    "alerts", `O (
      List.map' (State.get_configured_alerts ()) @@
      fun (alert_id, { send_to; cooldown }) ->
      State.Alert_ID.show alert_id, `O [
        "send_to",
        `A (List.map Slack.Recipient.encode (Slack.Recipient.Set.elements send_to));
        "cooldown", Time.encode_seconds cooldown;
      ]
    )
  ]

let respond_to_get_alert () =
  respond_ok (
    `O (
      List.map' (State.get_all_last_outgoing_alerts ()) @@ fun (alert_id, alert) ->
      let silenced_until = State.get_silenced_until alert_id in
      State.Alert_ID.show alert_id,
      `O [
        "timestamp", Time.encode_stamp (State.Outgoing_alert.timestamp alert);
        "sender", `String (State.Outgoing_alert.sender alert);
        "text", `String (State.Outgoing_alert.text alert);
        "messages", `A (
          List.map Slack.Message_ID.encode (State.Outgoing_alert.messages alert)
        );
        "assignees", `O (
          List.map' (State.Outgoing_alert.assignees alert) @@
          fun (user_id, metadata) ->
          Slack.User_ID.show user_id, encode_metadata metadata
        );
        "fixed_by", `O (
          List.map' (State.Outgoing_alert.fixed_by alert) @@
          fun (user_id, metadata) ->
          Slack.User_ID.show user_id, encode_metadata metadata
        );
        "silenced", `Bool (silenced_until <> None);
        "silenced_until", (
          match silenced_until with
            | None -> `Null
            | Some timestamp -> Time.encode_stamp timestamp
        )
      ]
    )
  )

let respond_to_post_config_alert ~cid (request: HTTP.Server.request) =
  let alert_id, send_to, cooldown =
    parse_json_content request @@ fun json ->
    JSON.(json |-> "alert_id" |> State.Alert_ID.decode),
    JSON.(
      json |-> "send_to" |> as_list
      |> List.map Slack.Recipient.decode
      |> Slack.Recipient.Set.of_list
    ),
    JSON.(json |-> "cooldown" |> Time.decode_seconds)
  in
  Log.info "configure alert" [
    "cid", I cid;
    "alert_id", S (State.Alert_ID.show alert_id);
  ];
  State.configure_alert alert_id { send_to; cooldown };
  save ();
  respond_ok (`O [])

(* Similar to [Lwt_list.for_all_s],
   but does not stop at the first item that returns [false]. *)
let rec lwt_list_for_all_s_not_lazy ?(acc = true) list f =
  match list with
    | [] ->
        Lwt.return acc
    | head :: tail ->
        let* head_result = f head in
        lwt_list_for_all_s_not_lazy ~acc: (acc && head_result) tail f

(* TODO: if this alert was already sent before,
   we may want to edit it to remove the "fix" button. *)
let post_alerts_to_slack ~cid alert_id alert send_to =
  lwt_list_for_all_s_not_lazy send_to @@ fun recipient ->
  Log.info "post alert on slack" [
    "cid", I cid;
    "alert_id", S (State.Alert_ID.show alert_id);
    "recipient", S (Slack.Recipient.show recipient);
  ];
  let post () =
    let* response =
      Slack.Chat.post_message recipient
        (make_slack_alert_message alert_id alert)
    in
    let response = check_slack_response ~cid response in
    match State.add_message alert_id response with
      | `no_such_alert ->
          Log.error "failed to set Slack TS: no such alert" [
            "cid", I cid;
            "alert_id", S (State.Alert_ID.show alert_id);
          ];
          Lwt.return false
      | `no_such_message ->
          Log.error "failed to set Slack TS: no such message" [
            "cid", I cid;
            "alert_id", S (State.Alert_ID.show alert_id);
            "recipient", S (Slack.Recipient.show recipient);
          ];
          Lwt.return false
      | `ok ->
          Lwt.return true
  in
  Lwt.catch post @@ fun exn ->
  Log.error "failed to post alert to Slack"
    [
      "cid", I cid;
      "alert_id", S (State.Alert_ID.show alert_id);
      "recipient", S (Slack.Recipient.show recipient);
    ]
    ~extra: (`String (Printexc.to_string exn));
  Lwt.return false

let respond_to_post_alert ~cid (request: HTTP.Server.request) =
  let alert_id, text =
    parse_json_content request @@ fun json ->
    JSON.(json |-> "alert_id" |> State.Alert_ID.decode),
    JSON.(json |-> "text" |> as_string)
  in
  let sender = "TODO" in
  Log.info "received alert" [
    "cid", I cid;
    "alert_id", S (State.Alert_ID.show alert_id);
  ];
  match State.alert alert_id ~sender ~text with
    | `no_such_alert ->
        respond_error 400 "no such alert" [
          "alert_id", State.Alert_ID.encode alert_id;
        ]
    | `alert_is_disabled ->
        respond_ok (
          `O [
            "alert_id", State.Alert_ID.encode alert_id;
            "rate_limited", `Bool false;
            "disabled", `Bool true;
          ]
        )
    | `rate_limited messages ->
        respond_ok (
          `O [
            "alert_id", State.Alert_ID.encode alert_id;
            "rate_limited", `Bool true;
            "disabled", `Bool false;
            "previous_messages", `A (List.map Slack.Message_ID.encode messages);
          ]
        )
    | `send_to (alert, send_to) ->
        let* _: bool = post_alerts_to_slack ~cid alert_id alert send_to in
        save ();
        respond_ok (
          `O [
            "alert_id", State.Alert_ID.encode alert_id;
            "rate_limited", `Bool false;
            "disabled", `Bool false;
            "sent_to", `A (List.map Slack.Recipient.encode send_to);
          ]
        )

let respond_to_post_slack_interactivity_mark_as_fixed
    ~cid ~alert_id ~triggered_by ~channel =
  let log ?(level = Log.Info) result =
    Log.message level "mark as fixed from slack" (
      ("cid", Log.I cid) :: channel @
      [
        "alert_id", S (State.Alert_ID.show alert_id);
        "triggered_by", S (Slack.User_ID.show triggered_by);
        "result", S result;
      ]
    )
  in
  match
    State.mark_as_fixed alert_id
      ~triggered_by
      ~fixed_by: triggered_by
  with
    | `no_such_alert ->
        log ~level: Warning "no such alert";
        respond_error 400 "no such alert" [
          "alert_id", State.Alert_ID.encode alert_id;
        ]
    | `already_fixed ->
        log "already fixed";
        unit
    | `ok ->
        log "ok";
        save ();
        update_slack_messages ~cid alert_id

let respond_to_post_slack_interactivity_assign
    ~cid ~alert_id ~triggered_by ~assignee ~channel =
  let log ?(level = Log.Info) result =
    Log.message level "add assignee from slack" (
      ("cid", Log.I cid) :: channel @
      [
        "alert_id", S (State.Alert_ID.show alert_id);
        "triggered_by", S (Slack.User_ID.show triggered_by);
        "assignee", S (Slack.User_ID.show assignee);
        "result", S result;
      ]
    )
  in
  match State.add_assignee alert_id ~triggered_by ~assignee with
    | `no_such_alert ->
        log ~level: Warning "no such alert";
        respond_error 400 "no such alert" [
          "alert_id", State.Alert_ID.encode alert_id;
        ]
    | `already_assigned ->
        log "already assigned";
        unit
    | `ok ->
        log "ok";
        save ();
        update_slack_messages ~cid alert_id

let respond_to_post_slack_interactivity ~cid (request: HTTP.Server.request) =
  match Slack.Interactivity.decode_body request.body with
    | Error error ->
        Log.error "invalid slack interactivity body" [ "cid", I cid; "error", S error ];
        respond_error 400 "invalid body" []
    | Ok payload ->
        State.set_username payload.user.user_id payload.user.username;
        let* () =
          Fun.flip Lwt_list.iter_s payload.actions @@ fun action ->
          let action_id = Slack.Interactivity.action_id action in
          let unrecognized_action_id () =
            respond_error 400 "unrecognized action" [
              "action_id", `String action_id;
            ]
          in
          let action_id, action_parameters =
            match String.split_on_char '|' action_id with
              | [] -> "", unrecognized_action_id ()
              | [ item ] -> item, []
              | head :: tail -> head, tail
          in
          let triggered_by = payload.user.user_id in
          let channel =
            match payload.channel with
              | None ->
                  []
              | Some { channel_id; name } ->
                  [
                    "channel_id", Log.S (Slack.Channel_ID.show channel_id);
                    "channel", S name;
                  ]
          in
          match action_id, action with
            | "mark_as_fixed", Button { value; _ } ->
                let alert_id = State.Alert_ID.parse value in
                respond_to_post_slack_interactivity_mark_as_fixed ~cid
                  ~alert_id ~triggered_by ~channel
            | "assign", Users_select { selected_user = assignee; _ } ->
                let alert_id =
                  match action_parameters with
                    | [ alert_id ] -> State.Alert_ID.parse alert_id
                    | _ -> unrecognized_action_id ()
                in
                respond_to_post_slack_interactivity_assign ~cid
                  ~alert_id ~triggered_by ~assignee ~channel
            | _ ->
                unrecognized_action_id ()
        in
        respond_ok @@ `O []

let respond_to_post_slack_slash_alert ~cid ~triggered_by ?triggered_in text =
  let command = Slash_command.parse text in
  let respond x = Lwt.return @@ Slack.Slash.markdown_response x in
  let respondf x = Printf.ksprintf respond x in
  match command with
    | Invalid_command_name _
    | Invalid_alert_id _
    | Missing_time_unit
    | Invalid_time_unit _
    | Invalid_number _
    | Invalid_recipient _
    | Invalid_filter
    | Too_many_arguments
    | Not_enough_arguments as error ->
        respondf
          "Sorry, I don't understand (%s). Try `/alert help`."
          (Slash_command_AST.show error)
    | Help ->
        respond Slash_command.Help.main
    | Help_create ->
        respond Slash_command.Help.create
    | Help_set_cooldown ->
        respond Slash_command.Help.set_cooldown
    | Help_subscribe ->
        respond Slash_command.Help.subscribe
    | Help_unsubscribe ->
        respond Slash_command.Help.unsubscribe
    | Help_emit ->
        respond Slash_command.Help.emit
    | Help_list ->
        respond Slash_command.Help.list
    | Create alert_id ->
        if State.is_alert_configured alert_id then
          respondf
            "Sorry, alert ID `%s` is already in use."
            (State.Alert_ID.show alert_id)
        else (
          Log.info "create alert" [
            "cid", I cid;
            "triggered_by", S (Slack.User_ID.show triggered_by);
            "alert_id", S (State.Alert_ID.show alert_id);
          ];
          State.configure_alert alert_id
            { send_to = Slack.Recipient.Set.empty; cooldown = Seconds (60. *. 60. *. 24.) };
          save ();
          respondf
            "Okay, I have created alert ID `%s`. \
             You should now subscribe a channel to this alert using \
             `/alert subscribe %s #channel-name`. \
             You may also want to configure its cooldown period using something like \
             `/alert set_cooldown %s 1 week` (currently the cooldown is set to 1 day)."
            (State.Alert_ID.show alert_id)
            (State.Alert_ID.show alert_id)
            (State.Alert_ID.show alert_id)
        )
    | Set_cooldown (alert_id, cooldown) -> (
        match State.get_alert_configuration alert_id with
          | None ->
              respondf
                "Sorry, alert ID `%s` does not exist. \
                 If you want to create it, use `/alert create %s`."
                (State.Alert_ID.show alert_id)
                (State.Alert_ID.show alert_id)
          | Some old_config ->
              Log.info "set alert cooldown" [
                "cid", I cid;
                "triggered_by", S (Slack.User_ID.show triggered_by);
                "alert_id", S (State.Alert_ID.show alert_id);
                "cooldown", F (let Time.Seconds s = cooldown in s);
              ];
              State.configure_alert alert_id { old_config with cooldown };
              save ();
              respondf
                "Okay, I have set the cooldown for alert ID `%s` to %g seconds."
                (State.Alert_ID.show alert_id)
                (let Time.Seconds s = cooldown in s)
      )
    | Subscribe (alert_id, recipients) -> (
        (* TODO: in DMs, [triggered_in] is a direct channel (something like <#D123456>).
           This means that one could subscribe "here", and then try to unsubscribe "me",
           and be confused why it doesn't work. *)
        match State.get_alert_configuration alert_id with
          | None ->
              respondf
                "Sorry, alert ID `%s` does not exist. \
                 If you want to create it, use `/alert create %s`."
                (State.Alert_ID.show alert_id)
                (State.Alert_ID.show alert_id)
          | Some old_config ->
              match
                Slash_command.eval_recipients
                  ~me: triggered_by
                  ?here: triggered_in
                  recipients
              with
                | Error `i_dont_know_who_you_are ->
                    respondf
                      "Sorry, you asked to subscribe `me`, \
                       but I cannot figure out who you are."
                | Error `i_dont_know_where_here_is ->
                    respondf
                      "Sorry, you asked to subscribe `here`, \
                       but I cannot figure out where we are."
                | Ok recipients ->
                    Log.info "subscribe to alert" [
                      "cid", I cid;
                      "triggered_by", S (Slack.User_ID.show triggered_by);
                      "alert_id", S (State.Alert_ID.show alert_id);
                      "recipients", L (
                        List.map' recipients @@ fun r ->
                        Log.S (Slack.Recipient.show r)
                      );
                    ];
                    State.configure_alert alert_id {
                      old_config with
                        send_to =
                          Slack.Recipient.Set.union old_config.send_to
                            (Slack.Recipient.Set.of_list recipients)
                    };
                    save ();
                    (* TODO: different message if some recipients were already subscribed *)
                    respondf
                      "Okay, I have subscribed %s to alert ID `%s`.%s"
                      (comma_and (List.map Slack.Recipient.encode_for_slack recipients))
                      (State.Alert_ID.show alert_id)
                      (
                        if
                          List.exists' recipients @@ function
                          | Channel_name _ | Channel_ID _ -> true
                          | User_ID _ -> false
                        then
                          " Note that I can only send alerts to a channel \
                           if I have been invited to this channel."
                        else
                          ""
                      )
      )
    | Unsubscribe (alert_id, recipients) -> (
        match State.get_alert_configuration alert_id with
          | None ->
              respondf
                "Sorry, alert ID `%s` does not exist."
                (State.Alert_ID.show alert_id)
          | Some old_config ->
              match
                Slash_command.eval_recipients
                  ~me: triggered_by
                  ?here: triggered_in
                  recipients
              with
                | Error `i_dont_know_who_you_are ->
                    respondf
                      "Sorry, you asked to unsubscribe `me`, \
                       but I cannot figure out who you are."
                | Error `i_dont_know_where_here_is ->
                    respondf
                      "Sorry, you asked to unsubscribe `here`, \
                       but I cannot figure out where we are."
                | Ok recipients ->
                    Log.info "unsubscribe from alert" [
                      "cid", I cid;
                      "triggered_by", S (Slack.User_ID.show triggered_by);
                      "alert_id", S (State.Alert_ID.show alert_id);
                      "recipients", L (
                        List.map' recipients @@ fun r ->
                        Log.S (Slack.Recipient.show r)
                      );
                    ];
                    State.configure_alert alert_id {
                      old_config with
                        send_to =
                          Slack.Recipient.Set.diff old_config.send_to
                            (Slack.Recipient.Set.of_list recipients)
                    };
                    save ();
                    (* TODO: different message if some recipients were not subscribed *)
                    respondf
                      "Okay, I have unsubscribed %s from alert ID `%s`."
                      (comma_and (List.map Slack.Recipient.encode_for_slack recipients))
                      (State.Alert_ID.show alert_id)
      )
    | Emit (alert_id, text) -> (
        Log.info "received alert through slash command" [
          "cid", I cid;
          "alert_id", S (State.Alert_ID.show alert_id);
        ];
        (* TODO: change the type of [sender] *)
        match State.alert alert_id ~sender: (Slack.User_ID.show triggered_by) ~text with
          | `no_such_alert ->
              respondf
                "Sorry, alert ID `%s` does not exist. \
                 If you want to create it, use `/alert create %s`."
                (State.Alert_ID.show alert_id)
                (State.Alert_ID.show alert_id)
          | `alert_is_disabled ->
              respondf
                "Sorry, no channel or user is subscribed to alert ID `%s`, \
                 so I won't emit this alert. To subscribe a channel, use \
                 `/alert subscribe %s #channel-name`."
                (State.Alert_ID.show alert_id)
                (State.Alert_ID.show alert_id)
          | `rate_limited _messages ->
              (* TODO: could link to previous messages *)
              respondf
                "Sorry, alert `%s` is currently on cooldown because \
                 it was already emitted recently \
                 and has not yet been marked as fixed. \
                 To configure the cooldown, see `/alert help set_cooldown`."
                (State.Alert_ID.show alert_id)
          | `send_to (alert, send_to) ->
              (* TODO: ideally we would respond to Slack first,
                 because Slack won't wait for more than 3 seconds. *)
              let* success = post_alerts_to_slack ~cid alert_id alert send_to in
              if success then
                respondf
                  "Okay, I have sent this alert to %s."
                  (comma_and (List.map Slack.Recipient.encode_for_slack send_to))
              else
                respondf
                  "Sorry, something went wrong when trying to send this alert to %s."
                  (comma_and (List.map Slack.Recipient.encode_for_slack send_to))
      )
    | List filter -> (
        match Slash_command.compile_filter ~me: triggered_by ?here: triggered_in filter with
          | Error `i_dont_know_who_you_are ->
              respondf
                "Sorry, your filter contains `me`, \
                 but I cannot figure out who you are."
          | Error `i_dont_know_where_here_is ->
              respondf
                "Sorry, your filter contains `here`, \
                 but I cannot figure out where we are."
          | Ok filter ->
              let items =
                List.map' (State.get_alerts ~filter ()) @@
                fun (alert_id, alert_config, last_outgoing_alert) ->
                sf "*%s*:\n- cooldown: %g seconds\n- subscriptions: %s\n- last alert: %s"
                  (State.Alert_ID.show alert_id)
                  (let Time.Seconds x = alert_config.cooldown in x)
                  (
                    alert_config.send_to
                    |> Slack.Recipient.Set.to_list
                    |> List.map Slack.Recipient.encode_for_slack
                    |> comma_and
                  )
                  (
                    match last_outgoing_alert with
                      | None ->
                          "(none)"
                      | Some last ->
                          match State.Outgoing_alert.fixed_by last with
                            | _ :: _ as list ->
                                sf "fixed by %s" (
                                  list
                                  |> List.map fst
                                  |> List.map Slack.User_ID.encode_for_slack
                                  |> comma_and
                                )
                            | [] ->
                                match State.get_silenced_until alert_id with
                                  | None ->
                                      "expired"
                                  | Some _ ->
                                      match State.Outgoing_alert.assignees last with
                                        | _ :: _ as list ->
                                            sf "assigned to %s" (
                                              list
                                              |> List.map fst
                                              |> List.map Slack.User_ID.encode_for_slack
                                              |> comma_and
                                            )
                                        | [] ->
                                            "ongoing with no assignee"
                  )
              in
              match items with
                | [] ->
                    respond "No alert matches this filter."
                | _ :: _ ->
                    respond (String.concat "\n" items)
      )

let respond_to_post_slack_slash ~cid (request: HTTP.Server.request) =
  match Slack.Slash.decode_body request.body with
    | `missing_key key ->
        Log.error "missing key in slash command body" [
          "cid", I cid;
          "missing_key", S key;
        ];
        respond_error 400 ("missing key: " ^ key) []
    | `ok { user_id; channel_id; command; text; _ } ->
        Log.info "received slash command"
          (
            [
              "cid", Log.I cid;
              "user_id", S (Slack.User_ID.show user_id);
            ] @
            (
              match channel_id with
                | None -> []
                | Some channel_id ->
                    [ "channel_id", Log.S (Slack.Channel_ID.show channel_id) ]
            ) @
            [ "command", S command ]
          )
          ~extra: (`String text);
        let* response =
          match command with
            | "/alert" ->
                respond_to_post_slack_slash_alert
                  ~cid ~triggered_by: user_id ?triggered_in: channel_id
                  text
            | _ ->
                Lwt.return @@ Slack.Slash.markdown_response @@ sf
                  "Sorry, I don't know this command: `%s`. \
                   This command should be disabled in my application settings."
                  command
        in
        respond_ok response

(* TODO: check client authorization. *)
(* TODO: maybe everything should go through Slack except the incoming alerts?
   Would help with authentication. *)
let serve cid (request: HTTP.Server.request) =
  catch_errors cid @@ fun () ->
  match request.verb, request.path_with_no_trailing_slash with
    | `GET, "/config" ->
        respond_to_get_config ()
    | `GET, "/alert" ->
        respond_to_get_alert ()
    | `POST, "/config/alert" ->
        respond_to_post_config_alert ~cid request
    | `POST, "/alert" ->
        respond_to_post_alert ~cid request
    | `POST, "/slack/interactivity" ->
        respond_to_post_slack_interactivity ~cid request
    | `POST, "/slack/slash" ->
        respond_to_post_slack_slash ~cid request
    | _ ->
        respond_error 404 "not found" []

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
    8080

let max_pending_connections =
  Clap.default_int
    ~long: "max-pending-connections"
    ~placeholder: "COUNT"
    ~description: "Max number of pending (i.e. not yet accepted) connections."
    10

let () =
  Clap.close ();
  load ();
  Lwt_main.run @@ HTTP.Server.run
    ~address: listen_address
    ~port
    ~max_pending_connections
    ~on_internal_server_error: (
      fun cid error ->
        Log.error "internal server error" [ "cid", I cid; "error", S error ]
    )
    ~on_request: (
      fun cid request ->
        (* Do NOT log headers as they can contain sensitive information. *)
        Log.info "request"
          [
            "cid", I cid;
            "verb", S (HTTP.show_verb request.verb);
            "path", S request.path;
          ]
          ~extra: (
            `O [
              "query", `O (
                Fun.flip List.map request.query @@ fun (k, v) ->
                k, `A (List.map (fun x -> `String x) v)
              );
              "body", body_as_json request.body;
            ]
          )
    )
    ~on_response: (
      fun cid response ->
        let level =
          if response.code >= 500 then
            Log.Error
          else if response.code >= 400 then
            Log.Warning
          else
            Log.Info
        in
        Log.message level "response" [ "cid", I cid; "code", I response.code ]
          ~extra: (body_as_json response.body)
    )
    serve
