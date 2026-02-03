{
  open Slash_command_parser

  let rem = function None -> "" | Some x -> x

  let duration count unit remainder =
    match float_of_string_opt count with
      | None -> Error (`invalid_number count)
      | Some count -> Ok (Time.Seconds (count *. float unit), rem remainder)
}

let blank = [' ' '\012' '\t' '\r' '\n']
let not_blank = [^' ' '\012' '\t' '\r' '\n']

(* Note: identifiers must at least include Slack IDs, and must be valid alert IDs. *)
let identifier = ['a'-'z' 'A'-'Z' '0'-'9' '.' '_' '-']+

let glob = ['a'-'z' 'A'-'Z' '0'-'9' '.' '_' '-' '*' '?' '[' '^' ']' '{' '}' ',']+

rule extract_identifier = parse
  | blank* (identifier as name) (blank+ (_* as remainder))? eof
      { Ok (name, rem remainder) }
  | blank* (not_blank+ as name)
      { Error (`invalid name) }
  | _ | eof
      { Error `absent }

(* Note: 'm' would be ambiguous between minutes and months, so we do not allow it. *)
(* Note: durations are approximated.
   In particular a month is 30 days and a year is 365 days.
   For the purpose of alert cooldowns it's fine, we do not need calendar precision. *)
and extract_duration = parse
  | blank* (['0'-'9']+ as count) blank* ('s' | "sec" | "second" | "seconds")
      (blank+ (_* as remainder))? eof
      { duration count 1 remainder }
  | blank* (['0'-'9']+ as count) blank* ("min" | "minute" | "minutes")
      (blank+ (_* as remainder))? eof
      { duration count 60 remainder }
  | blank* (['0'-'9']+ as count) blank* ('h' | "hour" | "hours")
      (blank+ (_* as remainder))? eof
      { duration count (60 * 60) remainder }
  | blank* (['0'-'9']+ as count) blank* ('d' | "day" | "days")
      (blank+ (_* as remainder))? eof
      { duration count (60 * 60 * 24) remainder }
  | blank* (['0'-'9']+ as count) blank* ('w' | "week" | "weeks")
      (blank+ (_* as remainder))? eof
      { duration count (60 * 60 * 24 * 7) remainder }
  | blank* (['0'-'9']+ as count) blank* ("mon" | "month" | "months")
      (blank+ (_* as remainder))? eof
      { duration count (60 * 60 * 24 * 30) remainder }
  | blank* (['0'-'9']+ as count) blank* ('y' | "year" | "years")
      (blank+ (_* as remainder))? eof
      { duration count (60 * 60 * 24 * 365) remainder }
  | blank* ['0'-'9']+ blank* ([^' ' '\012' '\t' '\r' '\n' '0'-'9'] not_blank* as x)
      { Error (`invalid_unit x) }
  | blank* ['0'-'9']+ blank* eof
      { Error `missing_unit }
  | blank* (not_blank+ as x)
      { Error (`invalid_number x) }
  | _ | eof
      { Error `absent }

and parse_recipients acc = parse
  | blank* "<@" (identifier as id) ('|' identifier)? '>'
      {
        let recipient: Slash_command_AST.recipient =
          User (User_ID (Slack.User_ID.parse id))
        in
        parse_recipients (recipient :: acc) lexbuf
      }
  | blank* "<#" (identifier as id) ('|' identifier)? '>'
      {
        let recipient: Slash_command_AST.recipient =
          Channel (Channel_ID (Slack.Channel_ID.parse id))
        in
        parse_recipients (recipient :: acc) lexbuf
      }
  | blank* (identifier as id)
      {
        match id with
          | "me" ->
              parse_recipients (Slash_command_AST.User Me :: acc) lexbuf
          | "here" ->
              parse_recipients (Slash_command_AST.Channel Here :: acc) lexbuf
          | _ ->
              Error (`invalid id)
      }
  | blank* eof
      { Ok (List.rev acc) }
  | blank*
      { Error (`invalid (next_word lexbuf)) }

and next_word = parse
  | not_blank+ as x
      { x }

and token = parse
  | blank+
      { token lexbuf }
  | '('
      { LPAR }
  | ')'
      { RPAR }
  | "<@" (identifier as id) ('|' identifier)? '>'
      { USER_ID (Slack.User_ID.parse id) }
  | "<#" (identifier as id) ('|' identifier)? '>'
      { CHANNEL_ID (Slack.Channel_ID.parse id) }
  | '"' (glob as x) '"'
      { WORD x }
  | glob as x
      {
        match String.lowercase_ascii x with
          | "not" -> NOT
          | "and" -> AND
          | "or" -> OR
          | "here" -> HERE
          | "me" -> ME
          | "silenced" -> SILENCED
          | "fixed" -> FIXED
          | "by" -> BY
          | "assigned" -> ASSIGNED
          | "to" -> TO
          | _ -> WORD x
      }
  | eof
      { EOF }
