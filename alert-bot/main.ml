open Misc
module RT = Slack.Rich_text
module SB = Slack.Simple_blocks

let body_as_json body =
  match JSON.parse ~origin: "" body with
    | exception JSON.Error _ ->
        `String body
    | json ->
        JSON.unannotate json

let server_request_body_as_json (body: string HTTP.Server.body) =
  match body with
    | No_content_length ->
        `String "(no Content-Length)"
    | Too_large size ->
        `String (sf "(too large: %d bytes)" size)
    | Body body ->
        body_as_json body

let () =
  (* This is dangerous because body could contain sensitive data.
     Hopefully, sensitive data is in the headers instead; we don't log headers. *)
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
    Log.warn "Slack warning" [ "cid", I cid; "warning", S warning ]
  );
  match response.response with
    | Error [] ->
        Log.error "Slack error" [ "cid", I cid ];
        respond_error 500 "internal server error" []
    | Error errors ->
        (
          Fun.flip List.iter errors @@ fun error ->
          Log.error "Slack error" [ "cid", I cid; "error", S error ]
        );
        respond_error 500 "internal server error" []
    | Ok x ->
        x

let check_slack_response_only_log ~cid (response: _ Slack.response) =
  (
    Fun.flip List.iter response.warnings @@ fun warning ->
    Log.warn "Slack warning" [ "cid", I cid; "warning", S warning ]
  );
  match response.response with
    | Error [] ->
        Log.error "Slack error" [ "cid", I cid ];
        Error ()
    | Error errors ->
        (
          Fun.flip List.iter errors @@ fun error ->
          Log.error "Slack error" [ "cid", I cid; "error", S error ]
        );
        Error ()
    | Ok x ->
        Ok x

(* let comma_and list = *)
(*   match List.rev list with *)
(*     | [] -> *)
(*         "" *)
(*     | [ solo ] -> *)
(*         solo *)
(*     | last :: penultimate :: firsts_rev -> *)
(*         String.concat ", " (List.rev_append firsts_rev [ penultimate ^ " and " ^ last ]) *)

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

let message_comma_and list =
  match List.rev list with
    | [] ->
        Message.Text ""
    | [ solo ] ->
        solo
    | last :: penultimate :: firsts_rev ->
        Message.Seq [
          Message.Seq (
            List.rev_map' firsts_rev @@ fun item ->
            Message.Seq [ item; Message.Text ", " ];
          );
          penultimate;
          Message.Text " and ";
          last;
        ]

let rich_comma_and_recipients (list: Slack.Recipient.t list) =
  rich_comma_and @@ List.map' list @@
  function
  | Channel_name name -> RT.text name
  | Channel_ID channel_id -> RT.channel channel_id
  | User_ID user_id -> RT.user user_id

let make_slack_alert_message_blocks ?recommender ?(expired = false)
    (alert_id: State.Alert_ID.t) (alert: State.Outgoing_alert.t) =
  let fixed_by = State.Outgoing_alert.fixed_by alert |> List.map fst in
  let text = State.Outgoing_alert.text alert in
  let recommender_section: Slack.Chat.block list =
    match recommender with
      | None ->
          []
      | Some recommender ->
          [
            SB.rich_paragraph [
              SB.user recommender;
              SB.text " thinks you should have a look at the following alert.";
            ]
          ]
  in
  let text_section: Slack.Chat.block list =
    Message.convert @@ Paragraph (
      Seq [
        Bold (Text "Alert");
        Text " (";
        Italic (Text (State.Alert_ID.show alert_id));
        Text "): ";
        text;
      ]
    )
  in
  let button_section: Slack.Chat.block =
    match fixed_by with
      | [] ->
          if expired then
            SB.rich_paragraph [
              SB.emoji "large_yellow_circle";
              SB.text " This alert has expired.";
            ]
          else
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
          SB.rich_paragraph [
            SB.emoji "large_green_circle";
            SB.text " Marked as fixed by ";
            rich_comma_and (List.map SB.user fixed_by);
          ]
  in
  recommender_section @ text_section @ button_section :: []

let make_slack_alert_message ?recommender ?expired alert_id alert =
  Slack.Chat.Blocks {
    fallback_text = None;
    blocks = make_slack_alert_message_blocks ?recommender ?expired alert_id alert;
  }

let update_slack_messages_for_alert ~cid ?expired alert_id alert =
  (* Update regular messages. *)
  let* () =
    let message_contents = make_slack_alert_message ?expired alert_id alert in
    Fun.flip Lwt_list.iter_s (State.Outgoing_alert.messages alert) @@ fun message_id ->
    let* response = Slack.Chat.update message_id message_contents in
    check_slack_response ~cid response;
    unit
  in
  (* Update recommendations. *)
  Fun.flip Lwt_list.iter_s (State.Outgoing_alert.recommendations alert)
  @@ fun recommendation ->
  let recommender = State.Recommendation.recommender recommendation in
  let message_id = State.Recommendation.message_id recommendation in
  let message_contents =
    make_slack_alert_message ~recommender ?expired alert_id alert
  in
  let* response = Slack.Chat.update message_id message_contents in
  check_slack_response ~cid response;
  unit

let update_slack_messages ~cid ?(expired = false) alert_id =
  match State.get_last_outgoing_alert alert_id with
    | None ->
        if not expired then
          Log.warn "cannot update Slack messages: no such alert"
            [ "cid", I cid; "alert_id", S (State.Alert_ID.show alert_id) ];
        unit
    | Some alert ->
        update_slack_messages_for_alert ~cid ~expired alert_id alert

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

let load () =
  match State.load () with
    | `ok ->
        ()
    | `file_not_found path ->
        Log.warn "failed to load state" [
          "error", S "file not found";
          "path", S path;
        ]
    | `failed error -> Log.error "failed to load state" [ "error", S error ]

let save () =
  match State.save () with
    | `ok ->
        ()
    | `failed error ->
        Log.error "failed to save state" [ "error", S error ]

(* Similar to [Lwt_list.for_all_s],
   but does not stop at the first item that returns [false]. *)
let rec lwt_list_for_all_s_not_lazy ?(acc = true) list f =
  match list with
    | [] ->
        Lwt.return acc
    | head :: tail ->
        let* head_result = f head in
        lwt_list_for_all_s_not_lazy ~acc: (acc && head_result) tail f

let post_alerts_to_slack ~cid alert_id alert send_to =
  lwt_list_for_all_s_not_lazy send_to @@ fun recipient ->
  Log.info "post alert on Slack" [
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

let update_alert_as_expired ~cid alert_id alert =
  match alert with
    | None ->
        unit
    | Some alert ->
        if State.Outgoing_alert.is_fixed alert then
          unit
        else (
          Log.info "update alert as expired" [
            "cid", I cid;
            "alert_id", S (State.Alert_ID.show alert_id);
          ];
          update_slack_messages_for_alert ~cid ~expired: true alert_id alert
        )

let respond_to_post_alert ~cid ~sender (request: HTTP.Server.request) =
  let alert_id, text =
    parse_json_content request @@ fun json ->
    JSON.(json |-> "alert_id" |> State.Alert_ID.decode),
    JSON.(json |-> "text" |> Message.decode)
  in
  Log.info "received alert via API" [
    "cid", I cid;
    "alert_id", S (State.Alert_ID.show alert_id);
    "sender", S (Slack.User_ID.show sender);
  ];
  match State.alert alert_id ~sender ~via: API ~text with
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
    | `send_to (old_alert, alert, send_to) ->
        let* () = update_alert_as_expired ~cid alert_id old_alert in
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
    Log.message level "mark as fixed from Slack" (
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
        return @@ Some (
          let open Slack.Simple_blocks in
          [
            rich_paragraph [
              text "Sorry, alert ID ";
              code (State.Alert_ID.show alert_id);
              text " does not exist. Maybe it has been deleted.";
            ]
          ]
        )
    | `already_fixed ->
        log "already fixed";
        return None
    | `ok ->
        log "ok";
        save ();
        let* () = update_slack_messages ~cid alert_id in
        return None

let respond_to_post_slack_interactivity_assign
    ~cid ~alert_id ~triggered_by ~assignee ~channel =
  let log ?(level = Log.Info) result =
    Log.message level "add assignee from Slack" (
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
        return @@ Some (
          let open Slack.Simple_blocks in
          [
            rich_paragraph [
              text "Sorry, alert ID ";
              code (State.Alert_ID.show alert_id);
              text " does not exist. Maybe it has been deleted.";
            ]
          ]
        )
    | `already_fixed ->
        log ~level: Warning "already fixed";
        return @@ Some (
          let open Slack.Simple_blocks in
          [
            rich_paragraph [
              text "Sorry, alert ID ";
              code (State.Alert_ID.show alert_id);
              text " is already fixed. Maybe I failed to update the message.";
            ]
          ]
        )
    | `already_assigned ->
        log "already assigned";
        return @@ Some (
          let open Slack.Simple_blocks in
          [
            rich_paragraph [
              user assignee;
              text " is already assigned to this alert (";
              code (State.Alert_ID.show alert_id);
              text "). I will not send them a message to remind them."
            ]
          ]
        )
    | `ok_self ->
        log "assigned alert to self";
        save ();
        let* () = update_slack_messages ~cid alert_id in
        return @@ Some (
          let open Slack.Simple_blocks in
          [
            rich_paragraph [
              text "You are now assigned to this alert (";
              code (State.Alert_ID.show alert_id);
              text ").";
            ]
          ]
        )
    | `ok_recommend alert -> (
        log "assigned alert, recommend";
        save ();
        let* () = update_slack_messages ~cid alert_id in
        let* response_to_recommendation =
          Slack.Chat.post_message (User_ID assignee) @@
          make_slack_alert_message ~recommender: triggered_by
            alert_id alert
        in
        match check_slack_response_only_log ~cid response_to_recommendation with
          | Error () ->
              return @@ Some (
                let open Slack.Simple_blocks in
                [
                  rich_paragraph [
                    (* TODO: emoji :warn: *)
                    user assignee;
                    text " is now assigned to this alert (";
                    code (State.Alert_ID.show alert_id);
                    text "), but I failed to send them a message.";
                  ]
                ]
              )
          | Ok message_id ->
              (
                match
                  State.add_recommendation alert_id
                    ~recommender: triggered_by ~recommendee: assignee
                    message_id
                with
                  | `no_such_alert ->
                      log ~level: Error "failed to add recommendation: no such alert"
                  | `ok ->
                      ()
              );
              return @@ Some (
                let open Slack.Simple_blocks in
                [
                  rich_paragraph [
                    user assignee;
                    text " is now assigned to this alert (";
                    code (State.Alert_ID.show alert_id);
                    text "). I have told them you think they should have a look.";
                  ]
                ]
              )
      )

let respond_to_post_slack_interactivity ~cid (request: HTTP.Server.request) =
  match request.body with
    | No_content_length ->
        Log.error "no Content-Length" [ "cid", I cid ];
        respond_error 400 "no Content-Length" []
    | Too_large size ->
        Log.error "content too large" [ "cid", I cid; "size", I size ];
        respond_error 400 "content too large" []
    | Body body ->
        match Slack.Interactivity.decode_body body with
          | Error error ->
              Log.error "invalid Slack interactivity body" [ "cid", I cid; "error", S error ];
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
                let* response_to_make =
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
                match response_to_make with
                  | None ->
                      unit
                  | Some response_to_make ->
                      match payload.response_url with
                        | None ->
                            Log.warn "no response URL" [ "cid", I cid ];
                            unit
                        | Some response_url ->
                            let* response_to_response =
                              Slack.Interactivity.respond response_url {
                                fallback_text = None;
                                blocks = response_to_make;
                              }
                            in
                            let _: (unit, unit) result =
                              check_slack_response_only_log ~cid response_to_response
                            in
                            unit
              in
              respond_ok @@ `O []

let default_cooldown = Time.Seconds (60. *. 60. *. 24. *. 30.)

let respond_to_post_slack_slash_alert ~cid ~triggered_by ?triggered_in text =
  let command = Slash_command.parse text in
  let respond blocks = Lwt.return @@ Slack.Slash.response { fallback_text = None; blocks } in
  let respondm x = respond (Message.convert x) in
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
        respondm Slash_command.Help.main
    | Help_create ->
        respondm Slash_command.Help.create
    | Help_delete ->
        respondm Slash_command.Help.delete
    | Help_set_cooldown ->
        respondm Slash_command.Help.set_cooldown
    | Help_subscribe ->
        respondm Slash_command.Help.subscribe
    | Help_unsubscribe ->
        respondm Slash_command.Help.unsubscribe
    | Help_emit ->
        respondm Slash_command.Help.emit
    | Help_list ->
        respondm Slash_command.Help.list
    | Help_list_config ->
        respondm Slash_command.Help.list_config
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
            {
              send_to = Slack.Recipient.Set.empty;
              cooldown = default_cooldown;
            };
          save ();
          respondp [
            SB.text "Okay, I have created Alert ID ";
            SB.code (State.Alert_ID.show alert_id);
            SB.text ". You should now subscribe a channel or a user to this alert (see ";
            SB.codef "/alert help subscribe";
            SB.text "). You may also want to configure its cooldown period (see ";
            SB.codef "/alert help set_cooldown";
            SB.text "). The cooldown is currently set to 30 days.";
          ]
        )
    | Delete alert_id ->
        if not (State.is_alert_configured alert_id) then
          respondp [
            SB.text "Sorry, Alert ID ";
            SB.code (State.Alert_ID.show alert_id);
            SB.text " does not exist.";
          ]
        else (
          Log.info "delete alert" [
            "cid", I cid;
            "triggered_by", S (Slack.User_ID.show triggered_by);
            "alert_id", S (State.Alert_ID.show alert_id);
          ];
          State.delete_alert alert_id;
          save ();
          respondp [
            SB.text "Okay, I have deleted Alert ID ";
            SB.code (State.Alert_ID.show alert_id);
            SB.text ".";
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
        Log.info "received alert via Slack" [
          "cid", I cid;
          "alert_id", S (State.Alert_ID.show alert_id);
          "sender", S (Slack.User_ID.show triggered_by);
        ];
        let text = Message.Text text in
        match State.alert alert_id ~sender: triggered_by ~via: Slack ~text with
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
          | `send_to (old_alert, alert, send_to) ->
              (* TODO: ideally we would respond to Slack first,
                 because Slack won't wait for more than 3 seconds. *)
              let* () = update_alert_as_expired ~cid alert_id old_alert in
              let* success = post_alerts_to_slack ~cid alert_id alert send_to in
              save ();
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
        let green text = RT.seq [ RT.emoji "large_green_circle"; RT.text (" " ^ text) ] in
        let yellow text = RT.seq [ RT.emoji "large_yellow_circle"; RT.text (" " ^ text) ] in
        let orange text = RT.seq [ RT.emoji "large_orange_circle"; RT.text (" " ^ text) ] in
        let red text = RT.seq [ RT.emoji "red_circle"; RT.text (" " ^ text) ] in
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
        let alerts, there_is_more =
          State.get_outgoing_alerts ()
            ~filter: (And (filter, Not Fixed))
            ~limit: 20
        in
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
  match request.body with
    | No_content_length ->
        Log.error "no Content-Length" [ "cid", I cid ];
        respond_error 400 "no Content-Length" []
    | Too_large size ->
        Log.error "content too large" [ "cid", I cid; "size", I size ];
        respond_error 400 "content too large" []
    | Body body ->
        match Slack.Slash.decode_body body with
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

let get_pipeline_type_from_name name =
  let name =
    match name with
      | None ->
          ""
      | Some name ->
          String.trim name
  in
  if name = "" || name.[0] <> '[' then
    ""
  else match String.index_opt name ']' with
    | None ->
        ""
    | Some lbracket ->
        (* Sanitize the name. *)
        let extracted = String.sub name 1 (lbracket - 1) in
        let buffer = Buffer.create (String.length extracted) in
        let last = ref '\000' in
        let add c = last := c; Buffer.add_char buffer c in
        for i = 0 to min 128 (String.length extracted - 1) do
          let c = extracted.[i] in
          match c with
            | 'a'..'z' | '0'..'9' ->
                add c
            | 'A'..'Z' ->
                add (Char.lowercase_ascii c)
            | '_' | '-' | '.' ->
                (* Don't duplicate those symbols. *)
                if c <> !last then add c
            | _ ->
                if !last <> '_' then add '_'
        done;
        Buffer.contents buffer

let create_alert_id_if_it_does_not_exist ~cid ~triggered_by alert_id =
  if not (State.is_alert_configured alert_id) then (
    Log.info "create alert" [
      "cid", I cid;
      "triggered_by", S (Slack.User_ID.show triggered_by);
      "alert_id", S (State.Alert_ID.show alert_id);
    ];
    State.configure_alert alert_id
      {
        send_to = Slack.Recipient.Set.empty;
        cooldown = default_cooldown;
      };
    save ();
  )

let emit_pipeline_failed_alert ~cid ~sender ~pipeline_type (pipeline: Gitlab.Pipeline.t) =
  if pipeline_type = "" then (
    Log.warn "pipeline failed but it has no type" [
      "cid", I cid;
      "pipeline", I pipeline.id;
      "name", S (pipeline.name |> default "");
      "sender", S (Slack.User_ID.show sender);
    ];
    unit
  )
  else
    let alert_id = State.Alert_ID.parse (pipeline_type ^ ".pipeline.failed") in
    create_alert_id_if_it_does_not_exist ~cid ~triggered_by: sender alert_id;
    let text =
      let failed_jobs =
        List.filter' pipeline.jobs @@ fun job ->
        match job.status with
          | Failed ->
              true
          | Other status ->
              Log.warn "unknown job status" [
                "cid", I cid;
                "status", S status;
              ];
              false
          | _ ->
              false
      in
      let failed_jobs =
        List.sort' failed_jobs @@ fun a b ->
        match a.started_at, b.started_at with
          | Some a, Some b ->
              (* Jobs that started first come first. *)
              Time.compare_stamp a b
          | Some _, None ->
              (* Started jobs come first. *)
              -1
          | None, Some _ ->
              (* Started jobs come first. *)
              1
          | None, None ->
              (* If neither job started, sort by name instead. *)
              String.compare a.name b.name
      in
      let failed_jobs_count = List.length failed_jobs in
      let failed_jobs, there_are_more_jobs = List.limit 5 failed_jobs in
      Message.Seq [
        Text "Pipeline ";
        Link { url = pipeline.url; text = Some (pipeline.name |> default pipeline_type) };
        Text " failed.";
        if failed_jobs_count = 0 then
          Text ""
        else
          Seq [
            Text " Failed jobs: ";
            message_comma_and (
              (
                List.map' failed_jobs @@ fun job ->
                Message.Link {
                  url =
                    "https://gitlab.com/" ^
                    pipeline.project.path_with_namespace ^
                    "/-/jobs/" ^
                    string_of_int job.id;
                  text = Some job.name;
                }
              ) @
              (
                if there_are_more_jobs then
                  [
                    Text (
                      string_of_int (failed_jobs_count - List.length failed_jobs) ^
                      " more"
                    )
                  ]
                else
                  []
              )
            );
            Text ".";
          ]
      ]
    in
    match State.alert alert_id ~sender ~via: GitLab ~text with
      | `no_such_alert ->
          Log.warn "received alert via GitLab: pipeline failed, but alert is not configured" [
            "cid", I cid;
            "pipeline", I pipeline.id;
            "alert_id", S (State.Alert_ID.show alert_id);
            "sender", S (Slack.User_ID.show sender);
          ];
          unit
      | `alert_is_disabled ->
          Log.info "received alert via GitLab: pipeline failed, but alert is disabled" [
            "cid", I cid;
            "pipeline", I pipeline.id;
            "alert_id", S (State.Alert_ID.show alert_id);
            "sender", S (Slack.User_ID.show sender);
          ];
          unit
      | `rate_limited _messages ->
          Log.info "received alert via GitLab: pipeline failed, but alert is on cooldown" [
            "cid", I cid;
            "pipeline", I pipeline.id;
            "alert_id", S (State.Alert_ID.show alert_id);
            "sender", S (Slack.User_ID.show sender);
          ];
          unit
      | `send_to (old_alert, alert, send_to) ->
          Log.info "received alert via GitLab: pipeline failed" [
            "cid", I cid;
            "pipeline", I pipeline.id;
            "alert_id", S (State.Alert_ID.show alert_id);
            "sender", S (Slack.User_ID.show sender);
          ];
          let* () = update_alert_as_expired ~cid alert_id old_alert in
          let* _success: bool = post_alerts_to_slack ~cid alert_id alert send_to in
          save ();
          unit

let check_gitlab_pipeline_status ~cid ~sender (pipeline: Gitlab.Pipeline.t) =
  (
    match pipeline.status with
      | Other status ->
          Log.warn "unknown pipeline status" [
            "cid", I cid;
            "status", S status;
          ]
      | _ ->
          ()
  );
  (
    match pipeline.source with
      | Other source ->
          Log.warn "unknown pipeline source" [
            "cid", I cid;
            "source", S source;
          ]
      | _ ->
          ()
  );
  let pipeline_type = get_pipeline_type_from_name pipeline.name in
  match pipeline.source, pipeline_type, pipeline.status with
    | Push, "master_branch", Failed
    | Merge_request_event, "merge_train", Failed
    | Schedule, _, Failed ->
        emit_pipeline_failed_alert ~cid ~sender ~pipeline_type pipeline
    | _ ->
        Log.info "uninteresting pipeline event" [
          "cid", I cid;
          "pipeline", I pipeline.id;
          "source", S (Gitlab.Pipeline.show_source pipeline.source);
          "status", S (Gitlab.Pipeline.show_status pipeline.status);
        ];
        unit

let respond_to_gitlab_request ~cid ~sender (request: HTTP.Server.request) =
  match request.body with
    | No_content_length ->
        Log.error "no Content-Length" [ "cid", I cid ];
        respond_error 400 "no Content-Length" []
    | Too_large size ->
        Log.error "content too large" [ "cid", I cid; "size", I size ];
        respond_error 400 "content too large" []
    | Body body ->
        match Gitlab.Web_hook.decode_body body with
          | Error error ->
              Log.error "failed to decode GitLab request body" [
                "cid", I cid;
                "error", S error;
              ];
              respond_error 400 "invalid request body" []
          | Ok (Pipeline pipeline) ->
              let* () = check_gitlab_pipeline_status ~cid ~sender pipeline in
              respond_ok (`O [])
          | Ok Other ->
              respond_ok (`O [])

let handle_alertmanager_alert ~cid ~sender ~alert_id (body: Alertmanager.Web_hook.body) =
  Log.info "received alert via Alertmanager" [
    "cid", I cid;
    "alertname", O (
      Option.map (fun x -> Log.S x) (Alertmanager.Web_hook.get_alertname body)
    );
  ];
  let alert_id =
    match alert_id with
      | Some alert_id ->
          alert_id
      | None ->
          (* Choose Alert ID automatically from the group labels. *)
          let sanitize s =
            String.map' s @@ function
            | 'a'..'z' | 'A'..'Z' | '0'..'9' | '.' | '_' | '-' as c ->
                c
            | _ ->
                '_'
          in
          let alert_id =
            body.group_labels
            |> List.sort (fun (a, _) (b, _) -> String.compare a b)
            |> List.map snd
            |> List.map sanitize
            |> (fun x -> "am" :: x)
            |> String.concat "."
            |> State.Alert_ID.parse
          in
          create_alert_id_if_it_does_not_exist ~cid ~triggered_by: sender alert_id;
          alert_id
  in
  let text =
    let description =
      match Alertmanager.Web_hook.get_description body with
        | None ->
            None
        | Some description ->
            let description = String.trim description in
            if String.ends_with ~suffix: "." description then
              Some description
            else
              Some (description ^ ".")
    in
    let links =
      List.filter_map' body.common_annotations @@ fun (name, value) ->
      if String.starts_with ~prefix: "https://" value then
        let name =
          if String.ends_with ~suffix: "_url" name then
            String.sub name 0 (String.length name - 4)
          else
            name
        in
        if name = "" then
          Some (Message.Link { url = value; text = None })
        else
          Some (Message.Link { url = value; text = Some name })
      else
        None
    in
    match description, links with
      | None, [] ->
          Message.Text "(no text)"
      | Some description, [] ->
          Message.Text description
      | None, _ :: _ ->
          Message.Seq [
            Text "See ";
            message_comma_and links;
          ]
      | Some description, _ :: _ ->
          Message.Seq [
            Text (description ^ " See ");
            message_comma_and links;
          ]
  in
  match State.alert alert_id ~sender ~via: Alertmanager ~text with
    | `no_such_alert ->
        Log.warn "no such alert" [
          "cid", I cid;
          "alert_id", S (State.Alert_ID.show alert_id);
        ];
        unit
    | `alert_is_disabled ->
        Log.info "alert is disabled" [
          "cid", I cid;
          "alert_id", S (State.Alert_ID.show alert_id);
        ];
        unit
    | `rate_limited _messages ->
        Log.info "alert is on cooldown" [
          "cid", I cid;
          "alert_id", S (State.Alert_ID.show alert_id);
        ];
        unit
    | `send_to (old_alert, alert, send_to) ->
        let* () = update_alert_as_expired ~cid alert_id old_alert in
        let* _: bool = post_alerts_to_slack ~cid alert_id alert send_to in
        save ();
        unit

let handle_alertmanager_event ~cid ~sender ~alert_id (body: Alertmanager.Web_hook.body) =
  match body.status with
    | Other status ->
        Log.warn "unsupported Alertmanager event" [
          "cid", I cid;
          "status", S status;
        ];
        unit
    | Resolved ->
        Log.info "uninteresting Alertmanager event" [
          "cid", I cid;
          "status", S "resolved";
        ];
        unit
    | Firing ->
        handle_alertmanager_alert ~cid ~sender ~alert_id body

let respond_to_alertmanager_request ~cid ~sender ~alert_id (request: HTTP.Server.request) =
  match request.body with
    | No_content_length ->
        Log.error "no Content-Length" [ "cid", I cid ];
        respond_error 400 "no Content-Length" []
    | Too_large size ->
        Log.error "content too large" [ "cid", I cid; "size", I size ];
        respond_error 400 "content too large" []
    | Body body ->
        match Alertmanager.Web_hook.decode_body body with
          | Error error ->
              Log.error "failed to decode GitLab request body" [
                "cid", I cid;
                "error", S error;
              ];
              respond_error 400 "invalid request body" []
          | Ok body ->
              let* () = handle_alertmanager_event ~cid ~sender ~alert_id body in
              respond_ok (`O [])

let failed_to_verify_api_token ~cid error =
  Log.warn "failed to verify API token" [ "cid", I cid; "error", S error ];
  respond_error 404 "not found" []

let verify_api_token ~cid token continue =
  let token = token |> String.trim |> State.API_token.parse in
  match State.get_api_token_user token with
    | None ->
        failed_to_verify_api_token ~cid "invalid API token"
    | Some user ->
        continue user

let verify_api_token_from_authorization ~cid (request: HTTP.Server.request) continue =
  let fail = failed_to_verify_api_token ~cid in
  match
    List.filter' request.headers @@ fun (name, _value) ->
    String.lowercase_ascii name = "authorization"
  with
    | [] ->
        fail "missing Authorization header"
    | _ :: _ :: _ ->
        fail "multiple Authorization headers"
    | [ _, value ] ->
        let value = String.trim value in
        match String.index_opt value ' ' with
          | None ->
              fail "unsupported Authorization header"
          | Some index ->
              let authorization_type = String.sub value 0 index in
              match String.lowercase_ascii authorization_type with
                | "bearer" ->
                    let token =
                      String.sub value (index + 1) (String.length value - index - 1)
                    in
                    verify_api_token ~cid token continue
                | _ ->
                    fail "unsupported Authorization header"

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

let verify_gitlab_request ~cid request continue =
  match Gitlab.Web_hook.get_request_token request with
    | Ok token ->
        verify_api_token ~cid token continue
    | Error error ->
        let error =
          match error with
            | `missing_header name -> "missing header: " ^ name
            | `multiple_header name -> "multiple header: " ^ name
        in
        Log.warn "failed to verify GitLab request" [ "cid", I cid; "error", S error ];
        respond_error 404 "not found" []

let serve cid (request: HTTP.Server.request) =
  catch_errors cid @@ fun () ->
  match
    request.verb,
    (
      String.split_on_char '/' request.path_with_no_trailing_slash
      |> List.filter ((<>) "")
    )
  with
    | `POST, [ "alert" ] ->
        verify_api_token_from_authorization ~cid request @@ fun sender ->
        respond_to_post_alert ~cid ~sender request
    | `POST, [ "slack"; "interactivity" ] ->
        verify_slack_request ~cid request @@ fun () ->
        respond_to_post_slack_interactivity ~cid request
    | `POST, [ "slack"; "slash" ] ->
        verify_slack_request ~cid request @@ fun () ->
        respond_to_post_slack_slash ~cid request
    | `POST, [ "gitlab" ] ->
        verify_gitlab_request ~cid request @@ fun sender ->
        respond_to_gitlab_request ~cid ~sender request
    | `POST, [ "alertmanager" ] ->
        verify_api_token_from_authorization ~cid request @@ fun sender ->
        respond_to_alertmanager_request ~cid ~sender ~alert_id: None request
    | `POST, [ "alertmanager"; alert_id ]
      when State.is_alert_configured (State.Alert_ID.parse alert_id) ->
        verify_api_token_from_authorization ~cid request @@ fun sender ->
        respond_to_alertmanager_request ~cid ~sender
          ~alert_id: (Some (State.Alert_ID.parse alert_id)) request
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
    ~description: "Maximum number of pending (i.e. not yet accepted) connections."
    10

(* GitLab events can be a bit large, if we receive all the jobs (~100kB). *)
let max_content_length =
  Clap.default_int
    ~long: "max-content-length"
    ~placeholder: "COUNT"
    ~description: "Maximum allowed Content-Length for incoming requests."
    1_000_000

let yes =
  Clap.flag
    ~set_long: "yes"
    ~description: "Automatically answer yes when the command-line asks questions."
    false

let recipient_type =
  Clap.typ
    ~name: "recipient"
    ~dummy: (Slack.Recipient.Channel_name "")
    ~parse: Slack.Recipient.parse
    ~show: Slack.Recipient.show

let hello_to =
  Clap.optional recipient_type
    ~long: "hello-to"
    ~description:
      "If set, send a Slack message (see --hello) to RECIPIENT on \
       startup. RECIPIENT can be a Slack user name, a Slack user ID, \
       or a channel name (with or without the # symbol)."
    ()

let hello =
  Clap.default_string
    ~long: "hello"
    ~description: "The message to send if --hello-to is specified."
    "I am starting."

let command =
  Clap.subcommand [
    (
      Clap.default_case
        ~description:
          "Run the server. Warning: other commands below must not be \
           run while the server is running."
      @@ fun () ->
      `run
    );
    (
      Clap.case "generate-api-token"
        ~description:
          "Generate an API token for a Slack user. The token is printed on stdout."
      @@ fun () ->
      let user_id =
        Clap.mandatory_string
          ~placeholder: "SLACK_USER_ID"
          ~description:
            "Slack user to generate the token for. Must be a user ID, not a username."
          ()
      in
      `generate_api_token user_id
    );
    (
      Clap.case "delete-api-tokens"
        ~description: "Delete all API tokens for a Slack user."
      @@ fun () ->
      let user_id =
        Clap.mandatory_string
          ~placeholder: "SLACK_USER_ID"
          ~description:
            "Slack user for which to delete the tokens. Must be a user ID, not a username."
          ()
      in
      `delete_api_tokens user_id
    );
    (
      Clap.case "regenerate-api-token"
        ~description:
          "Delete all API tokens for a Slack user and generate a single new one. \
           The new token is printed on stdout."
      @@ fun () ->
      let user_id =
        Clap.mandatory_string
          ~placeholder: "SLACK_USER_ID"
          ~description:
            "Slack user for which to regenerate the token. Must be a user ID, not a username."
          ()
      in
      `regenerate_api_tokens user_id
    );
  ]

let ask_for_confirmation () =
  if not yes then (
    prerr_string "Are you sure you want to continue [yes/no]? ";
    flush stderr;
    let rec check_answer ~max_retries =
      let answer = read_line () in
      match String.lowercase_ascii (String.trim answer) with
        | "yes" ->
            ()
        | "no" ->
            exit 1
        | _ ->
            if max_retries <= 0 then (
              prerr_endline "I give up.";
              exit 1
            );
            prerr_string "Please answer yes or no. Continue [yes/no]? ";
            flush stderr;
            check_answer ~max_retries: (max_retries - 1)
    in
    check_answer ~max_retries: 3
  )

let load_interactive () =
  match State.load () with
    | `ok -> ()
    | `file_not_found path ->
        Printf.eprintf "Warning: state file not found: %s\n%!" path;
        ask_for_confirmation ();
    | `failed error ->
        Printf.eprintf "Error: failed to load state: %s\n%!" error;
        exit 1

let save_interactive () =
  match State.save () with
    | `ok -> ()
    | `failed error ->
        Printf.eprintf "Error: failed to save state: %s\n%!" error;
        exit 1

let check_user_id_interactive user_id =
  let expected_length = 11 in
  if String.length user_id <> expected_length then (
    Printf.eprintf
      "Are you sure %S is a Slack user ID? \
       They are usually %d characters long.\n%!"
      user_id expected_length;
    ask_for_confirmation ();
  );
  let expected_first_character = 'U' in
  if user_id.[0] <> expected_first_character then (
    Printf.eprintf
      "Are you sure %S is a Slack user ID? \
       They usually start with %C.\n%!"
      user_id expected_first_character;
    ask_for_confirmation ();
  );
  Slack.User_ID.parse user_id

let () =
  Clap.close ();

  (
    match command with
      | `generate_api_token user_id -> (
          let user_id = check_user_id_interactive user_id in
          load_interactive ();
          (
            match State.get_user_api_tokens user_id with
              | [] ->
                  ()
              | _ :: _ ->
                  prerr_endline "Warning: this user already has some API tokens.";
                  ask_for_confirmation ();
          );
          match State.generate_api_token user_id with
            | None ->
                prerr_endline "Sorry, I don't know how to generate random numbers securely.";
                exit 1
            | Some token ->
                save_interactive ();
                print_endline (State.API_token.show token);
                exit 0
        )
      | `delete_api_tokens user_id -> (
          load_interactive ();
          match State.get_user_api_tokens (Slack.User_ID.parse user_id) with
            | [] ->
                prerr_endline "This user has no token.";
                exit 2
            | _ :: _ as tokens ->
                List.iter State.delete_api_token tokens;
                save_interactive ();
                Printf.eprintf "Deleted %d tokens.\n%!" (List.length tokens);
                exit 0
        )
      | `regenerate_api_tokens user_id -> (
          let user_id = check_user_id_interactive user_id in
          load_interactive ();
          (
            match State.get_user_api_tokens user_id with
              | [] ->
                  prerr_endline "This user had no token."
              | _ :: _ as tokens ->
                  List.iter State.delete_api_token tokens;
                  Printf.eprintf "Found %d tokens to delete.\n%!" (List.length tokens)
          );
          match State.generate_api_token user_id with
            | None ->
                prerr_endline "Sorry, I don't know how to generate random numbers securely.";
                exit 1
            | Some token ->
                save_interactive ();
                print_endline (State.API_token.show token);
                exit 0
        )
      | `run ->
          ()
  );

  load ();
  Lwt_main.run @@
  let* () =
    match hello_to with
      | None ->
          unit
      | Some recipient ->
          let send () =
            let* response =
              Slack.Chat.post_message recipient @@
              Slack.Chat.Blocks {
                fallback_text = Some "I have just restarted.";
                blocks = [
                  Slack.Chat.markdown_section hello
                ]
              }
            in
            (
              Fun.flip List.iter response.warnings @@ fun warning ->
              Log.warn "Slack warning while saying hello" [ "warning", S warning ]
            );
            (
              match response.response with
                | Error [] ->
                    Log.error "Slack error while saying hello" []
                | Error errors ->
                    Fun.flip List.iter errors @@ fun error ->
                    Log.error "Slack error while saying hello" [ "error", S error ]
                | Ok _ ->
                    Log.info "successfully said hello" []
            );
            unit
          in
          Lwt.catch send @@ fun exn ->
          Log.error "failed to say hello" [ "error", S (Printexc.to_string exn) ];
          unit
  in
  HTTP.Server.run
    ~address: listen_address
    ~port
    ~max_pending_connections
    ~max_content_length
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
              "body", server_request_body_as_json request.body;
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
