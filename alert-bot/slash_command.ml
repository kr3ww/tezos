open Slash_command_AST

let extract_identifier string =
  Slash_command_lexer.extract_identifier (Lexing.from_string string)

let extract_duration string =
  Slash_command_lexer.extract_duration (Lexing.from_string string)

let parse_recipients ~command_name string f =
  match Slash_command_lexer.parse_recipients [] (Lexing.from_string string) with
    | Error (`invalid value) ->
        Invalid_recipient { command_name; value }
    | Ok [] ->
        Not_enough_arguments { command_name }
    | Ok recipients ->
        f recipients

let help_for_command = function
  | "create" ->
      Help_create
  | "delete" ->
      Help_delete
  | "set_cooldown" ->
      Help_set_cooldown
  | "subscribe" ->
      Help_subscribe
  | "unsubscribe" ->
      Help_unsubscribe
  | "emit" ->
      Help_emit
  | "list" ->
      Help_list
  | "list-config" ->
      Help_list_config
  | name ->
      Invalid_command_name name

let parse command =
  match extract_identifier command with
    | Error `absent ->
        Help
    | Error (`invalid name) ->
        Invalid_command_name name
    | Ok (command_name, remainder) ->
        if
          String.trim remainder = "help" ||
          String.trim remainder = "--help"
        then
          help_for_command command_name
        else
          match command_name with
            | "help" -> (
                match extract_identifier remainder with
                  | Error `absent ->
                      Help
                  | Error (`invalid name) ->
                      Invalid_command_name name
                  | Ok (name, _) ->
                      help_for_command name
              )
            | "create" -> (
                match extract_identifier remainder with
                  | Error (`invalid value) ->
                      Invalid_alert_id { command_name; value }
                  | Error `absent ->
                      Not_enough_arguments { command_name }
                  | Ok (alert_id, "") ->
                      Create (State.Alert_ID.parse alert_id)
                  | Ok _ ->
                      Too_many_arguments { command_name }
              )
            | "delete" -> (
                match extract_identifier remainder with
                  | Error (`invalid value) ->
                      Invalid_alert_id { command_name; value }
                  | Error `absent ->
                      Not_enough_arguments { command_name }
                  | Ok (alert_id, "") ->
                      Delete (State.Alert_ID.parse alert_id)
                  | Ok _ ->
                      Too_many_arguments { command_name }
              )
            | "set_cooldown" -> (
                match extract_identifier remainder with
                  | Error (`invalid value) ->
                      Invalid_alert_id { command_name; value }
                  | Error `absent ->
                      Not_enough_arguments { command_name }
                  | Ok (alert_id, remainder) ->
                      match extract_duration remainder with
                        | Error (`invalid_unit value) ->
                            Invalid_time_unit { command_name; value }
                        | Error `missing_unit ->
                            Missing_time_unit { command_name }
                        | Error (`invalid_number value) ->
                            Invalid_number { command_name; value }
                        | Error `absent ->
                            Not_enough_arguments { command_name }
                        | Ok (duration, "") ->
                            Set_cooldown (State.Alert_ID.parse alert_id, duration)
                        | Ok _ ->
                            Too_many_arguments { command_name }
              )
            | "subscribe" -> (
                match extract_identifier remainder with
                  | Error (`invalid value) ->
                      Invalid_alert_id { command_name; value }
                  | Error `absent ->
                      Not_enough_arguments { command_name }
                  | Ok (alert_id, remainder) ->
                      parse_recipients ~command_name remainder @@ fun recipients ->
                      Subscribe (State.Alert_ID.parse alert_id, recipients)
              )
            | "unsubscribe" -> (
                match extract_identifier remainder with
                  | Error (`invalid value) ->
                      Invalid_alert_id { command_name; value }
                  | Error `absent ->
                      Not_enough_arguments { command_name }
                  | Ok (alert_id, remainder) ->
                      parse_recipients ~command_name remainder @@ fun recipients ->
                      Unsubscribe (State.Alert_ID.parse alert_id, recipients)
              )
            | "emit" -> (
                match extract_identifier remainder with
                  | Error (`invalid value) ->
                      Invalid_alert_id { command_name; value }
                  | Error `absent ->
                      Not_enough_arguments { command_name }
                  | Ok (_, "") ->
                      Not_enough_arguments { command_name }
                  | Ok (alert_id, remainder) ->
                      Emit (State.Alert_ID.parse alert_id, String.trim remainder)
              )
            | "list" -> (
                match
                  Slash_command_parser.filter_eof Slash_command_lexer.token
                    (Lexing.from_string remainder)
                with
                  | exception (Parsing.Parse_error | Failure _) ->
                      Invalid_filter { command_name }
                  | filter ->
                      List { config = false; filter }
              )
            | "list-config" -> (
                match
                  Slash_command_parser.filter_eof Slash_command_lexer.token
                    (Lexing.from_string remainder)
                with
                  | exception (Parsing.Parse_error | Failure _) ->
                      Invalid_filter { command_name }
                  | filter ->
                      List { config = true; filter }
              )
            | _ ->
                Invalid_command_name command_name

let eval_user ?me (user: Slash_command_AST.user) =
  match user with
    | User_ID id ->
        Ok id
    | Me ->
        match me with
          | None ->
              Error `i_dont_know_who_you_are
          | Some me ->
              Ok me

let eval_channel ?here (channel: Slash_command_AST.channel) =
  match channel with
    | Channel_ID id ->
        Ok id
    | Here ->
        match here with
          | None ->
              Error `i_dont_know_where_here_is
          | Some here ->
              Ok here

let eval_recipient ?me ?here (recipient: Slash_command_AST.recipient) =
  let (let*) = Result.bind in
  match recipient with
    | User user ->
        let* user_id = eval_user ?me user in
        Ok (User_ID user_id: Slack.Recipient.t)
    | Channel channel ->
        let* channel_id = eval_channel ?here channel in
        Ok (Channel_ID channel_id: Slack.Recipient.t)

let eval_recipients ?me ?here recipients =
  let (let*) = Result.bind in
  let rec eval acc = function
    | [] ->
        Ok (List.rev acc)
    | head :: tail ->
        let* head = eval_recipient ?me ?here head in
        eval (head :: acc) tail
  in
  eval [] recipients

let rec compile_filter ?me ?here (filter: Slash_command_AST.filter) =
  let open State in
  let (let*) = Result.bind in
  match filter with
    | Alert_ID_matches_glob x ->
        Ok (Alert_ID_matches_glob x)
    | Has_recipient x ->
        let* x = eval_recipient ?me ?here x in Ok (Has_recipient x)
    | Silenced ->
        Ok Silenced
    | Fixed ->
        Ok Fixed
    | Fixed_by x ->
        let* x = eval_user ?me x in Ok (Fixed_by x)
    | Assigned ->
        Ok Assigned
    | Assigned_to x ->
        let* x = eval_user ?me x in Ok (Assigned_to x)
    | True ->
        Ok True
    | False ->
        Ok False
    | Not a ->
        let* a = compile_filter ?me ?here a in
        Ok (Not a)
    | And (a, b) ->
        let* a = compile_filter ?me ?here a in
        let* b = compile_filter ?me ?here b in
        Ok (And (a, b))
    | Or (a, b) ->
        let* a = compile_filter ?me ?here a in
        let* b = compile_filter ?me ?here b in
        Ok (Or (a, b))

module Help =
struct

  open Message.Make

  let code x = code [ text x ]

  let main =
    seq [
      paragraph [
        text
          "I am Alert Bot. My role is to let you configure and emit alerts, \
           which I will relay to specific channels or users, while preventing alert spam.";
      ];
      header "Available commands";
      list [
        seq [
          code "/alert create";
          text ": register a new Alert ID";
        ];
        seq [
          code "/alert delete";
          text ": delete an Alert ID";
        ];
        seq [
          code "/alert set_cooldown";
          text ": set the cooldown duration of an Alert ID";
        ];
        seq [
          code "/alert subscribe";
          text ": add some channels and/or users to the recipients of an Alert ID";
        ];
        seq [
          code "/alert unsubscribe";
          text ": remove some channels and/or users from the recipients of an Alert ID";
        ];
        seq [
          code "/alert emit";
          text ": send an alert";
        ];
        seq [
          code "/alert list";
          text ": get the list of alerts and their status";
        ];
        seq [
          code "/alert list-config";
          text ": get the list of configured alerts and their configuration";
        ];
      ];
      paragraph [
        text "To get help on a specific command, use ";
        code "/alert help <command>";
        text " (e.g. ";
        code "/alert help create";
        text ").";
      ];
    ]

  let create =
    seq [
      header "Register a new Alert ID";
      paragraph [ code "/alert create <alert_id>" ];
      header "Alert IDs";
      paragraph [
        text
          "Alert IDs are used to group alerts together. \
           Alerts will not be posted on Slack if another alert \
           with the same Alert ID was already posted on Slack recently \
           and was not marked as fixed.";
      ];
      paragraph [
        text "Alert IDs can contain letters, digits, and the symbols ";
        code "._-";
        text ". They should be short but clear.";
      ];
      header "Example";
      paragraph [ code "/alert create ci.master_failed" ]
    ]

  let delete =
    seq [
      header "Delete an Alert ID";
      paragraph [ code "/alert delete <alert_id>" ];
      paragraph [
        text
          "Deleting an Alert ID removes it from the list of configured alerts. \
           It is thus no longer returned by ";
        code "/alert list-config";
        text
          ". If the alert has been posted on Slack, \
           the post remains but can no longer be interacted with \
           and is no longer returned by ";
        code "/alert list";
        text ".";
      ];
      header "Example";
      paragraph [ code "/alert delete ci.master_failed" ]
    ]

  let set_cooldown =
    seq [
      header "Configure the cooldown of an Alert ID";
      paragraph [ code "/alert set_cooldown <alert_id> <duration>" ];
      paragraph [
        text
          "Alerts will not be posted on Slack if another alert \
           with the same Alert ID was already posted on Slack recently \
           and was not marked as fixed. The ";
        italic [ text "cooldown" ];
        text
          " determines how recently the previous alert must be \
           for an alert to be ignored. To avoid alert fatigue, \
           it is recommended to use large cooldowns, except maybe \
           for the most critical alerts, \
           and to mark alerts as fixed to unsilence them instead.";
      ];
      header "Durations";
      paragraph [
        text "Durations are numbers followed by a unit of time. Valid units of time are:";
      ];
      list [
        seq [
          code "s"; text ", "; code "sec"; text ", ";
          code "second"; text ", or "; code "seconds";
        ];
        seq [
          code "min"; text ", "; code "minute"; text ", or "; code "minutes";
          text " (a minute is 60 seconds)";
        ];
        seq [
          code "h"; text ", "; code "hour"; text ", or "; code "hours";
          text " (an hour is 60 minutes)";
        ];
        seq [
          code "d"; text ", "; code "day"; text ", or "; code "days";
          text " (a day is 24 hours)";
        ];
        seq [
          code "w"; text ", "; code "week"; text ", or "; code "weeks";
          text " (a week is 7 days)";
        ];
        seq [
          code "mon"; text ", "; code "month"; text ", or "; code "months";
          text " (a month is 30 days)";
        ];
        seq [
          code "y"; text ", "; code "year"; text ", or "; code "years";
          text " (a year is 365 days)";
        ];
      ];
      header "Examples";
      paragraph [ code "/alert set_cooldown ci.master_failed 3 weeks" ];
      paragraph [ code "/alert set_cooldown out_of_memory 1h" ];
    ]

  let recipients =
    seq [
      header "Recipients";
      paragraph [
        text
          "Recipients can be Slack User IDs or Slack Channel IDs. \
           User IDs and Channel IDs must look like links when you send them. \
           Just write @ or # and let Slack help you auto-complete the name.";
      ];
      paragraph [
        text "Recipients can also be ";
        code "here";
        text ", which denotes the current channel, or ";
        code "me";
        text ", which denotes you (the user who is sending the command). Do not use ";
        code "here";
        text " unless you are in a channel.";
      ];
    ]

  let subscribe =
    seq [
      header "Subscribe a user or a channel to an Alert ID";
      paragraph [ code "/alert subscribe <alert_id> <recipient..>" ];
      paragraph [
        text
          "When an alert is posted on Slack, it is posted to all recipients currently \
           configured for its Alert ID. This command allows to add new recipients \
           to this configuration. Existing recipients are not removed.";
      ];
      recipients;
      header "Examples";
      paragraph [
        text "Subscribe a channel: ";
        code "/alert subscribe ci.master_failed #ci-gurus";
      ];
      paragraph [
        text "Subscribe the current channel: ";
        code "/alert subscribe ci.master_failed here";
      ];
      paragraph [
        text "Subscribe a channel and two users, including yourself: ";
        code "/alert subscribe out_of_memory #more-ram me @Gerberge"
      ];
    ]

  let unsubscribe =
    seq [
      header "Unsubscribe a user or a channel from an Alert ID";
      paragraph [ code "/alert unsubscribe <alert_id> <recipient..>" ];
      paragraph [
        text
          "When an alert is posted on Slack, it is posted to all recipients currently \
           configured for its Alert ID. This command allows to remove specific recipients \
           from this configuration.";
      ];
      recipients;
      header "Examples";
      paragraph [ code "/alert unsubscribe ci.master_failed #ci-gurus" ];
      paragraph [ code "/alert unsubscribe ci.master_failed here" ];
      paragraph [ code "/alert unsubscribe out_of_memory #more-ram me @Gerberge" ];
    ]

  let emit =
    seq [
      header "Emit an alert";
      paragraph [ code "/alert emit <alert_id> <text>" ];
      paragraph [
        text
          "This command emits an alert for the specified Alert ID and with the given text. \
           If the specified Alert ID is not on cooldown and has configured recipients, \
           those recipients will receive the alert. \
           This is mostly useful for testing purposes, since alerts are usually sent \
           through other means.";
      ];
      header "Example";
      paragraph [ code "/alert emit ci.master_failed 12 jobs failed on master" ];
    ]

  let filters ~with_fixed =
    seq [
      header "Filters";
      list (
        [
          seq [
            code "<alert_id>";
            text " (e.g. ";
            code "ci.master_failed";
            text "): alert has this Alert ID. Glob patterns are supported, e.g. ";
            code "*.pipeline.failed";
            text ".";
          ];
          seq [
            code "@user";
            text ": alert has this user subscribed to it.";
          ];
          seq [
            code "me";
            text ": alert has you (the user running the command) subscribed to it.";
          ];
          seq [
            code "#channel";
            text ": alert has this channel subscribed to it.";
          ];
          seq [
            code "here";
            text
              ": alert has the current channel (the one in which this command is run) \
               subscribed to it.";
          ];
          seq [
            code "silenced";
            text ": alert is currently on cooldown.";
          ];
        ] @
        (
          if with_fixed then [
            seq [
              code "fixed";
              text ": alert was marked as fixed.";
            ];
            seq [
              code "fixed by @user";
              text ": alert was warked as fixed by this user."
            ];
            seq [
              code "fixed by me";
              text ": alert was warked as fixed by you (the user running the command)."
            ];
          ]
          else
            []
        ) @
        [
          seq [
            code "assigned";
            text ": alert is assigned to someone.";
          ];
          seq [
            code "assigned to @user";
            text
              ": alert was assigned to this user \
               (and possibly assigned to someone else after that)."
          ];
          seq [
            code "assigned to me";
            text
              ": alert was assigned to you (the user running the command) \
               (and possibly assigned to someone else after that)."
          ];
          seq [
            code "true";
            text ": always true for all alerts.";
          ];
          seq [
            code "false";
            text ": always false for all alerts.";
          ];
          seq [
            code "<filter> and <filter>";
            text ": conjunction. True if both filters are true.";
          ];
          seq [
            code "<filter> or <filter>";
            text ": disjunction. True if one of the filters is true.";
          ];
          seq [
            code "not <filter>";
            text ": negation. True if the filter is false.";
          ];
          seq [
            code "(<filter>)";
            text ": use parentheses to disambiguate operator precedence.";
          ];
        ]
      );
    ]

  let list =
    seq [
      header "List active alerts";
      paragraph [ code "/alert list [<filter>]" ];
      paragraph [
        text
          "Use this command to get a list of active alerts. \
           An alert is active if its last occurrence has not been mark as fixed. \
           Alerts that have never been emitted are not active. \
           To see inactive alerts, use ";
        code "/alert list-config";
        text " instead.";
      ];
      filters ~with_fixed: false;
      header "Examples";
      paragraph [
        code "/alert list assigned to me";
        text " — list alerts that are assigned to you.";
      ];
      paragraph [
        code "/alert list here";
        text " — list alerts to which the current channel is subscribed.";
      ];
      paragraph [
        code "/alert list here and not assigned";
        text
          " — list alerts to which the current channel is subscribed \
           and which have no assignee.";
      ];
      paragraph [
        code "/alert list *.pipeline.failed";
        text
          " — list alerts for which the Alert ID ends with ";
        code ".pipeline.failed";
        text ".";
      ];
    ]

  let list_config =
    seq [
      header "List configured alerts";
      paragraph [ code "/alert list-config [<filter>]" ];
      paragraph [
        text
          "Use this command to get a list of configured alerts. \
           See also ";
        code "/alert help list";
        text ".";
      ];
      filters ~with_fixed: false;
      header "Examples";
      paragraph [
        code "/alert list-config me";
        text " — list alerts to which you are subscribed.";
      ];
      paragraph [
        code "/alert list-config here";
        text " — list alerts to which the current channel is subscribed.";
      ];
      paragraph [
        code "/alert list-config me and not here";
        text " — list alerts to which you are subscribed, but not the current channel.";
      ];
      paragraph [
        code "/alert list *.pipeline.failed";
        text
          " — list alerts for which the Alert ID ends with ";
        code ".pipeline.failed";
        text ".";
      ];
    ]

end
