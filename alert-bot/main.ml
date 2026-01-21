open Misc
module RT = Slack.Rich_text
module SB = Slack.Simple_blocks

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

let rich_comma_and list =
  match List.rev list with
    | [] ->
        RT.empty
    | [ solo ] ->
        solo
    | last :: penultimate :: firsts_rev ->
        RT.seq [
          RT.seq (
            List.rev_map' firsts_rev @@ fun item ->
            RT.seq [ item; RT.text ", " ];
          );
          penultimate;
          RT.text " and ";
          last;
        ]

let rich_comma_and_recipients (list: Slack.Recipient.t list) =
  rich_comma_and @@ List.map' list @@
  function
  | Channel_name name -> RT.text name
  | Channel_ID channel_id -> RT.channel channel_id
  | User_ID user_id -> RT.user user_id

let make_slack_alert_message_blocks
    (alert_id: State.Alert_ID.t) (alert: State.Outgoing_alert.t) =
  let fixed_by =
    State.Outgoing_alert.fixed_by alert
    |> List.map fst
    |> List.map Slack.User_ID.show
    |> List.map (Printf.sprintf "<@%s>")
  in
  let text = State.Outgoing_alert.text alert in
  let announcement = sf "*Alert* (_%s_): %s" (State.Alert_ID.show alert_id) text in
  [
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
  ]

let make_slack_alert_message alert_id alert =
  Slack.Chat.Blocks {
    fallback_text = Some (State.Outgoing_alert.text alert);
    blocks = make_slack_alert_message_blocks alert_id alert;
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

(* TODO: disable this (and remove State.get_configured_alerts) (or at least have paging) *)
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

(* TODO: disable this (and remove State.get_configured_alerts) (or at least have paging) *)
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
  let respond blocks = Lwt.return @@ Slack.Slash.response { fallback_text = None; blocks } in
  let respondp x = respond [ SB.rich_paragraph x ] in
  let sorry_i_dont_understand ~command_name error =
    respondp [
      SB.textf "Sorry, I don't understand (%s). Try " error;
      SB.codef "/alert help %s" command_name;
      SB.text ".";
    ]
  in
  let sorry_i_dont_understand_value ?command_name error value =
    respondp [
      SB.textf "Sorry, I don't understand (%s: " error;
      SB.code value;
      SB.text "). Try ";
      SB.codef "/alert help%s" (match command_name with None -> "" | Some x -> " " ^ x);
      SB.text ".";
    ]
  in
  let sorry_alert_id_does_not_exist ~propose_to_create alert_id =
    if propose_to_create then
      respondp [
        SB.text "Sorry, Alert ID ";
        SB.code (State.Alert_ID.show alert_id);
        SB.text " does not exist. If you want to create it, see ";
        SB.code "/alert help create";
        SB.text ".";
      ]
    else
      respondp [
        SB.text "Sorry, Alert ID ";
        SB.code (State.Alert_ID.show alert_id);
        SB.text " does not exist.";
      ]
  in
  let compile_filter filter continue =
    match Slash_command.compile_filter ~me: triggered_by ?here: triggered_in filter with
      | Error `i_dont_know_who_you_are ->
          respondp [
            SB.text "Sorry, your filter contains ";
            SB.code "me";
            SB.text ", but I cannot figure out who you are.";
          ]
      | Error `i_dont_know_where_here_is ->
          respondp [
            SB.text "Sorry, your filter contains ";
            SB.code "here";
            SB.text ", but I cannot figure out who you are.";
          ]
      | Ok filter ->
          continue filter
  in
  match command with
    | Invalid_command_name value ->
        sorry_i_dont_understand_value "invalid command name" value
    | Invalid_alert_id { command_name; value } ->
        sorry_i_dont_understand_value "invalid Alert ID" value ~command_name
    | Missing_time_unit { command_name } ->
        sorry_i_dont_understand "missing time unit" ~command_name
    | Invalid_time_unit { command_name; value } ->
        sorry_i_dont_understand_value "invalid time unit" value ~command_name
    | Invalid_number { command_name; value } ->
        sorry_i_dont_understand_value "invalid number" value ~command_name
    | Invalid_recipient { command_name; value } ->
        sorry_i_dont_understand_value "invalid recipient" value ~command_name
    | Invalid_filter { command_name } ->
        sorry_i_dont_understand "invalid filter" ~command_name
    | Too_many_arguments { command_name } ->
        sorry_i_dont_understand "too many arguments" ~command_name
    | Not_enough_arguments { command_name } ->
        sorry_i_dont_understand "not enough arguments" ~command_name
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
          respondp [
            SB.text "Sorry, Alert ID ";
            SB.code (State.Alert_ID.show alert_id);
            SB.text " is already in use.";
          ]
        else (
          Log.info "create alert" [
            "cid", I cid;
            "triggered_by", S (Slack.User_ID.show triggered_by);
            "alert_id", S (State.Alert_ID.show alert_id);
          ];
          State.configure_alert alert_id
            { send_to = Slack.Recipient.Set.empty; cooldown = Seconds (60. *. 60. *. 24.) };
          save ();
          respondp [
            SB.text "Okay, I have created Alert ID ";
            SB.code (State.Alert_ID.show alert_id);
            SB.text ". You should now subscribe a channel or a user to this alert (see ";
            SB.codef "/alert help subscribe";
            SB.text "). You may also want to configure its cooldown period (see ";
            SB.codef "/alert help set_cooldown";
            SB.text "). The cooldown is currently set to 1 day.";
          ]
        )
    | Set_cooldown (alert_id, cooldown) -> (
        match State.get_alert_configuration alert_id with
          | None ->
              sorry_alert_id_does_not_exist ~propose_to_create: true alert_id
          | Some old_config ->
              Log.info "set alert cooldown" [
                "cid", I cid;
                "triggered_by", S (Slack.User_ID.show triggered_by);
                "alert_id", S (State.Alert_ID.show alert_id);
                "cooldown", F (let Time.Seconds s = cooldown in s);
              ];
              State.configure_alert alert_id { old_config with cooldown };
              save ();
              respondp [
                SB.text "Okay, I have set the cooldown for Alert ID ";
                SB.code (State.Alert_ID.show alert_id);
                SB.textf " to %g seconds." (let Time.Seconds s = cooldown in s);
              ]
      )
    | Subscribe (alert_id, recipients) -> (
        (* TODO: in DMs, [triggered_in] is a direct channel (something like <#D123456>).
           This means that one could subscribe "here", and then try to unsubscribe "me",
           and be confused why it doesn't work. *)
        match State.get_alert_configuration alert_id with
          | None ->
              sorry_alert_id_does_not_exist ~propose_to_create: true alert_id
          | Some old_config ->
              match
                Slash_command.eval_recipients
                  ~me: triggered_by
                  ?here: triggered_in
                  recipients
              with
                | Error `i_dont_know_who_you_are ->
                    respondp [
                      SB.text "Sorry, you asked to subscribe yourself, \
                               but I cannot figure out who you are.";
                    ]
                | Error `i_dont_know_where_here_is ->
                    respondp [
                      SB.text "Sorry, you asked to subscribe ";
                      SB.code "here";
                      SB.text ", but I cannot figure out where we are.";
                    ]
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
                    respondp [
                      SB.text "Okay, I have subscribed ";
                      rich_comma_and_recipients recipients;
                      SB.text " to Alert ID ";
                      SB.code (State.Alert_ID.show alert_id);
                      SB.text ".";
                      (
                        if
                          List.exists' recipients @@ function
                          | Channel_name _ | Channel_ID _ -> true
                          | User_ID _ -> false
                        then
                          SB.text " Note that I can only send alerts to a channel \
                                   if I have been invited to this channel."
                        else
                          RT.empty
                      )
                    ]
      )
    | Unsubscribe (alert_id, recipients) -> (
        match State.get_alert_configuration alert_id with
          | None ->
              sorry_alert_id_does_not_exist ~propose_to_create: false alert_id
          | Some old_config ->
              match
                Slash_command.eval_recipients
                  ~me: triggered_by
                  ?here: triggered_in
                  recipients
              with
                | Error `i_dont_know_who_you_are ->
                    respondp [
                      SB.text "Sorry, you asked to subscribe yourself, \
                               but I cannot figure out who you are.";
                    ]
                | Error `i_dont_know_where_here_is ->
                    respondp [
                      SB.text "Sorry, you asked to subscribe ";
                      SB.code "here";
                      SB.text ", but I cannot figure out where we are.";
                    ]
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
                    respondp [
                      SB.text "Okay, I have unsubscribed ";
                      rich_comma_and_recipients recipients;
                      SB.text " from Alert ID ";
                      SB.code (State.Alert_ID.show alert_id);
                      SB.text ".";
                    ]
      )
    | Emit (alert_id, text) -> (
        Log.info "received alert through slash command" [
          "cid", I cid;
          "alert_id", S (State.Alert_ID.show alert_id);
        ];
        (* TODO: change the type of [sender] *)
        match State.alert alert_id ~sender: (Slack.User_ID.show triggered_by) ~text with
          | `no_such_alert ->
              sorry_alert_id_does_not_exist ~propose_to_create: true alert_id
          | `alert_is_disabled ->
              respondp [
                SB.text "Sorry, no channel or user is subscribed to Alert ID ";
                SB.code (State.Alert_ID.show alert_id);
                SB.text ", so I won't emit this alert. See ";
                SB.code "/alert help subscribe";
                SB.text ".";
              ]
          | `rate_limited _messages ->
              (* TODO: could link to previous messages *)
              respondp [
                SB.text "Sorry, ";
                SB.code (State.Alert_ID.show alert_id);
                SB.text " is currently on cooldown. See ";
                SB.code "/alert help set_cooldown";
                SB.text ".";
              ]
          | `send_to (alert, send_to) ->
              (* TODO: ideally we would respond to Slack first,
                 because Slack won't wait for more than 3 seconds. *)
              let* success = post_alerts_to_slack ~cid alert_id alert send_to in
              if success then
                respondp [
                  SB.text "Okay, I have sent this alert to ";
                  rich_comma_and_recipients send_to;
                  SB.text ".";
                ]
              else
                respondp [
                  SB.text "Sorry, something went wrong when trying to send this alert to ";
                  rich_comma_and_recipients send_to;
                  SB.text ".";
                ]
      )
    | List { config = true; filter } -> (
        compile_filter filter @@ fun filter ->
        let green text = RT.seq [ RT.emoji "large_green_circle"; RT.text text ] in
        let yellow text = RT.seq [ RT.emoji "large_yellow_circle"; RT.text text ] in
        let orange text = RT.seq [ RT.emoji "large_orange_circle"; RT.text text ] in
        let red text = RT.seq [ RT.emoji "red_circle"; RT.text text ] in
        let alerts, there_is_more = State.get_alerts ~filter ~limit: 20 () in
        let items =
          List.map' alerts @@
          fun (alert_id, alert_config, last_outgoing_alert) ->
          [
            RT.section [
              RT.text (State.Alert_ID.show alert_id) ~bold: true;
              RT.text ":";
            ];
            RT.list [
              [
                RT.textf "Cooldown: %g seconds"
                  (let Time.Seconds x = alert_config.cooldown in x)
              ];
              [
                RT.text "Subscriptions: ";
                rich_comma_and_recipients
                  (Slack.Recipient.Set.to_list alert_config.send_to)
              ];
              [
                RT.text "Status: ";
                match last_outgoing_alert with
                  | None ->
                      green "never sent"
                  | Some last ->
                      match State.Outgoing_alert.fixed_by last with
                        | _ :: _ ->
                            green "fixed"
                        | [] ->
                            match
                              State.get_silenced_until alert_id,
                              State.Outgoing_alert.assignees last
                            with
                              | None, [] ->
                                  yellow "expired, no assignee"
                              | None, _ :: _ ->
                                  yellow "expired, assigned"
                              | Some _, [] ->
                                  red "ongoing, no assignee"
                              | Some _, _ :: _ ->
                                  orange "ongoing, assigned"
              ];
            ];
          ]
        in
        let items =
          if there_is_more then
            items @
            [ [ RT.section [ RT.text "(There is more, but I don't want to spam you.)" ] ] ]
          else
            items
        in
        match items with
          | [] ->
              respondp [ SB.text "No alert matches this filter." ]
          | _ :: _ ->
              respond (List.map (fun x -> Slack.Chat.Rich_text (RT.make x)) items)
      )
    | List { config = false; filter } -> (
        compile_filter filter @@ fun filter ->
        let alerts, there_is_more = State.get_outgoing_alerts ~filter ~limit: 20 () in
        let items =
          List.concat_map' alerts @@
          fun (alert_id, _alert_config, last_outgoing_alert) ->
          (* TODO: the Mark as Fixed button works, but the message is not updated. *)
          make_slack_alert_message_blocks alert_id last_outgoing_alert
        in
        let items =
          if there_is_more then
            let text = "(There is more, but I don't want to spam you.)" in
            items @ [ Rich_text (RT.make [ RT.section [ RT.text text ] ]) ]
          else
            items
        in
        match items with
          | [] ->
              respondp [ SB.text "No alert matches this filter." ]
          | _ :: _ ->
              respond items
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

let verify_slack_request ~cid request continue =
  match Slack.verify_request request with
    | Ok () ->
        continue ()
    | Error error ->
        let error =
          match error with
            | `bad_signature -> "bad signature"
            | `invalid_header name -> "invalid header: " ^ name
            | `missing_header name -> "missing header: " ^ name
            | `multiple_header name -> "multiple header: " ^ name
            | `request_was_not_made_recently -> "request was not made recently"
            | `signing_secret_is_not_configured -> "signing secret is not configured"
        in
        Log.warn "failed to verify Slack request" [ "cid", I cid; "error", S error ];
        respond_error 404 "not found" []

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
        verify_slack_request ~cid request @@ fun () ->
        respond_to_post_slack_interactivity ~cid request
    | `POST, "/slack/slash" ->
        verify_slack_request ~cid request @@ fun () ->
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
