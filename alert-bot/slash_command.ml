type user =
  | User_ID of Slack.User_ID.t
  | Me

type filter =
  | ID of State.Alert_ID.t
  | Recipient of Slack.Recipient.t
  | Here
  | Silenced
  | Fixed
  | Fixed_by of user
  | Assigned
  | Assigned_to of user
  | True
  | False
  | Not of filter
  | And of filter * filter
  | Or of filter * filter

type t =
  | Help
  | Help_configure
  | Configure of {
      alert_id: State.Alert_ID.t;
      recipient: Slack.Recipient.t option;
      cooldown: Time.seconds option;
    }
  | List of filter
  | Send of {
      alert_id: State.Alert_ID.t;
      text: string;
    }

let convert (ast: Slash_command_AST.t) =
  match ast with
    | Word { l = "help"; _ } :: Word { l = "configure"; _ } :: _ ->
        `ok Help_configure
    | Word { l = "configure"; _ } :: Word { l = "help"; _ } :: _ ->
        `ok Help_configure
    | Word { l = "configure";
    | _ ->
        `ok Help

let parse string =
  match
    Slash_command_parser.command Slash_command_lexer.token (Lexing.from_string string)
  with
    | exception Slash_command_lexer.Invalid_word word ->
        `invalid_word word
    | exception Parsing.Parse_error ->
        `parse_error
    | ast ->
        convert ast
