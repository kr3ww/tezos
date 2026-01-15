{
  open Slash_command_parser

  exception Invalid_word of string
}

(* Should match user IDs, usernames, channel IDs and channel names (without the @ and #).
   It's ok if it matches a bit more. *)
let identifier = ['a'-'z' 'A'-'Z' '0'-'9' '.' '_' '-']+

rule token = parse
  (* Whitespace (word separators). *)
  | [' ' '\t' '\r' '\n']+
      { token lexbuf }

  (* Parentheses (also word separators, but they produce a token. *)
  | '('
      { LPAR }
  | ')'
      { RPAR }

  (* Usernames.
     In practice we receive the first form,
     but the documentation also mentions the form without the username
     (https://docs.slack.dev/interactivity/implementing-slash-commands#defining_slash_command).
     Note that usernames (and channels) are not necessarily at word boundaries. *)
  | "<@" (identifier as id) '|' (identifier as name) '>'
      {
        USER (
          Slack.User_ID.parse id,
          if name = "" then None else Some name
        )
      }
  | "<@" (identifier as id) '>'
      { USER (Slack.User_ID.parse id, None) }

  (* Channels.
     We do receive both forms:
     - first form for public channels;
     - second form for private channels. *)
  | "<#" (identifier as id) '|' (identifier as name) '>'
      {
        CHANNEL (
          Slack.Channel_ID.parse id,
          if name = "" then None else Some name
        )
      }
  | "<#" (identifier as id) '>'
      { CHANNEL (Slack.Channel_ID.parse id, None) }

  (* Valid words. *)
  | identifier as x
      {
        match String.lowercase_ascii x with
          | "not" -> NOT
          | "and" -> AND
          | "or" -> OR
          | _ -> WORD x
      }

  (* Everything else is garbage. *)
  | [^' ' '\t' '\r' '\n' '(' ')']+ as x
      { raise (Invalid_word x) }

  (* End of file. *)
  | eof
      { EOF }
