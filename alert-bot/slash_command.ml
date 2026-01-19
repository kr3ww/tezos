open Slash_command_AST

let extract_identifier string =
  Slash_command_lexer.extract_identifier (Lexing.from_string string)

let extract_duration string =
  Slash_command_lexer.extract_duration (Lexing.from_string string)

let parse_recipients string f =
  match Slash_command_lexer.parse_recipients [] (Lexing.from_string string) with
    | Error (`invalid x) ->
        Invalid_recipient x
    | Ok [] ->
        Not_enough_arguments
    | Ok recipients ->
        f recipients

let parse command =
  match extract_identifier command with
    | Error `absent ->
        Help
    | Ok ("help", remainder) -> (
        match extract_identifier remainder with
          | Error `absent ->
              Help
          | Ok ("help", _) ->
              Help
          | Ok ("create", _) ->
              Help_create
          | Ok ("set_cooldown", _) ->
              Help_set_cooldown
          | Ok ("subscribe", _) ->
              Help_subscribe
          | Ok ("unsubscribe", _) ->
              Help_unsubscribe
          | Ok ("emit", _) ->
              Help_emit
          | Ok (name, _) | Error (`invalid name) ->
              Invalid_command_name name
      )
    | Ok ("create", remainder) -> (
        match extract_identifier remainder with
          | Error (`invalid x) ->
              Invalid_alert_id x
          | Error `absent ->
              Not_enough_arguments
          | Ok (alert_id, "") ->
              Create (State.Alert_ID.parse alert_id)
          | Ok _ ->
              Too_many_arguments
      )
    | Ok ("set_cooldown", remainder) -> (
        match extract_identifier remainder with
          | Error (`invalid x) ->
              Invalid_alert_id x
          | Error `absent ->
              Not_enough_arguments
          | Ok (alert_id, remainder) ->
              match extract_duration remainder with
                | Error (`invalid_unit x) ->
                    Invalid_time_unit x
                | Error `missing_unit ->
                    Missing_time_unit
                | Error (`invalid_number x) ->
                    Invalid_number x
                | Error `absent ->
                    Not_enough_arguments
                | Ok (duration, "") ->
                    Set_cooldown (State.Alert_ID.parse alert_id, duration)
                | Ok _ ->
                    Too_many_arguments
      )
    | Ok ("subscribe", remainder) -> (
        match extract_identifier remainder with
          | Error (`invalid x) ->
              Invalid_alert_id x
          | Error `absent ->
              Not_enough_arguments
          | Ok (alert_id, remainder) ->
              parse_recipients remainder @@ fun recipients ->
              Subscribe (State.Alert_ID.parse alert_id, recipients)
      )
    | Ok ("unsubscribe", remainder) -> (
        match extract_identifier remainder with
          | Error (`invalid x) ->
              Invalid_alert_id x
          | Error `absent ->
              Not_enough_arguments
          | Ok (alert_id, remainder) ->
              parse_recipients remainder @@ fun recipients ->
              Unsubscribe (State.Alert_ID.parse alert_id, recipients)
      )
    | Ok ("emit", remainder) -> (
        match extract_identifier remainder with
          | Error (`invalid x) ->
              Invalid_alert_id x
          | Error `absent ->
              Not_enough_arguments
          | Ok (_, "") ->
              Not_enough_arguments
          | Ok (alert_id, remainder) ->
              Emit (State.Alert_ID.parse alert_id, String.trim remainder)
      )
    | Ok ("list", remainder) -> (
        match
          Slash_command_parser.filter_eof Slash_command_lexer.token
            (Lexing.from_string remainder)
        with
          | exception (Parsing.Parse_error | Failure _) ->
              Invalid_filter
          | filter ->
              List filter
      )
    | Ok (name, _) | Error (`invalid name) ->
        Invalid_command_name name

module Help =
struct

  let main = "\
I am Alert Bot. My role is to let you configure and emit alerts, \
which I will relay to specific channels or users, while preventing alert spam.

Available commands:

* `/alert create <alert_id>`: \
declare a new alert ID
* `/alert set_cooldown <alert_id> <amount> <time_unit>`: \
set the cooldown duration of an alert ID
* `/alert subscribe <alert_id> <recipient..>`: \
add some channels and/or users to the recipients of an alert ID
* `/alert unsubscribe <alert_id> <recipient..>`: \
remove some channels and/or users from the recipients of an alert ID
* `/alert emit <alert_id> <text>`: \
send an alert
* `/alert list [<filter>]`: \
get the list of alerts

Get more information about a specific command with `/alert help <command>` \
(e.g. `/alert help create`)."

  let create = "TODO (create)"
  let set_cooldown = "TODO (set_cooldown)"
  let subscribe = "TODO (subscribe)"
  let unsubscribe = "TODO (unsubscribe)"
  let emit = "TODO (emit)"
  let list = "TODO (list)"

end
